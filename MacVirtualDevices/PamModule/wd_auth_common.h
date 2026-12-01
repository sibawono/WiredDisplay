// wd_auth_common.h — shared root-to-Secure-Enclave key loading and ECDSA P-256 verification
// for pam_wireddisplay.so and WiredDisplayAuth.bundle.

#ifndef WD_AUTH_COMMON_H
#define WD_AUTH_COMMON_H

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/acl.h>
#include <sys/stat.h>
#include <unistd.h>

#define WD_NONCE_LEN 32
#define WD_PUBKEY_LEN 65
#define WD_MAX_SIG_LEN 128

static int wd_is_safe_username(const char *user) {
    if (!user || user[0] == '\0') return 0;
    for (const unsigned char *p = (const unsigned char *)user; *p; p++) {
        if ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') ||
            (*p >= '0' && *p <= '9') || *p == '_' || *p == '-' || *p == '.') {
            continue;
        }
        return 0;
    }
    if (strcmp(user, ".") == 0 || strcmp(user, "..") == 0) return 0;
    return 1;
}

static int wd_b64_val(unsigned char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static int wd_decode_base64(const char *src, uint8_t *dst, size_t max_out, size_t *out_len) {
    uint32_t acc = 0;
    int bits = 0;
    size_t written = 0;
    for (const unsigned char *p = (const unsigned char *)src; *p; p++) {
        if (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') continue;
        if (*p == '=') break;
        int v = wd_b64_val(*p);
        if (v < 0) return -1;
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (written >= max_out) return -1;
            dst[written++] = (uint8_t)((acc >> bits) & 0xFF);
        }
    }
    *out_len = written;
    return 0;
}

static int wd_check_secure_fd(int fd, int is_dir, int reject_acl, struct stat *out_st) {
    struct stat st;
    if (fstat(fd, &st) != 0) return -1;
    if (st.st_uid != 0 || (st.st_mode & 0022) != 0) return -1;
    if (is_dir ? !S_ISDIR(st.st_mode) : !S_ISREG(st.st_mode)) return -1;
    if (!is_dir && st.st_nlink != 1) return -1;
    if (reject_acl) {
        errno = 0;
        acl_t acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED);
        if (!acl) {
            if (errno != ENOENT) return -1;
        } else {
            if (acl_valid(acl) != 0) {
                acl_free(acl);
                return -1;
            }
            acl_entry_t entry = NULL;
            // Darwin returns 0 when an entry exists; reject any extended/inherited ACL.
            int has_entry = (acl_get_entry(acl, ACL_FIRST_ENTRY, &entry) == 0);
            acl_free(acl);
            if (has_entry) return -1;
        }
    }
    if (out_st) *out_st = st;
    return 0;
}

static int wd_open_secure_pubkey_fd(const char *username, struct stat *out_st) {
    static const char *const kDirs[] = {"Library", "Application Support", "WiredDisplay", "pam_keys"};
    char filename[128];
    int n = snprintf(filename, sizeof(filename), "%s.pub", username);
    if (n <= 0 || (size_t)n >= sizeof(filename)) return -1;

    int cur = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (cur < 0) return -1;
    if (wd_check_secure_fd(cur, 1, 0, NULL) != 0) {
        close(cur);
        return -1;
    }

    for (size_t i = 0; i < sizeof(kDirs) / sizeof(kDirs[0]); i++) {
        int next = openat(cur, kDirs[i], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        close(cur);
        if (next < 0) return -1;
        int reject_acl = (i >= 2);
        if (wd_check_secure_fd(next, 1, reject_acl, NULL) != 0) {
            close(next);
            return -1;
        }
        cur = next;
    }

    int fd = openat(cur, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    close(cur);
    if (fd < 0) return -1;
    if (wd_check_secure_fd(fd, 0, 1, out_st) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static int wd_load_enrolled_pubkey(const char *username, uint8_t out_key[WD_PUBKEY_LEN]) {
    if (!wd_is_safe_username(username)) return -1;

    struct stat before;
    int fd = wd_open_secure_pubkey_fd(username, &before);
    if (fd < 0) return -1;
    if (before.st_size <= 0 || before.st_size > 512) {
        close(fd);
        return -1;
    }

    char buf[513];
    size_t expected = (size_t)before.st_size;
    size_t got = 0;
    while (got < expected) {
        ssize_t r = read(fd, buf + got, expected - got);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) {
            close(fd);
            return -1;
        }
        got += (size_t)r;
    }
    char extra = 0;
    struct stat after;
    if (read(fd, &extra, 1) != 0 || fstat(fd, &after) != 0 ||
        before.st_size != after.st_size ||
        before.st_mtimespec.tv_sec != after.st_mtimespec.tv_sec ||
        before.st_mtimespec.tv_nsec != after.st_mtimespec.tv_nsec) {
        close(fd);
        return -1;
    }
    close(fd);
    buf[got] = '\0';

    size_t decoded_len = 0;
    if (wd_decode_base64(buf, out_key, WD_PUBKEY_LEN, &decoded_len) != 0) return -1;
    if (decoded_len != WD_PUBKEY_LEN || out_key[0] != 0x04) return -1;
    return 0;
}

static int wd_verify_p256_signature(const uint8_t pubkey_bytes[WD_PUBKEY_LEN],
                                    const uint8_t *msg, size_t msg_len,
                                    const uint8_t *sig, size_t sig_len) {
    CFDataRef keyData = CFDataCreate(kCFAllocatorDefault, pubkey_bytes, WD_PUBKEY_LEN);
    if (!keyData) return 0;

    int keySize = 256;
    CFNumberRef sizeNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &keySize);
    const void *keys[] = {kSecAttrKeyType, kSecAttrKeyClass, kSecAttrKeySizeInBits};
    const void *vals[] = {kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClassPublic, sizeNum};
    CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 3,
                                               &kCFTypeDictionaryKeyCallBacks,
                                               &kCFTypeDictionaryValueCallBacks);
    CFRelease(sizeNum);
    if (!attrs) {
        CFRelease(keyData);
        return 0;
    }

    SecKeyRef pubKey = SecKeyCreateWithData(keyData, attrs, NULL);
    CFRelease(attrs);
    CFRelease(keyData);
    if (!pubKey) return 0;

    CFDataRef msgData = CFDataCreate(kCFAllocatorDefault, msg, (CFIndex)msg_len);
    CFDataRef sigData = CFDataCreate(kCFAllocatorDefault, sig, (CFIndex)sig_len);
    Boolean ok = false;
    if (msgData && sigData) {
        ok = SecKeyVerifySignature(pubKey, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                   msgData, sigData, NULL);
    }
    if (msgData) CFRelease(msgData);
    if (sigData) CFRelease(sigData);
    CFRelease(pubKey);
    return ok ? 1 : 0;
}

#endif // WD_AUTH_COMMON_H
