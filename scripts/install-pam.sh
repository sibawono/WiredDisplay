#!/usr/bin/env bash
set -euo pipefail

# Builds and installs:
# 1. pam_wireddisplay.so (/usr/local/lib/pam/pam_wireddisplay.so) for sudo via /etc/pam.d/sudo_local.
# 2. WiredDisplayAuth.bundle (/Library/Security/SecurityAgentPlugins/WiredDisplayAuth.bundle)
#    registered in authorizationdb (system.login.screensaver, k-of-n: 1) for Lock Screen unlock.
# Run with: sudo scripts/install-pam.sh [--sudo-only]

if [[ "${EUID}" -ne 0 ]]; then
    echo "error: run with sudo (e.g. sudo scripts/install-pam.sh [--with-screensaver])" >&2
    exit 1
fi

WITH_SCREENSAVER=1
PREBUILT=""
AUTO_CONFIRM=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --with-screensaver) WITH_SCREENSAVER=1 ;;
        --sudo-only) WITH_SCREENSAVER=0 ;;
        --yes) AUTO_CONFIRM=1 ;;
        # Use pam_wireddisplay.so and WiredDisplayAuth.bundle from DIR (the app's
        # Install Touch ID button does this), so the Mac needs neither clang nor python3.
        --prebuilt) PREBUILT="${2:?--prebuilt needs a directory}"; shift ;;
        *) echo "unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done

PB=/usr/libexec/PlistBuddy
# Prints the index of NAME in the plist's :rule array; fails if absent.
rule_index() {
    local file="$1" name="$2" i=0 value
    while value=$("${PB}" -c "Print :rule:${i}" "${file}" 2>/dev/null); do
        [[ "${value}" == "${name}" ]] && { echo "${i}"; return 0; }
        i=$((i + 1))
    done
    return 1
}
# True when the plist is class "rule" with a non-empty :rule array.
is_rule_array() {
    [[ "$("${PB}" -c "Print :class" "$1" 2>/dev/null)" == "rule" ]] && "${PB}" -c "Print :rule:0" "$1" >/dev/null 2>&1
}

TARGET_USER="${SUDO_USER:-$(stat -f%Su /dev/console)}"
if [[ -z "${TARGET_USER}" || "${TARGET_USER}" == "root" ]]; then
    echo "error: could not determine target macOS user" >&2
    exit 1
fi
TARGET_HOME=$(dscl . -read "/Users/${TARGET_USER}" NFSHomeDirectory | awk '{print $2}')

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL_DIR="/Library/Application Support/WiredDisplay"
KEY_DIR="${INSTALL_DIR}/pam_keys"
PAM_DIR="/usr/local/lib/pam"
# OpenPAM splits /etc/pam.d/* lines on whitespace, so the .so path must not contain spaces.
PAM_SO="${PAM_DIR}/pam_wireddisplay.so"
OLD_PAM_SO="${INSTALL_DIR}/pam_wireddisplay.so"
AUTH_BUNDLE_DIR="/Library/Security/SecurityAgentPlugins/WiredDisplayAuth.bundle"
AUTH_RULE_NAME="dev.wireddisplay.auth.unlock"
ADMIN_RULE_NAME="dev.wireddisplay.auth.admin"
SCREENSAVER_BACKUP="${INSTALL_DIR}/screensaver_backup.plist"
AUTHDB_BACKUP_DIR="${INSTALL_DIR}/authdb_backups"
ADMIN_RIGHTS=(
    "system.preferences"
    "system.preferences.security"
    "system.preferences.network"
    "system.install.software"
    "system.privilege.admin"
    "com.apple.desktopservices" # Finder: permissions, protected folders
    "authenticate-admin"
    "authenticate-admin-nonshared"
)
KEY_FILE="${KEY_DIR}/${TARGET_USER}.pub"
CACHED_KEY="${TARGET_HOME}/Library/Caches/dev.wireddisplay.host/last_biometric_key.b64"

if [[ ! -f "${CACHED_KEY}" ]]; then
    echo "error: no enrolled iPad biometric key found at ${CACHED_KEY}" >&2
    echo "1. Connect your iPad to WiredDisplay over USB-C." >&2
    echo "2. On the iPad, open Controls > More > Enroll Face ID / Touch ID Key." >&2
    echo "3. Re-run this script." >&2
    exit 1
fi

mkdir -p "${KEY_DIR}" "${PAM_DIR}"
chown root:wheel "${INSTALL_DIR}" "${KEY_DIR}" "${PAM_DIR}"
chmod 755 "${INSTALL_DIR}" "${KEY_DIR}" "${PAM_DIR}"

# Verify parent directories of PAM_SO are root-owned and not group/world-writable (T2:
# prevents privilege escalation on Macs where Homebrew Intel left /usr/local/lib user-owned).
for parent_dir in /usr /usr/local /usr/local/lib /usr/local/lib/pam; do
    if [[ -e "${parent_dir}" ]]; then
        owner_uid=$(stat -f '%u' "${parent_dir}")
        perm_oct=$(stat -f '%Lp' "${parent_dir}")
        if [[ "${owner_uid}" -ne 0 || $((8#${perm_oct} & 022)) -ne 0 ]]; then
            echo "error: refusing to install PAM module because ${parent_dir} is owned by uid ${owner_uid} (mode ${perm_oct}), not root:wheel 755." >&2
            echo "A root-owned PAM path is required to prevent local privilege escalation (note: on Intel Macs, Homebrew may own /usr/local/lib; avoid changing it if Homebrew relies on it)." >&2
            exit 1
        fi
    fi
done

TMP_BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_BUILD_DIR}"' EXIT
if [[ -n "${PREBUILT}" ]]; then
    MODULES="${PREBUILT}"
else
    echo "Building the Touch ID / Face ID modules..."
    MODULES="${TMP_BUILD_DIR}/modules"
    OUT="${MODULES}" "${REPO_ROOT}/scripts/build-pam-modules.sh" >/dev/null
fi
TMP_SO="${MODULES}/pam_wireddisplay.so"
for f in "${TMP_SO}" "${MODULES}/WiredDisplayAuth.bundle"; do
    [[ -e "${f}" ]] || { echo "error: missing ${f}" >&2; exit 1; }
done

# Stage the candidate key into a root-owned 0600 file before computing its fingerprint
# and asking for confirmation (prevents user-cache TOCTOU swapping).
STAGED_KEY="${TMP_BUILD_DIR}/candidate_key.b64"
install -o root -g wheel -m 600 "${CACHED_KEY}" "${STAGED_KEY}"
KEY_RAW_LEN=$(base64 -d < "${STAGED_KEY}" 2>/dev/null | wc -c | tr -d ' ')
if [[ "${KEY_RAW_LEN}" -ne 65 ]]; then
    echo "error: invalid iPad biometric public key (expected 65 raw P-256 bytes, got ${KEY_RAW_LEN})" >&2
    exit 1
fi
FP=$(base64 -d < "${STAGED_KEY}" | shasum -a 256 | cut -c1-16)

if [[ -f "${KEY_FILE}" ]] && cmp -s "${STAGED_KEY}" "${KEY_FILE}"; then
    echo "Keeping already-enrolled iPad biometric key (fingerprint: ${FP})"
elif [[ "${AUTO_CONFIRM}" -ne 1 ]]; then
    echo ""
    echo "iPad biometric public key fingerprint: ${FP}"
    echo "Verify this matches the fingerprint shown on your iPad (Controls > More > Face ID / Touch ID enrolled)."
    if [[ -t 0 ]]; then
        read -r -p "Install this key for sudo, Lock Screen, and admin prompts? [y/N] " REPLY
        if [[ ! "${REPLY}" =~ ^[Yy]$ ]]; then
            echo "Aborted: biometric key was not installed." >&2
            exit 1
        fi
    else
        echo "error: refusing to install a new biometric key without interactive confirmation (pass --yes to override)." >&2
        exit 1
    fi
fi

install -o root -g wheel -m 755 "${TMP_SO}" "${PAM_SO}"
install -o root -g wheel -m 644 "${STAGED_KEY}" "${KEY_FILE}"

echo "Installed ${PAM_SO}"
echo "Enrolled biometric public key for ${TARGET_USER} (fingerprint: ${FP})"

PAM_LINE="auth       sufficient     ${PAM_SO}"
PAM_TCC_DENIED=0

# Writes staged content to target with backup & rollback so a macOS 27+ TCC denial
# (kTCCServiceSystemPolicySysAdminFiles on /etc/pam.d) never leaves a partial file.
pam_write_atomic() {
    local staged="$1" dest="$2"
    local backup=""
    if [[ -f "${dest}" ]]; then
        backup="${TMP_BUILD_DIR}/$(basename "${dest}").orig"
        cp -p "${dest}" "${backup}"
    fi
    if cp "${staged}" "${dest}" 2>/dev/null && chown root:wheel "${dest}" 2>/dev/null && chmod 644 "${dest}" 2>/dev/null; then
        return 0
    fi
    if [[ -n "${backup}" ]]; then
        if ! cmp -s "${backup}" "${dest}" 2>/dev/null; then
            cp -p "${backup}" "${dest}" 2>/dev/null || true
        fi
    else
        rm -f "${dest}" 2>/dev/null || true
    fi
    PAM_TCC_DENIED=1
    echo "warning: macOS blocked writing ${dest} (TCC). Allow Terminal/Installer under Privacy & Security > App Management or Full Disk Access and re-run." >&2
    return 1
}

ensure_pam_entry() {
    local file="$1"
    local staged="${TMP_BUILD_DIR}/$(basename "${file}").staged"
    if [[ ! -f "${file}" ]]; then
        printf "# WiredDisplay iPad Touch ID / Face ID authentication\n%s\n" "${PAM_LINE}" > "${staged}"
        if pam_write_atomic "${staged}" "${file}"; then
            echo "Created ${file}"
        fi
        return 0
    fi
    # Clean up any legacy path containing spaces before checking/inserting the valid path.
    local src="${file}"
    if grep -Fq "${OLD_PAM_SO}" "${file}"; then
        src="${TMP_BUILD_DIR}/$(basename "${file}").clean"
        grep -Fv "${OLD_PAM_SO}" "${file}" > "${src}" || true
    fi
    if grep -Fq "${PAM_SO}" "${src}"; then
        if [[ "${src}" != "${file}" ]]; then
            pam_write_atomic "${src}" "${file}" && echo "Updated ${file}"
        else
            echo "${file} already configured"
        fi
        return 0
    fi
    # Insert right after leading comments so it runs before pam_opendirectory.
    awk -v line="${PAM_LINE}" '
        !inserted && $0 !~ /^#/ && $0 !~ /^[[:space:]]*$/ { print line; inserted=1 }
        { print }
        END { if (!inserted) print line }
    ' "${src}" > "${staged}"
    if pam_write_atomic "${staged}" "${file}"; then
        echo "Updated ${file}"
    fi
}

ensure_pam_entry "/etc/pam.d/sudo_local"

# Remove legacy /etc/pam.d/screensaver entry if present (Lock Screen now uses WiredDisplayAuth.bundle).
if [[ -f "/etc/pam.d/screensaver" ]] && grep -Fq "pam_wireddisplay.so" "/etc/pam.d/screensaver"; then
    CLEAN_SS="${TMP_BUILD_DIR}/screensaver.wd.clean"
    grep -Fv "pam_wireddisplay.so" "/etc/pam.d/screensaver" > "${CLEAN_SS}" || true
    if pam_write_atomic "${CLEAN_SS}" "/etc/pam.d/screensaver"; then
        echo "Cleaned legacy WiredDisplay entry from /etc/pam.d/screensaver"
    fi
fi

# Remove the old module path containing spaces only after /etc/pam.d no longer references it.
if [[ -e "${OLD_PAM_SO}" ]] && ! grep -Fq "${OLD_PAM_SO}" /etc/pam.d/sudo_local /etc/pam.d/screensaver 2>/dev/null; then
    rm -f "${OLD_PAM_SO}"
fi

if [[ "${WITH_SCREENSAVER}" -eq 1 ]]; then
    TMP_BUNDLE="${MODULES}/WiredDisplayAuth.bundle"

    mkdir -p "/Library/Security/SecurityAgentPlugins"
    rm -rf "${AUTH_BUNDLE_DIR}"
    cp -R "${TMP_BUNDLE}" "${AUTH_BUNDLE_DIR}"
    chown -R root:wheel "${AUTH_BUNDLE_DIR}"
    chmod 755 "${AUTH_BUNDLE_DIR}" "${AUTH_BUNDLE_DIR}/Contents" "${AUTH_BUNDLE_DIR}/Contents/MacOS" "${AUTH_BUNDLE_DIR}/Contents/MacOS/WiredDisplayAuth"
    chmod 644 "${AUTH_BUNDLE_DIR}/Contents/Info.plist"
    echo "Installed ${AUTH_BUNDLE_DIR}"

    if [[ ! -f "${SCREENSAVER_BACKUP}" ]]; then
        security authorizationdb read system.login.screensaver > "${SCREENSAVER_BACKUP}" 2>/dev/null
        chown root:wheel "${SCREENSAVER_BACKUP}"
        chmod 644 "${SCREENSAVER_BACKUP}"
        echo "Backed up system.login.screensaver to ${SCREENSAVER_BACKUP}"
    fi

    RULE_PLIST="${TMP_BUILD_DIR}/auth_rule.plist"
    cat > "${RULE_PLIST}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>class</key>
    <string>evaluate-mechanisms</string>
    <key>comment</key>
    <string>WiredDisplay iPad Touch ID / Face ID Lock Screen unlock</string>
    <key>mechanisms</key>
    <array>
        <string>WiredDisplayAuth:unlock,privileged</string>
    </array>
    <key>shared</key>
    <false/>
    <key>tries</key>
    <integer>1</integer>
</dict>
</plist>
EOF
    security authorizationdb write "${AUTH_RULE_NAME}" < "${RULE_PLIST}" 2>/dev/null

    SS_CURRENT="${TMP_BUILD_DIR}/ss_current.plist"
    SS_UPDATED="${TMP_BUILD_DIR}/ss_updated.plist"
    security authorizationdb read system.login.screensaver > "${SS_CURRENT}" 2>/dev/null
    if ! is_rule_array "${SS_CURRENT}"; then
        echo "error: unexpected system.login.screensaver structure; refusing to modify" >&2
        exit 1
    fi
    cp "${SS_CURRENT}" "${SS_UPDATED}"
    rule_index "${SS_UPDATED}" "${AUTH_RULE_NAME}" >/dev/null || "${PB}" -c "Add :rule:0 string ${AUTH_RULE_NAME}" "${SS_UPDATED}"
    "${PB}" -c "Print :k-of-n" "${SS_UPDATED}" >/dev/null 2>&1 || "${PB}" -c "Add :k-of-n integer 1" "${SS_UPDATED}"
    security authorizationdb write system.login.screensaver < "${SS_UPDATED}" 2>/dev/null
    echo "Registered ${AUTH_RULE_NAME} in system.login.screensaver (k-of-n: 1, fast-fail to Mac password)"

    ADMIN_RULE_PLIST="${TMP_BUILD_DIR}/admin_rule.plist"
    cat > "${ADMIN_RULE_PLIST}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>class</key>
    <string>evaluate-mechanisms</string>
    <key>comment</key>
    <string>WiredDisplay iPad Touch ID / Face ID macOS admin dialog auth</string>
    <key>mechanisms</key>
    <array>
        <string>WiredDisplayAuth:admin,privileged</string>
    </array>
    <key>shared</key>
    <false/>
    <key>timeout</key>
    <integer>300</integer>
    <key>tries</key>
    <integer>1</integer>
</dict>
</plist>
EOF
    security authorizationdb write "${ADMIN_RULE_NAME}" < "${ADMIN_RULE_PLIST}" 2>/dev/null

    mkdir -p "${AUTHDB_BACKUP_DIR}"
    chown root:wheel "${AUTHDB_BACKUP_DIR}"
    chmod 755 "${AUTHDB_BACKUP_DIR}"

    for right in "${ADMIN_RIGHTS[@]}"; do
        CUR_PLIST="${TMP_BUILD_DIR}/${right}.cur.plist"
        if ! security authorizationdb read "${right}" > "${CUR_PLIST}" 2>/dev/null; then
            continue
        fi
        ORIG_SUBRULE="dev.wireddisplay.auth.orig.${right}"
        ORIG_PLIST="${TMP_BUILD_DIR}/${right}.orig.plist"
        # Already wrapped by an earlier install: keep its saved original and rewrite the
        # wrapper below, so older installs also get the root bypass.
        if ! { is_rule_array "${CUR_PLIST}" && rule_index "${CUR_PLIST}" "${ADMIN_RULE_NAME}" >/dev/null; }; then
            BACKUP_FILE="${AUTHDB_BACKUP_DIR}/${right}.plist"
            if [[ ! -f "${BACKUP_FILE}" ]]; then
                cp "${CUR_PLIST}" "${BACKUP_FILE}"
                chown root:wheel "${BACKUP_FILE}"
                chmod 644 "${BACKUP_FILE}"
            fi
            security authorizationdb write "${ORIG_SUBRULE}" < "${CUR_PLIST}" 2>/dev/null || {
                echo "Note: macOS kept its own rule for ${right}; leaving it unchanged"
                continue
            }
        fi
        security authorizationdb read "${ORIG_SUBRULE}" > "${ORIG_PLIST}" 2>/dev/null || continue
        # Where macOS lets root through without a dialog (allow-root), keep it that way:
        # try Apple's "is-root" rule first. Otherwise a root daemon such as mdmclient asking
        # for system.privilege.admin waits on an iPad Touch ID prompt nobody asked for.
        ROOT_FIRST=""
        if [[ "$("${PB}" -c "Print :allow-root" "${ORIG_PLIST}" 2>/dev/null)" == "true" ]]; then
            ROOT_FIRST="<string>is-root</string>"
        fi
        WRAPPED_PLIST="${TMP_BUILD_DIR}/${right}.wrapped.plist"
        cat > "${WRAPPED_PLIST}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>class</key>
    <string>rule</string>
    <key>comment</key>
    <string>WiredDisplay parallel Touch ID / Face ID + macOS password fallback</string>
    <key>k-of-n</key>
    <integer>1</integer>
    <key>rule</key>
    <array>
        ${ROOT_FIRST}
        <string>${ADMIN_RULE_NAME}</string>
        <string>${ORIG_SUBRULE}</string>
    </array>
</dict>
</plist>
EOF
        # macOS refuses to rewrite some built-in rules (authenticate-admin on macOS 27): that
        # right keeps Apple's rule, and the install goes on instead of stopping here.
        security authorizationdb write "${right}" < "${WRAPPED_PLIST}" 2>/dev/null ||
            echo "Note: macOS kept its own rule for ${right}; leaving it unchanged"
    done
    echo "Registered ${ADMIN_RULE_NAME} for macOS admin dialogs (parallel k-of-n: 1)"
fi

echo ""
if [[ "${PAM_TCC_DENIED}" -eq 1 ]]; then
    echo "Done (with warning): macOS TCC blocked editing /etc/pam.d/sudo_local." >&2
    echo "  Lock Screen / Admin Touch ID was installed, but sudo Touch ID needs Terminal/Installer" >&2
    echo "  allowed in System Settings > Privacy & Security > App Management or Full Disk Access." >&2
else
    echo "Done!"
    echo "  Test sudo:          sudo -k && sudo -v"
fi
if [[ "${WITH_SCREENSAVER}" -eq 1 ]]; then
    echo "  Test Lock Screen:   Control+Command+Q -> press Enter -> Touch ID on iPad"
    echo "  Test Admin Dialog:  Unlock a System Settings lock or install a .pkg -> Touch ID on iPad"
fi
echo "  To remove later:    Uninstall in the Touch ID & Security tab, or sudo scripts/uninstall-pam.sh"
