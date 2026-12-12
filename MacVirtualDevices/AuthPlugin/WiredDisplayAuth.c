// WiredDisplayAuth.c — macOS AuthorizationPlugin for Lock Screen unlock via iPad Touch ID / Face ID.
//
// Runs as `WiredDisplayAuth:unlock,privileged` in `system.login.screensaver` (k-of-n: 1)
// alongside `use-login-window-ui` so normal Mac password / Touch ID always stays active.
//
// Security model (Root-to-Secure-Enclave):
// 1. Loads the console user's root-owned ECDSA P-256 public key from
//    `/Library/Application Support/WiredDisplay/pam_keys/<username>.pub`.
// 2. Generates a fresh 32-byte nonce via SecRandomCopyBytes().
// 3. Connects to WiredDisplayHost's local Unix socket (`pam.sock`), verifying peer UID == user UID,
//    and sends a `service = "lockscreen"` challenge.
// 4. Waits until the user taps "Unlock Mac" on the iPad and passes Touch ID / Face ID,
//    or until MechanismDeactivate fires (user unlocked via Mac password).
// 5. Verifies the ECDSA P-256 signature over
//      "WiredDisplay PAM v1\0lockscreen\0<username>\0<nonce(32)>"
//    via Security.framework and calls SetResult(kAuthorizationResultAllow).

#include <Security/AuthorizationPlugin.h>
#include <Security/AuthorizationTags.h>
#include <grp.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <os/log.h>
#include "../PamModule/wd_auth_common.h"

/// Admin requests give up after this long without an iPad answer, so macOS can show its own dialog.
#define WD_ADMIN_TIMEOUT_SEC 60
/// Lock Screen requests give up after this long without an iPad answer, so macOS always falls back
/// to use-login-window-ui and can never hang the login spinner.
#define WD_LOCKSCREEN_TIMEOUT_SEC 20
/// Not in the public SDK. Observed on macOS 27: System Settings sets this bit on the request it
/// sends after its own password sheet, so the password is already there for Apple's rule.
#define WD_FLAG_AFTER_SHEET (1 << 6)
/// The Privacy & Security pane, as authd's client-path hint names it. Its helper
/// writeconfig.xpc carries the same path, because the pane created that authorization.
#define WD_PRIVACY_PANE_PATH "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex"
/// Users & Groups asks for unwrapped password-only rights first (accounts, directory, csfde),
/// then writeconfig.xpc asks for system.preferences carrying this client-path.
#define WD_USERS_PANE_PATH "/System/Library/ExtensionKit/Extensions/UsersGroups.appex"

typedef struct {
    const AuthorizationCallbacks *callbacks;
} WDPlugin;

typedef struct {
    WDPlugin *plugin;
    AuthorizationEngineRef engine;
    int is_admin;
    _Atomic int deactivating;
    /// 0 = open, 1 = deactivated, 2 = result sent: exactly one of Deactivate and SetResult wins.
    _Atomic int finished;
    pthread_mutex_t fd_lock;
    int bridge_fd;
    _Atomic int refcount;
    /// Set by the timeout thread; the worker then declines immediately.
    _Atomic int timed_out;
} WDMechanism;

static os_log_t wd_log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("dev.wireddisplay.auth", "mechanism"); });
    return log;
}

static void set_bridge_fd(WDMechanism *m, int fd) {
    pthread_mutex_lock(&m->fd_lock);
    m->bridge_fd = fd;
    pthread_mutex_unlock(&m->fd_lock);
}

static void shutdown_bridge_fd(WDMechanism *m) {
    pthread_mutex_lock(&m->fd_lock);
    if (m->bridge_fd >= 0) {
        shutdown(m->bridge_fd, SHUT_RDWR);
    }
    pthread_mutex_unlock(&m->fd_lock);
}

static void close_bridge_fd(WDMechanism *m) {
    pthread_mutex_lock(&m->fd_lock);
    int fd = m->bridge_fd;
    m->bridge_fd = -1;
    if (fd >= 0) {
        close(fd);
    }
    pthread_mutex_unlock(&m->fd_lock);
}

static void mech_release(WDMechanism *m) {
    if (atomic_fetch_sub(&m->refcount, 1) == 1) {
        pthread_mutex_destroy(&m->fd_lock);
        free(m);
    }
}

static int should_stop(WDMechanism *m) {
    return atomic_load(&m->deactivating) || atomic_load(&m->timed_out);
}

static int write_all_interruptible(int fd, const uint8_t *buf, size_t len, WDMechanism *m) {
    size_t sent = 0;
    while (sent < len && !should_stop(m)) {
        ssize_t n = write(fd, buf + sent, len - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            struct pollfd pfd = {fd, POLLOUT, 0};
            poll(&pfd, 1, 200);
            continue;
        }
        if (n <= 0) return -1;
        sent += (size_t)n;
    }
    return sent == len ? 0 : -1;
}

static int read_all_interruptible(int fd, uint8_t *buf, size_t len, WDMechanism *m) {
    size_t got = 0;
    while (got < len && !should_stop(m)) {
        struct pollfd pfd = {fd, POLLIN, 0};
        int pr = poll(&pfd, 1, 250);
        if (pr == 0) continue;
        if (pr < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        ssize_t n = read(fd, buf + got, len - got);
        if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) continue;
        if (n <= 0) return -1;
        got += (size_t)n;
    }
    return got == len ? 0 : -1;
}

static int connect_bridge(const char *home_dir, uid_t expected_uid) {
    char sock_path[256];
    int n = snprintf(sock_path, sizeof(sock_path), "%s/Library/Caches/dev.wireddisplay.host/pam.sock", home_dir);
    if (n <= 0 || (size_t)n >= sizeof(sock_path)) return -1;

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) {
        close(fd);
        return -1;
    }
    strlcpy(addr.sun_path, sock_path, sizeof(addr.sun_path));

    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc != 0 && errno == EINPROGRESS) {
        struct pollfd pfd = {fd, POLLOUT, 0};
        if (poll(&pfd, 1, 250) <= 0) {
            close(fd);
            return -1;
        }
        int so_err = 0;
        socklen_t so_len = sizeof(so_err);
        if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &so_len) != 0 || so_err != 0) {
            close(fd);
            return -1;
        }
    } else if (rc != 0) {
        close(fd);
        return -1;
    }

    uid_t peer_uid = (uid_t)-1;
    gid_t peer_gid = (gid_t)-1;
    if (getpeereid(fd, &peer_uid, &peer_gid) != 0 || peer_uid != expected_uid) {
        close(fd);
        return -1;
    }
    return fd;
}

static int resolve_console_user(WDMechanism *m, char out_user[65], uid_t *out_uid, gid_t *out_gid, char out_home[256]) {
    // 1. Try authorization context username first.
    const AuthorizationValue *val = NULL;
    AuthorizationContextFlags ctxFlags = 0;
    if (m->plugin->callbacks->GetContextValue(m->engine, kAuthorizationEnvironmentUsername, &ctxFlags, &val) == errAuthorizationSuccess &&
        val && val->data && val->length > 0 && val->length < 65) {
        memcpy(out_user, val->data, val->length);
        out_user[val->length] = '\0';
        // Strip trailing NULs if present.
        struct passwd *pw = getpwnam(out_user);
        if (pw && pw->pw_dir) {
            *out_uid = pw->pw_uid;
            *out_gid = pw->pw_gid;
            strlcpy(out_home, pw->pw_dir, 256);
            return 0;
        }
    }
    // 2. Fallback to console owner (/dev/console).
    struct stat cst;
    if (stat("/dev/console", &cst) == 0 && cst.st_uid != 0) {
        struct passwd *pw = getpwuid(cst.st_uid);
        if (pw && pw->pw_name && pw->pw_dir) {
            strlcpy(out_user, pw->pw_name, 65);
            *out_uid = pw->pw_uid;
            *out_gid = pw->pw_gid;
            strlcpy(out_home, pw->pw_dir, 256);
            return 0;
        }
    }
    return -1;
}

static int is_user_in_admin_group(const char *username, gid_t primary_gid) {
    struct group *gr = getgrnam("admin");
    if (!gr) return 0;
    gid_t admin_gid = gr->gr_gid;
    if (primary_gid == admin_gid) return 1;
    int groups[64];
    int ngroups = 64;
    if (getgrouplist(username, (int)primary_gid, groups, &ngroups) == 0) {
        for (int i = 0; i < ngroups; i++) {
            if ((gid_t)groups[i] == admin_gid) return 1;
        }
    }
    return 0;
}

// Admin approvals are for the person at the Mac: a requesting app can pre-fill another
// username in the context, so it must be the console user (audit SEC-04).
static int is_console_user(uid_t uid) {
    struct stat cst;
    return stat("/dev/console", &cst) == 0 && cst.st_uid != 0 && cst.st_uid == uid;
}

/// Logs which hints authd passes (names, sizes, and small numeric or text values only: no secrets),
/// and returns the request's AuthorizationFlags when a "flags" hint is present, else -1.
static long long probe_hints(WDMechanism *m) {
    static const char *keys[] = {
        "flags", "client-uid", "client-pid", "client-path", "creator-pid", "creator-uid",
        "authorize-right", "authorize-rule", "client-type", "tries", "reason", "process-name",
    };
    long long flags = -1;
    const AuthorizationCallbacks *cb = m->plugin->callbacks;
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        for (int immutable = 0; immutable < 2; immutable++) {
            const AuthorizationValue *val = NULL;
            OSStatus st;
            if (immutable) {
                if (cb->version < 2 || !cb->GetImmutableHintValue) continue;
                st = cb->GetImmutableHintValue(m->engine, keys[i], &val);
            } else {
                st = cb->GetHintValue(m->engine, keys[i], &val);
            }
            if (st != errAuthorizationSuccess || !val || !val->data) continue;
            long long num = -1;
            if (val->length == 4) num = *(const int32_t *)val->data;
            else if (val->length == 8) num = *(const int64_t *)val->data;
            char text[128] = {0};
            if (val->length > 0 && val->length < sizeof(text)) {
                memcpy(text, val->data, val->length);
                for (size_t c = 0; c < val->length; c++) {
                    if (text[c] && (text[c] < 0x20 || text[c] > 0x7e)) { text[0] = 0; break; }
                }
            }
            os_log(wd_log(), "hint %{public}s%{public}s: len %zu num %lld text '%{public}s'",
                   keys[i], immutable ? " (immutable)" : "", (size_t)val->length, num, text);
            if (strcmp(keys[i], "flags") == 0 && num >= 0) flags = num;
        }
    }
    return flags;
}

/// True when the text hint `key` is exactly `text`.
static int hint_is(WDMechanism *m, const char *key, const char *text) {
    const AuthorizationValue *val = NULL;
    size_t len = strlen(text);
    return m->plugin->callbacks->GetHintValue(m->engine, key, &val) == errAuthorizationSuccess &&
           val && val->data && val->length >= len && memcmp(val->data, text, len) == 0 &&
           (val->length == len || ((const char *)val->data)[len] == '\0');
}

/// Give up so the next rule in `k-of-n: 1` (Apple's `use-login-window-ui` on Lock Screen, or
/// Apple's original admin rule) decides immediately. `authd` evaluates `k-of-n: 1` rules in order,
/// so sleeping without calling SetResult(Deny) would deadlock loginwindow or the admin dialog.
static void decline_mechanism(WDMechanism *m, const char *why) {
    int open_state = 0;
    if (atomic_compare_exchange_strong(&m->finished, &open_state, 2)) {
        os_log(wd_log(), "%{public}s: declined (%{public}s); macOS's own rule decides",
               m->is_admin ? "admin" : "lockscreen", why);
        m->plugin->callbacks->SetResult(m->engine, kAuthorizationResultDeny);
    }
}

/// True when the user has already typed a non-empty Mac password in the Lock Screen field.
/// In that case we must immediately hand off to `use-login-window-ui` without touching the iPad.
static int has_entered_password(WDMechanism *m) {
    const AuthorizationValue *val = NULL;
    AuthorizationContextFlags ctxFlags = 0;
    if (m->plugin->callbacks->GetContextValue(m->engine, kAuthorizationEnvironmentPassword, &ctxFlags, &val) == errAuthorizationSuccess &&
        val && val->data && val->length > 0 && ((const char *)val->data)[0] != '\0') {
        return 1;
    }
    return 0;
}

static void *timeout_worker(void *arg) {
    WDMechanism *m = (WDMechanism *)arg;
    int limit_sec = m->is_admin ? WD_ADMIN_TIMEOUT_SEC : WD_LOCKSCREEN_TIMEOUT_SEC;
    for (int i = 0; i < limit_sec * 4 && !atomic_load(&m->deactivating) && atomic_load(&m->finished) == 0; i++) {
        usleep(250000);
    }
    if (!atomic_load(&m->deactivating) && atomic_load(&m->finished) == 0) {
        atomic_store(&m->timed_out, 1);
        shutdown_bridge_fd(m);
    }
    mech_release(m);
    return NULL;
}

static void *unlock_worker(void *arg) {
    WDMechanism *m = (WDMechanism *)arg;
    char username[65] = {0};
    char home_dir[256] = {0};
    uid_t uid = 0;
    gid_t gid = 0;
    uint8_t pubkey[WD_PUBKEY_LEN];

    if (m->is_admin) {
        long long flags = probe_hints(m);
        // Without ExtendRights authd cannot grant anything, so do not ask the iPad (Software
        // Update's background checks use flags 4). InteractionAllowed is no test for this:
        // System Settings leaves it out (flags 2) on a real click, and shows its own
        // password sheet only when this first request fails.
        if (flags >= 0 && (flags & kAuthorizationFlagExtendRights) == 0) {
            decline_mechanism(m, "request cannot extend rights");
            mech_release(m);
            return NULL;
        }
        if (flags >= 0 && (flags & WD_FLAG_AFTER_SHEET) != 0) {
            decline_mechanism(m, "the Mac password sheet already answered");
            mech_release(m);
            return NULL;
        }
        // Privacy & Security asks for several rights at once, in no fixed order. One of them,
        // com.apple.DiskManagement.reserveKEK (disk encryption), needs the Mac password, so
        // Touch ID would only add steps around the password sheet.
        if (hint_is(m, "client-path", WD_PRIVACY_PANE_PATH)) {
            decline_mechanism(m, "Privacy & Security needs the Mac password");
            mech_release(m);
            return NULL;
        }
        if (hint_is(m, "client-path", WD_USERS_PANE_PATH)) {
            decline_mechanism(m, "Users & Groups already prompted for the Mac password");
            mech_release(m);
            return NULL;
        }
    } else if (has_entered_password(m)) {
        // User typed their Mac password on the Lock Screen: hand off to use-login-window-ui in <1 ms.
        decline_mechanism(m, "Mac password entered");
        mech_release(m);
        return NULL;
    }

    if (resolve_console_user(m, username, &uid, &gid, home_dir) != 0 ||
        (m->is_admin && !is_console_user(uid)) ||
        (m->is_admin && !is_user_in_admin_group(username, gid)) ||
        wd_load_enrolled_pubkey(username, pubkey) != 0) {
        decline_mechanism(m, m->is_admin ? "not an enrolled admin console user" : "not an enrolled console user");
        mech_release(m);
        return NULL;
    }

    // Hard timeout for BOTH admin and lockscreen so authd can never hang indefinitely.
    atomic_fetch_add(&m->refcount, 1);
    pthread_t th;
    if (pthread_create(&th, NULL, timeout_worker, m) == 0) {
        pthread_detach(th);
    } else {
        mech_release(m);
    }

    int connect_failures = 0;
    const int max_connect_failures = m->is_admin ? 4 : 2;

    const char *service = m->is_admin ? "admin" : "lockscreen";
    size_t svc_len = strlen(service);
    size_t usr_len = strlen(username);
    char reason[128];
    snprintf(reason, sizeof(reason), m->is_admin ? "Authorize Admin Action (%s)" : "Unlock Mac (%s)", username);
    size_t rsn_len = strlen(reason);

    while (!atomic_load(&m->deactivating)) {
        if (atomic_load(&m->timed_out)) {
            decline_mechanism(m, "no answer from the iPad in time");
            break;
        }
        int fd = connect_bridge(home_dir, uid);
        if (fd < 0) {
            if (++connect_failures >= max_connect_failures) {
                decline_mechanism(m, "WiredDisplay host not reachable");
                break;
            }
            usleep(m->is_admin ? 500000 : 250000);
            continue;
        }
        set_bridge_fd(m, fd);

        uint8_t nonce[WD_NONCE_LEN];
        if (SecRandomCopyBytes(kSecRandomDefault, WD_NONCE_LEN, nonce) != errSecSuccess) {
            close_bridge_fd(m);
            decline_mechanism(m, "SecRandomCopyBytes failed");
            break;
        }

        uint8_t req[1 + 2 + 64 + 2 + 64 + 2 + 128 + 1 + WD_NONCE_LEN];
        size_t off = 0;
        req[off++] = 1;
        req[off++] = (uint8_t)(svc_len >> 8); req[off++] = (uint8_t)(svc_len & 0xFF);
        memcpy(req + off, service, svc_len); off += svc_len;
        req[off++] = (uint8_t)(usr_len >> 8); req[off++] = (uint8_t)(usr_len & 0xFF);
        memcpy(req + off, username, usr_len); off += usr_len;
        req[off++] = (uint8_t)(rsn_len >> 8); req[off++] = (uint8_t)(rsn_len & 0xFF);
        memcpy(req + off, reason, rsn_len); off += rsn_len;
        req[off++] = WD_NONCE_LEN;
        memcpy(req + off, nonce, WD_NONCE_LEN); off += WD_NONCE_LEN;

        if (write_all_interruptible(fd, req, off, m) != 0) {
            close_bridge_fd(m);
            if (!atomic_load(&m->deactivating)) {
                decline_mechanism(m, atomic_load(&m->timed_out) ? "no answer from the iPad in time" : "bridge write failed");
            }
            break;
        }

        uint8_t hdr[3];
        if (read_all_interruptible(fd, hdr, 3, m) != 0) {
            close_bridge_fd(m);
            if (!atomic_load(&m->deactivating)) {
                decline_mechanism(m, atomic_load(&m->timed_out) ? "no answer from the iPad in time" : "bridge closed before reply");
            }
            break;
        }

        uint8_t status = hdr[0];
        uint16_t sig_len = ((uint16_t)hdr[1] << 8) | (uint16_t)hdr[2];
        uint8_t sig[WD_MAX_SIG_LEN];
        int got_sig = 0;
        if (status == 0 && sig_len > 0 && sig_len <= WD_MAX_SIG_LEN) {
            if (read_all_interruptible(fd, sig, sig_len, m) == 0) {
                got_sig = 1;
            }
        }
        close_bridge_fd(m);

        if (atomic_load(&m->deactivating)) break;

        if (got_sig) {
            static const char domain[] = "WiredDisplay PAM v1";
            uint8_t msg[sizeof(domain) + 64 + 1 + 64 + 1 + WD_NONCE_LEN];
            size_t moff = 0;
            memcpy(msg + moff, domain, sizeof(domain)); moff += sizeof(domain);
            memcpy(msg + moff, service, svc_len); moff += svc_len;
            msg[moff++] = 0;
            memcpy(msg + moff, username, usr_len); moff += usr_len;
            msg[moff++] = 0;
            memcpy(msg + moff, nonce, WD_NONCE_LEN); moff += WD_NONCE_LEN;

            int open_state = 0;
            if (wd_verify_p256_signature(pubkey, msg, moff, sig, sig_len) &&
                atomic_compare_exchange_strong(&m->finished, &open_state, 2)) {
                if (m->is_admin) {
                    AuthorizationValue userVal = { usr_len + 1, username };
                    m->plugin->callbacks->SetContextValue(m->engine, kAuthorizationEnvironmentUsername,
                                                          kAuthorizationContextFlagExtractable, &userVal);
                    // authd's _evaluate_class_mechanism only creates a credential_t on the
                    // AuthorizationRef when AGENT_CONTEXT_UID ("uid") is present. Without it,
                    // multi-process clients like Installer.app -> installd pass an AuthorizationRef
                    // with no credential and fail with PKInstallErrorDomain Code=100.
                    uint32_t uid32 = (uint32_t)uid;
                    AuthorizationValue uidVal = { sizeof(uid32), &uid32 };
                    m->plugin->callbacks->SetContextValue(m->engine, "uid",
                                                          kAuthorizationContextFlagExtractable, &uidVal);
                    uint32_t gid32 = (uint32_t)gid;
                    AuthorizationValue gidVal = { sizeof(gid32), &gid32 };
                    m->plugin->callbacks->SetContextValue(m->engine, "gid",
                                                          kAuthorizationContextFlagExtractable, &gidVal);
                }
                m->plugin->callbacks->SetResult(m->engine, kAuthorizationResultAllow);
                mech_release(m);
                return NULL;
            }
        }
        // Cancelled, unavailable, or key mismatch: decline immediately so macOS's own rule
        // (use-login-window-ui on Lock Screen, or Mac password dialog for admin) takes over.
        decline_mechanism(m, got_sig ? "signature did not verify (key mismatch)" : "cancelled or unavailable on the iPad");
        break;
    }

    // Safety net: never exit unlock_worker without resolving the mechanism unless deactivated.
    if (!atomic_load(&m->deactivating) && atomic_load(&m->finished) == 0) {
        decline_mechanism(m, "fallback exit");
    }

    mech_release(m);
    return NULL;
}

static OSStatus PluginDestroy(AuthorizationPluginRef inPlugin) {
    free(inPlugin);
    return errAuthorizationSuccess;
}

static OSStatus MechanismCreate(AuthorizationPluginRef inPlugin,
                                AuthorizationEngineRef inEngine,
                                AuthorizationMechanismId mechanismId,
                                AuthorizationMechanismRef *outMechanism) {
    WDMechanism *m = calloc(1, sizeof(WDMechanism));
    if (!m) return errAuthorizationInternal;
    m->plugin = (WDPlugin *)inPlugin;
    m->engine = inEngine;
    m->is_admin = (mechanismId && strcmp(mechanismId, "admin") == 0) ? 1 : 0;
    atomic_init(&m->deactivating, 0);
    atomic_init(&m->finished, 0);
    pthread_mutex_init(&m->fd_lock, NULL);
    m->bridge_fd = -1;
    atomic_init(&m->refcount, 1);
    atomic_init(&m->timed_out, 0);
    *outMechanism = m;
    return errAuthorizationSuccess;
}

static OSStatus MechanismInvoke(AuthorizationMechanismRef inMechanism) {
    WDMechanism *m = (WDMechanism *)inMechanism;
    // authd may invoke the same mechanism again (a retry): reset every per-run flag cleanly.
    atomic_store(&m->deactivating, 0);
    atomic_store(&m->finished, 0);
    atomic_store(&m->timed_out, 0);
    atomic_fetch_add(&m->refcount, 1);
    pthread_t th;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&th, &attr, unlock_worker, m) != 0) {
        pthread_attr_destroy(&attr);
        mech_release(m);
        return errAuthorizationInternal;
    }
    pthread_attr_destroy(&attr);
    return errAuthorizationSuccess;
}

static OSStatus MechanismDeactivate(AuthorizationMechanismRef inMechanism) {
    WDMechanism *m = (WDMechanism *)inMechanism;
    int open_state = 0;
    atomic_compare_exchange_strong(&m->finished, &open_state, 1);
    atomic_store(&m->deactivating, 1);
    shutdown_bridge_fd(m);
    return m->plugin->callbacks->DidDeactivate(m->engine);
}

static OSStatus MechanismDestroy(AuthorizationMechanismRef inMechanism) {
    WDMechanism *m = (WDMechanism *)inMechanism;
    int open_state = 0;
    atomic_compare_exchange_strong(&m->finished, &open_state, 1);
    atomic_store(&m->deactivating, 1);
    shutdown_bridge_fd(m);
    mech_release(m);
    return errAuthorizationSuccess;
}

static AuthorizationPluginInterface gPluginInterface = {
    kAuthorizationPluginInterfaceVersion,
    PluginDestroy,
    MechanismCreate,
    MechanismInvoke,
    MechanismDeactivate,
    MechanismDestroy
};

OSStatus AuthorizationPluginCreate(const AuthorizationCallbacks *callbacks,
                                   AuthorizationPluginRef *outPlugin,
                                   const AuthorizationPluginInterface **outPluginInterface) {
    WDPlugin *plugin = calloc(1, sizeof(WDPlugin));
    if (!plugin) return errAuthorizationInternal;
    plugin->callbacks = callbacks;
    *outPlugin = plugin;
    *outPluginInterface = &gPluginInterface;
    return errAuthorizationSuccess;
}
