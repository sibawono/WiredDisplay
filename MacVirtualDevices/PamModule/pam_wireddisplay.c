// pam_wireddisplay.c — macOS PAM module for WiredDisplay iPad Touch ID / Face ID authentication.
//
// Security model (Root-to-Secure-Enclave):
// 1. Loads the user's enrolled 65-byte ECDSA P-256 public key from a root-owned, non-user-writable
//    file at `/Library/Application Support/WiredDisplay/pam_keys/<username>.pub` (base64 X9.63).
// 2. Generates a fresh 32-byte cryptographic nonce via SecRandomCopyBytes().
// 3. Relays the challenge through WiredDisplayHost's local Unix socket to the USB-C connected iPad.
// 4. Verifies the returned ECDSA P-256 signature over
//      "WiredDisplay PAM v1\0" || service || "\0" || username || "\0" || nonce(32)
//    directly using Security.framework.
// 5. Fails safe: if no key is enrolled, WiredDisplayHost is not running, no iPad is connected,
//    or the user cancels/times out, returns PAM_IGNORE so macOS falls back to password auth.

#define PAM_SM_AUTH
#include <poll.h>
#include <pwd.h>
#include <security/pam_appl.h>
#include <security/pam_modules.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include "wd_auth_common.h"

static int write_all(int fd, const uint8_t *buf, size_t len) {
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = write(fd, buf + sent, len - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        sent += (size_t)n;
    }
    return 0;
}

static uint64_t monotonic_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)ts.tv_nsec / 1000000ULL;
}

// Reads `len` bytes from `fd` up to `deadline_ms` while watching SIGINT via kqueue/EVFILT_SIGNAL
// (never installs a sigaction handler that could dangle after libpam dlclose()).
static int read_all_cancelable(int fd, int kq, uint8_t *buf, size_t len, uint64_t deadline_ms) {
    size_t got = 0;
    while (got < len) {
        uint64_t now = monotonic_ms();
        if (now >= deadline_ms) return -1;
        int wait_ms = (int)((deadline_ms - now) > 250 ? 250 : (deadline_ms - now));

        struct pollfd pfds[2];
        nfds_t nfds = 1;
        pfds[0].fd = fd;
        pfds[0].events = POLLIN;
        pfds[0].revents = 0;
        if (kq >= 0) {
            pfds[1].fd = kq;
            pfds[1].events = POLLIN;
            pfds[1].revents = 0;
            nfds = 2;
        }

        int pr = poll(pfds, nfds, wait_ms);
        if (pr < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (pr == 0) continue;

        if (kq >= 0 && (pfds[1].revents & POLLIN)) {
            struct kevent kev;
            struct timespec zero = {0, 0};
            (void)kevent(kq, NULL, 0, &kev, 1, &zero);
            return -1; // Ctrl+C: abandon wait and fall back to password.
        }
        if (pfds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t n = read(fd, buf + got, len - got);
            if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) continue;
            if (n <= 0) return -1;
            got += (size_t)n;
        }
    }
    return 0;
}

static int connect_bridge(const char *home_dir, uid_t expected_uid, int timeout_sec) {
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

    // Fast non-blocking connect (<= 200 ms) so missing/idle host never slows down sudo.
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc != 0 && errno == EINPROGRESS) {
        struct pollfd pfd = {fd, POLLOUT, 0};
        if (poll(&pfd, 1, 200) <= 0) {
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
    if (flags >= 0) fcntl(fd, F_SETFL, flags);

    // Verify the bridge peer belongs to the authenticating user.
    uid_t peer_uid = (uid_t)-1;
    gid_t peer_gid = (gid_t)-1;
    if (getpeereid(fd, &peer_uid, &peer_gid) != 0 || peer_uid != expected_uid) {
        close(fd);
        return -1;
    }

    struct timeval tv;
    tv.tv_sec = timeout_sec;
    tv.tv_usec = 0;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    tv.tv_sec = 2;
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    return fd;
}

PAM_EXTERN int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void)flags; (void)argc; (void)argv;

    const char *username = NULL;
    if (pam_get_user(pamh, &username, NULL) != PAM_SUCCESS || !username) {
        return PAM_IGNORE;
    }

    uint8_t pubkey[WD_PUBKEY_LEN];
    if (wd_load_enrolled_pubkey(username, pubkey) != 0) {
        return PAM_IGNORE;
    }

    struct passwd *pw = getpwnam(username);
    if (!pw || !pw->pw_dir) {
        return PAM_IGNORE;
    }

    const char *service = NULL;
    if (pam_get_item(pamh, PAM_SERVICE, (const void **)&service) != PAM_SUCCESS || !service) {
        service = "macos";
    }

    // A remote login (ssh) keeps the password: the iPad sheet cannot say who is asking (audit SEC-03).
    const char *rhost = NULL;
    if (pam_get_item(pamh, PAM_RHOST, (const void **)&rhost) == PAM_SUCCESS && rhost && rhost[0] != '\0' &&
        strcmp(rhost, "localhost") != 0 && strcmp(rhost, "127.0.0.1") != 0 && strcmp(rhost, "::1") != 0) {
        return PAM_IGNORE;
    }
    if (getenv("SSH_CONNECTION") || getenv("SSH_CLIENT")) {
        return PAM_IGNORE;
    }
    const char *tty = NULL;
    if (pam_get_item(pamh, PAM_TTY, (const void **)&tty) != PAM_SUCCESS || !tty) tty = "";
    if (strncmp(tty, "/dev/", 5) == 0) tty += 5;

    int is_screensaver = (strcmp(service, "screensaver") == 0);
    int timeout_sec = is_screensaver ? 11 : 16;
    int fd = connect_bridge(pw->pw_dir, pw->pw_uid, timeout_sec);
    if (fd < 0) {
        return PAM_IGNORE;
    }

    uint8_t nonce[WD_NONCE_LEN];
    if (SecRandomCopyBytes(kSecRandomDefault, WD_NONCE_LEN, nonce) != errSecSuccess) {
        close(fd);
        return PAM_IGNORE;
    }

    char reason[128];
    if (is_screensaver) {
        snprintf(reason, sizeof(reason), "Unlock Mac (%s)", username);
    } else {
        if (tty[0] != '\0') {
            snprintf(reason, sizeof(reason), "Approve %s for %s on Mac (%s)", service, username, tty);
        } else {
            snprintf(reason, sizeof(reason), "Approve %s for %s on Mac (no terminal)", service, username);
        }
    }

    size_t svc_len = strlen(service);
    size_t usr_len = strlen(username);
    size_t rsn_len = strlen(reason);
    if (svc_len > 64) svc_len = 64;
    if (usr_len > 64) usr_len = 64;
    if (rsn_len > 128) rsn_len = 128;

    uint8_t req[1 + 2 + 64 + 2 + 64 + 2 + 128 + 1 + WD_NONCE_LEN];
    size_t off = 0;
    req[off++] = 1; // version
    req[off++] = (uint8_t)(svc_len >> 8); req[off++] = (uint8_t)(svc_len & 0xFF);
    memcpy(req + off, service, svc_len); off += svc_len;
    req[off++] = (uint8_t)(usr_len >> 8); req[off++] = (uint8_t)(usr_len & 0xFF);
    memcpy(req + off, username, usr_len); off += usr_len;
    req[off++] = (uint8_t)(rsn_len >> 8); req[off++] = (uint8_t)(rsn_len & 0xFF);
    memcpy(req + off, reason, rsn_len); off += rsn_len;
    req[off++] = WD_NONCE_LEN;
    memcpy(req + off, nonce, WD_NONCE_LEN); off += WD_NONCE_LEN;

    if (write_all(fd, req, off) != 0) {
        close(fd);
        return PAM_IGNORE;
    }

    int kq = kqueue();
    if (kq >= 0) {
        struct kevent kev;
        EV_SET(&kev, SIGINT, EVFILT_SIGNAL, EV_ADD | EV_CLEAR, 0, 0, NULL);
        if (kevent(kq, &kev, 1, NULL, 0, NULL) < 0) {
            close(kq);
            kq = -1;
        }
    }

    uint64_t deadline_ms = monotonic_ms() + (uint64_t)timeout_sec * 1000ULL;
    uint8_t hdr[3];
    if (read_all_cancelable(fd, kq, hdr, 3, deadline_ms) != 0) {
        if (kq >= 0) close(kq);
        close(fd);
        return PAM_IGNORE;
    }
    uint8_t status = hdr[0];
    uint16_t sig_len = ((uint16_t)hdr[1] << 8) | (uint16_t)hdr[2];
    if (status != 0 || sig_len == 0 || sig_len > WD_MAX_SIG_LEN) {
        if (kq >= 0) close(kq);
        close(fd);
        return PAM_IGNORE;
    }

    uint8_t sig[WD_MAX_SIG_LEN];
    if (read_all_cancelable(fd, kq, sig, sig_len, deadline_ms) != 0) {
        if (kq >= 0) close(kq);
        close(fd);
        return PAM_IGNORE;
    }
    if (kq >= 0) close(kq);
    close(fd);

    // Reconstruct canonical message: "WiredDisplay PAM v1\0" || service || "\0" || username || "\0" || nonce(32)
    static const char domain[] = "WiredDisplay PAM v1";
    uint8_t msg[sizeof(domain) + 64 + 1 + 64 + 1 + WD_NONCE_LEN];
    size_t moff = 0;
    memcpy(msg + moff, domain, sizeof(domain)); moff += sizeof(domain); // includes trailing NUL
    memcpy(msg + moff, service, svc_len); moff += svc_len;
    msg[moff++] = 0;
    memcpy(msg + moff, username, usr_len); moff += usr_len;
    msg[moff++] = 0;
    memcpy(msg + moff, nonce, WD_NONCE_LEN); moff += WD_NONCE_LEN;

    if (wd_verify_p256_signature(pubkey, msg, moff, sig, sig_len)) {
        return PAM_SUCCESS;
    }
    return PAM_AUTH_ERR;
}

PAM_EXTERN int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}
