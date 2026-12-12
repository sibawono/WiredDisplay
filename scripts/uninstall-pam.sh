#!/usr/bin/env bash
set -euo pipefail

# Cleanly removes pam_wireddisplay.so from /etc/pam.d/sudo_local and /etc/pam.d/screensaver,
# unregisters WiredDisplayAuth.bundle from authorizationdb (system.login.screensaver),
# and deletes installed files under /Library/Application Support/WiredDisplay.

if [[ "${EUID}" -ne 0 ]]; then
    echo "error: run with sudo (sudo scripts/uninstall-pam.sh)" >&2
    exit 1
fi

INSTALL_DIR="/Library/Application Support/WiredDisplay"
PAM_SO="/usr/local/lib/pam/pam_wireddisplay.so"
OLD_PAM_SO="${INSTALL_DIR}/pam_wireddisplay.so"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT
PAM_TCC_DENIED=0

remove_pam_entry() {
    local file="$1"
    [[ -f "${file}" ]] || return 0
    if grep -Fq "pam_wireddisplay.so" "${file}"; then
        local backup="${TMP_DIR}/$(basename "${file}").orig"
        local staged="${TMP_DIR}/$(basename "${file}").clean"
        cp -p "${file}" "${backup}"
        grep -Fv "pam_wireddisplay.so" "${file}" > "${staged}" || true
        if cp "${staged}" "${file}" 2>/dev/null && chown root:wheel "${file}" 2>/dev/null && chmod 644 "${file}" 2>/dev/null; then
            echo "Removed WiredDisplay entry from ${file}"
        else
            if ! cmp -s "${backup}" "${file}" 2>/dev/null; then
                cp -p "${backup}" "${file}" 2>/dev/null || true
            fi
            PAM_TCC_DENIED=1
            echo "warning: macOS blocked modifying ${file} (TCC); continuing uninstall of remaining components." >&2
        fi
    fi
}

remove_pam_entry "/etc/pam.d/sudo_local"
remove_pam_entry "/etc/pam.d/screensaver"

AUTH_BUNDLE_DIR="/Library/Security/SecurityAgentPlugins/WiredDisplayAuth.bundle"
AUTH_RULE_NAME="dev.wireddisplay.auth.unlock"
ADMIN_RULE_NAME="dev.wireddisplay.auth.admin"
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

SCREENSAVER_STILL_REF=0
ADMIN_STILL_REF=0

# TMP_DIR was already initialized at the top for TCC-safe PAM rollback.
SS_READ_ERR="${TMP_DIR}/ss.read.err"
if security authorizationdb read system.login.screensaver > "${TMP_DIR}/ss.plist" 2>"${SS_READ_ERR}"; then
    if rule_index "${TMP_DIR}/ss.plist" "${AUTH_RULE_NAME}" >/dev/null; then
        cp "${TMP_DIR}/ss.plist" "${TMP_DIR}/ss_clean.plist"
        while IDX=$(rule_index "${TMP_DIR}/ss_clean.plist" "${AUTH_RULE_NAME}"); do
            "${PB}" -c "Delete :rule:${IDX}" "${TMP_DIR}/ss_clean.plist"
        done
        if security authorizationdb write system.login.screensaver < "${TMP_DIR}/ss_clean.plist" 2>/dev/null; then
            echo "Removed ${AUTH_RULE_NAME} from system.login.screensaver"
        else
            SCREENSAVER_STILL_REF=1
            echo "error: macOS refused updating system.login.screensaver; keeping ${AUTH_RULE_NAME} and WiredDisplayAuth.bundle so Lock Screen stays intact." >&2
        fi
    fi
elif ! grep -qiE "not found|-60005|unknown right" "${SS_READ_ERR}" 2>/dev/null; then
    SCREENSAVER_STILL_REF=1
    echo "error: could not read system.login.screensaver; keeping ${AUTH_RULE_NAME} and WiredDisplayAuth.bundle intact." >&2
fi
if [[ "${SCREENSAVER_STILL_REF}" -eq 0 ]]; then
    security authorizationdb remove "${AUTH_RULE_NAME}" 2>/dev/null || true
fi

for right in "${ADMIN_RIGHTS[@]}"; do
    ORIG_SUBRULE="dev.wireddisplay.auth.orig.${right}"
    CUR_PLIST="${TMP_DIR}/${right}.cur.plist"
    RESTORE_PLIST="${TMP_DIR}/${right}.restore.plist"

    # Skip rights that genuinely do not exist on this macOS version, or are not wrapped by WiredDisplay.
    # If reading fails for any other reason, conservatively preserve the plugin/rule (D6).
    READ_ERR="${TMP_DIR}/${right}.read.err"
    if ! security authorizationdb read "${right}" > "${CUR_PLIST}" 2>"${READ_ERR}"; then
        if grep -qiE "not found|-60005|unknown right" "${READ_ERR}" 2>/dev/null; then
            security authorizationdb remove "${ORIG_SUBRULE}" 2>/dev/null || true
            continue
        fi
        ADMIN_STILL_REF=1
        echo "error: could not read ${right}; keeping ${ADMIN_RULE_NAME} and WiredDisplayAuth.bundle intact." >&2
        continue
    fi
    if ! rule_index "${CUR_PLIST}" "${ADMIN_RULE_NAME}" >/dev/null; then
        security authorizationdb remove "${ORIG_SUBRULE}" 2>/dev/null || true
        continue
    fi

    if security authorizationdb read "${ORIG_SUBRULE}" > "${RESTORE_PLIST}" 2>/dev/null; then
        if security authorizationdb write "${right}" < "${RESTORE_PLIST}" 2>/dev/null; then
            security authorizationdb remove "${ORIG_SUBRULE}" 2>/dev/null || true
            echo "Restored ${right}"
        else
            ADMIN_STILL_REF=1
            echo "error: macOS refused restoring ${right}; keeping ${ADMIN_RULE_NAME} and ${ORIG_SUBRULE} intact." >&2
        fi
    elif [[ -f "${AUTHDB_BACKUP_DIR}/${right}.plist" ]]; then
        if security authorizationdb write "${right}" < "${AUTHDB_BACKUP_DIR}/${right}.plist" 2>/dev/null; then
            echo "Restored ${right} from backup"
        else
            ADMIN_STILL_REF=1
            echo "error: macOS refused restoring ${right} from backup; keeping ${ADMIN_RULE_NAME} intact." >&2
        fi
    else
        ADMIN_STILL_REF=1
        echo "error: ${right} still references ${ADMIN_RULE_NAME} and no original backup was found; keeping plugin intact." >&2
    fi
done

if [[ "${ADMIN_STILL_REF}" -eq 0 ]]; then
    security authorizationdb remove "${ADMIN_RULE_NAME}" 2>/dev/null || true
fi

if [[ "${SCREENSAVER_STILL_REF}" -eq 0 && "${ADMIN_STILL_REF}" -eq 0 ]]; then
    rm -rf "${AUTH_BUNDLE_DIR}"
else
    echo "warning: preserved ${AUTH_BUNDLE_DIR} because at least one macOS authorization rule still references it." >&2
fi

# Never delete pam_wireddisplay.so or pam_keys if any /etc/pam.d file still references it
# (otherwise sudo fails with a fatal PAM system error before asking for a password).
PAM_STILL_REF=0
for pam_file in /etc/pam.d/sudo_local /etc/pam.d/screensaver; do
    if [[ -f "${pam_file}" ]] && grep -Fq "pam_wireddisplay.so" "${pam_file}" 2>/dev/null; then
        PAM_STILL_REF=1
    fi
done

if [[ "${PAM_TCC_DENIED}" -eq 0 && "${PAM_STILL_REF}" -eq 0 ]]; then
    rm -f "${PAM_SO}" "${OLD_PAM_SO}"
    rm -rf "${INSTALL_DIR}/pam_keys"
else
    echo "error: /etc/pam.d still references pam_wireddisplay.so (macOS TCC blocked editing it); preserving ${PAM_SO} and enrolled keys so sudo continues to work." >&2
    echo "Grant Full Disk Access to Terminal in System Settings > Privacy & Security, then run Uninstall again." >&2
fi

if [[ "${PAM_TCC_DENIED}" -eq 1 || "${PAM_STILL_REF}" -eq 1 || "${SCREENSAVER_STILL_REF}" -eq 1 || "${ADMIN_STILL_REF}" -eq 1 ]]; then
    echo "Uninstall incomplete: preserved referenced PAM/authorization components so sudo and Lock Screen stay safe." >&2
    exit 1
else
    echo "Removed ${PAM_SO}, ${AUTH_BUNDLE_DIR}, and enrolled PAM keys."
fi
