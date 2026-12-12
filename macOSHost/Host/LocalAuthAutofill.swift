import AppKit
import ApplicationServices
import Foundation
import OpenDirectory
import os
import Security
import WDHostCore
import WDSession

/// Opt-in autofill for macOS LocalAuthentication (`coreautha`) password sheets
/// (such as Privacy & Security, which bypasses both PAM and AuthorizationPlugin).
///
/// Security model:
/// 1. Disabled by default (`wd.localAuthAutofillEnabled = false`); zero polling wakeups while disabled.
/// 2. Only targets processes with bundle ID `com.apple.LocalAuthentication.UIAgent`
///    verified as Apple Platform signed (`anchor apple and identifier "..."`) via `SecCodeCheckValidity`,
///    and never runs while the Mac screen is locked or while an active system PAM/AuthPlugin session is running.
/// 3. Never injects until the connected iPad signs a fresh 32-byte nonce in its Secure Enclave
///    and the ECDSA P-256 signature verifies locally against the enrolled public key (fail-closed if root key is untrusted).
/// 4. Reads the Mac login password from Keychain only after verification succeeds, binds to the exact `coreautha` PID,
///    and writes via `kAXValueAttribute` (immune to Secure Event Input, never sent as keystrokes).
/// 5. Detects stale/changed Mac passwords post-injection and automatically suspends (`.passwordExpired`)
///    to prevent repeated failed-auth attempts against OpenDirectory.
final class LocalAuthAutofill: @unchecked Sendable {
    static let enabledKey = "wd.localAuthAutofillEnabled"
    static let coreAuthABundleID = "com.apple.LocalAuthentication.UIAgent"
    static let systemSettingsBundleID = "com.apple.systempreferences"
    static let allowedAppleAuthBundleIDs: [String] = [
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.LocalAuthenticationRemoteService",
        "com.apple.SecurityAgent",
        "com.apple.systempreferences",
    ]
    private static let keychainService = "dev.wireddisplay.localauth.password"

    typealias Status = LocalAuthAutofillStatus

    private enum DialogState {
        case notPresent
        case untrusted
        case ready(pid: pid_t, window: AXUIElement, ui: AXUIElement, field: AXUIElement, promptText: String?)
        case touchID(pid: pid_t, window: AXUIElement, ui: AXUIElement, usePasswordButton: AXUIElement, promptText: String?)
    }

    private let queue = DispatchQueue(label: "dev.wireddisplay.localauth", qos: .utility)
    private let stateLock = OSAllocatedUnfairLock(initialState: (
        enabled: UserDefaults.standard.bool(forKey: LocalAuthAutofill.enabledKey),
        started: false,
        hasPassword: LocalAuthAutofill.queryHasStoredPassword(),
        passwordExpired: false,
        inFlight: false,
        dialogHandled: false,
        cooldownUntil: TimeInterval(0),
        lastSkippedPID: pid_t(0)
    ))
    private var timer: DispatchSourceTimer?

    /// Requests a live Secure Enclave signature from an eligible connected iPad.
    /// Returns the response and the iPad's live P-256 public key (used only if no root-installed key file exists).
    var onRequestBiometricAuth: (@Sendable (PamBridgeServer.Request) -> (PamBridgeServer.Response, [UInt8]?))?
    /// Returns true if an eligible iPad is currently connected and can answer biometric prompts.
    var onCanAnswerBiometric: (@Sendable () -> Bool)?
    /// Returns true if a Lock Screen or AuthorizationPlugin admin prompt is already active on the iPad.
    var onHasActiveSystemAuth: (@Sendable () -> Bool)?
    /// Notifies the menu bar UI when enabled/password/expired state changes.
    var onChange: (@Sendable () -> Void)?

    var isEnabled: Bool {
        stateLock.withLock { $0.enabled }
    }

    var hasPassword: Bool {
        stateLock.withLock { $0.hasPassword }
    }

    var status: Status {
        let snap = stateLock.withLock { (enabled: $0.enabled, hasPassword: $0.hasPassword, expired: $0.passwordExpired) }
        return LocalAuthAutofillStatus.evaluate(
            enabled: snap.enabled,
            accessibilityGranted: AXIsProcessTrusted(),
            hasStoredPassword: snap.hasPassword,
            passwordExpired: snap.expired
        )
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        let shouldRunTimer: Bool = stateLock.withLock { st in
            st.enabled = enabled
            if !enabled {
                st.dialogHandled = false
            }
            return st.started && st.enabled
        }
        Log.info("localauth: autofill \(enabled ? "enabled" : "disabled")")
        queue.async { [self] in
            if shouldRunTimer {
                startTimerLocked()
            } else {
                stopTimerLocked()
            }
        }
        onChange?()
    }

    func start() {
        let shouldRunTimer: Bool = stateLock.withLock { st in
            st.started = true
            return st.enabled
        }
        if shouldRunTimer {
            queue.async { [self] in startTimerLocked() }
        }
    }

    func stop() {
        stateLock.withLock { $0.started = false }
        queue.async { [self] in stopTimerLocked() }
    }

    private func startTimerLocked() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.5, repeating: .milliseconds(400), leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            self?.pollTick()
        }
        timer = t
        t.resume()
    }

    private func stopTimerLocked() {
        timer?.cancel()
        timer = nil
    }

    // MARK: - Keychain & OpenDirectory Password Verification

    static func verifyLoginPassword(_ password: String) -> Bool {
        guard !password.isEmpty else { return false }
        do {
            let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
            let record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
            try record.verifyPassword(password)
            return true
        } catch {
            return false
        }
    }

    private static func baseKeychainQuery(dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: NSUserName(),
        ]
        if dataProtection {
            q[kSecUseDataProtectionKeychain as String] = true
        }
        return q
    }

    @discardableResult
    func savePassword(_ password: String) -> Bool {
        guard var data = password.data(using: .utf8) else { return false }
        defer {
            data.resetBytes(in: 0..<data.count)
        }
        SecItemDelete(Self.baseKeychainQuery(dataProtection: true) as CFDictionary)
        var dpAdd = Self.baseKeychainQuery(dataProtection: true)
        dpAdd[kSecValueData as String] = data
        dpAdd[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var st = SecItemAdd(dpAdd as CFDictionary, nil)
        if st == errSecMissingEntitlement {
            SecItemDelete(Self.baseKeychainQuery(dataProtection: false) as CFDictionary)
            var legacyAdd = Self.baseKeychainQuery(dataProtection: false)
            legacyAdd[kSecValueData as String] = data
            legacyAdd[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            st = SecItemAdd(legacyAdd as CFDictionary, nil)
        }
        if st != errSecSuccess {
            Log.warn("localauth: Keychain save failed (OSStatus \(st))")
            return false
        }
        stateLock.withLock {
            $0.hasPassword = true
            $0.passwordExpired = false
            $0.dialogHandled = false
        }
        Log.info("localauth: Mac login password saved to Keychain")
        onChange?()
        return true
    }

    func clearPassword() {
        SecItemDelete(Self.baseKeychainQuery(dataProtection: true) as CFDictionary)
        SecItemDelete(Self.baseKeychainQuery(dataProtection: false) as CFDictionary)
        stateLock.withLock {
            $0.hasPassword = false
            $0.passwordExpired = false
            $0.dialogHandled = false
        }
        Log.info("localauth: Mac login password removed from Keychain")
        onChange?()
    }

    private static func loadPassword() -> String? {
        var dpQuery = baseKeychainQuery(dataProtection: true)
        dpQuery[kSecReturnData as String] = true
        dpQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var ref: AnyObject?
        var st = SecItemCopyMatching(dpQuery as CFDictionary, &ref)
        if st == errSecMissingEntitlement {
            var legacyQuery = baseKeychainQuery(dataProtection: false)
            legacyQuery[kSecReturnData as String] = true
            legacyQuery[kSecMatchLimit as String] = kSecMatchLimitOne
            st = SecItemCopyMatching(legacyQuery as CFDictionary, &ref)
        }
        guard st == errSecSuccess, var data = ref as? Data else { return nil }
        defer { data.resetBytes(in: 0..<data.count) }
        return String(data: data, encoding: .utf8)
    }

    private static func queryHasStoredPassword() -> Bool {
        var dpQuery = baseKeychainQuery(dataProtection: true)
        dpQuery[kSecReturnAttributes as String] = false
        dpQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        let st = SecItemCopyMatching(dpQuery as CFDictionary, nil)
        if st == errSecSuccess { return true }
        if st != errSecMissingEntitlement { return false }
        var legacyQuery = baseKeychainQuery(dataProtection: false)
        legacyQuery[kSecReturnAttributes as String] = false
        legacyQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(legacyQuery as CFDictionary, nil) == errSecSuccess
    }

    // MARK: - Polling & Biometric Challenge Flow

    private static func isScreenLocked() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let locked = dict["ScreenIsLocked"] as? Bool { return locked }
        return false
    }

    private func pollTick() {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldCheck: Bool = stateLock.withLock { st in
            guard st.enabled, st.hasPassword, !st.passwordExpired, !st.inFlight, now >= st.cooldownUntil else {
                return false
            }
            return true
        }
        guard shouldCheck else { return }
        guard AXIsProcessTrusted(), !Self.isScreenLocked() else { return }
        guard onHasActiveSystemAuth?() != true else { return }

        let dialog = detectDialog()
        let targetPID: pid_t
        let promptText: String?
        switch dialog {
        case .notPresent:
            stateLock.withLock { $0.dialogHandled = false }
            return
        case .untrusted:
            stateLock.withLock { $0.dialogHandled = true }
            Log.warn("localauth: ignored coreautha window that failed Apple Platform code-signature check")
            return
        case .ready(let pid, _, _, _, let text):
            targetPID = pid
            promptText = text
        case .touchID(let pid, _, _, _, let text):
            targetPID = pid
            promptText = text
        }

        guard onCanAnswerBiometric?() == true else { return }

        let claimed: Bool = stateLock.withLock { st in
            guard !st.dialogHandled, !st.inFlight else { return false }
            st.dialogHandled = true
            st.inFlight = true
            return true
        }
        guard claimed else { return }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.runChallengeAndInject(expectedPID: targetPID, promptText: promptText)
        }
    }

    private func runChallengeAndInject(expectedPID: pid_t, promptText: String?) {
        defer {
            stateLock.withLock {
                $0.inFlight = false
                $0.cooldownUntil = ProcessInfo.processInfo.systemUptime + 2.0
            }
        }

        let username = NSUserName()
        var nonce = [UInt8](repeating: 0, count: BiometricAuthMessage.nonceLength)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess else {
            Log.warn("localauth: SecRandomCopyBytes failed")
            return
        }

        let reason = LocalAuthPolicy.sanitizePromptReason(promptText, username: username)
        let request = PamBridgeServer.Request(
            service: "localauth",
            username: username,
            reason: reason,
            nonce: nonce,
            timeoutSeconds: 20
        )
        Log.info("localauth: coreautha sheet detected (pid \(expectedPID)); requesting iPad Touch ID / Face ID")
        guard let (response, liveKey) = onRequestBiometricAuth?(request) else { return }
        guard response.status == 0, !response.signature.isEmpty else {
            Log.info("localauth: iPad declined or cancelled (status \(response.status))")
            return
        }

        let rootResult = Self.loadRootEnrolledPublicKey(username: username)
        if case .untrusted = rootResult {
            Log.warn("localauth: root-installed key file exists but failed security checks; failing closed")
            return
        }
        guard let pubKey = LocalAuthPolicy.selectVerificationKey(rootKey: rootResult, liveKey: liveKey) else {
            Log.warn("localauth: no enrolled P-256 public key available to verify signature")
            return
        }

        let canonical = BiometricAuthMessage.canonical(service: "localauth", username: username, nonce: nonce)
        guard Self.verifyP256Signature(publicKey: pubKey, message: canonical, signature: response.signature) else {
            Log.warn("localauth: ECDSA P-256 signature verification failed; refusing autofill")
            return
        }

        guard !Self.isScreenLocked() else {
            Log.info("localauth: screen locked before injection; aborting")
            return
        }

        guard let password = Self.loadPassword(), !password.isEmpty else {
            Log.warn("localauth: signature verified but no password in Keychain")
            return
        }

        // Re-check coreautha dialog after biometric approval (same PID, still Apple-signed and open).
        var injected = false
        switch detectDialog() {
        case .ready(let pid, let window, let ui, let field, _) where pid == expectedPID:
            Log.info("localauth: iPad signature verified; filling coreautha password sheet")
            injected = injectAndSubmit(password: password, field: field, window: window, ui: ui)
        case .touchID(let pid, _, _, let usePasswordButton, _) where pid == expectedPID:
            Log.info("localauth: iPad signature verified; switching coreautha from Touch ID to password field")
            let err = AXUIElementPerformAction(usePasswordButton, kAXPressAction as CFString)
            guard err == .success else {
                Log.warn("localauth: AXPress 'Use Password...' failed (AXError \(err.rawValue))")
                return
            }
            for _ in 0..<15 {
                Thread.sleep(forTimeInterval: 0.1)
                guard !Self.isScreenLocked() else {
                    Log.info("localauth: screen locked while waiting for password field; aborting")
                    return
                }
                if case .ready(let nextPID, let window, let ui, let field, _) = detectDialog(),
                   nextPID == expectedPID {
                    injected = injectAndSubmit(password: password, field: field, window: window, ui: ui)
                    break
                }
            }
            if !injected {
                Log.warn("localauth: password field did not appear after pressing 'Use Password...'")
            }
        case .ready, .touchID:
            Log.warn("localauth: coreautha PID changed during approval; refusing injection")
        case .notPresent, .untrusted:
            Log.info("localauth: coreautha sheet dismissed or untrusted before injection")
        }

        // Post-injection stale-password protection: if the exact same sheet is still open after ~1 s,
        // verify once against OpenDirectory; if the Mac password has changed, suspend to prevent lockout.
        if injected {
            Thread.sleep(forTimeInterval: 1.0)
            if case .ready(let stillPID, _, _, _, _) = detectDialog(), stillPID == expectedPID {
                if !Self.verifyLoginPassword(password) {
                    Log.warn("localauth: stored Keychain password no longer matches macOS login password; suspending autofill")
                    stateLock.withLock { $0.passwordExpired = true }
                    onChange?()
                }
            }
        }
    }

    // MARK: - Cryptographic & Hardened Root Key Loading

    private static func isSafeUsername(_ user: String) -> Bool {
        guard !user.isEmpty, user != ".", user != ".." else { return false }
        return user.unicodeScalars.allSatisfy { s in
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") ||
            (s >= "0" && s <= "9") || s == "_" || s == "-" || s == "."
        }
    }

    private static func checkSecureFD(_ fd: Int32, isDir: Bool, rejectACL: Bool) -> stat? {
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        guard st.st_uid == 0, (st.st_mode & 0o022) == 0 else { return nil }
        let kind = st.st_mode & S_IFMT
        if isDir ? (kind != S_IFDIR) : (kind != S_IFREG) { return nil }
        if !isDir && st.st_nlink != 1 { return nil }
        if rejectACL {
            errno = 0
            if let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) {
                defer { acl_free(UnsafeMutableRawPointer(acl)) }
                guard acl_valid(acl) == 0 else { return nil }
                var entry: acl_entry_t?
                if acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == 0 {
                    return nil
                }
            } else if errno != ENOENT {
                return nil
            }
        }
        return st
    }

    /// Loads `/Library/Application Support/WiredDisplay/pam_keys/<username>.pub` using
    /// segment-by-segment `openat(..., O_NOFOLLOW | O_CLOEXEC)` + ACL and fstat stability checks.
    static func loadRootEnrolledPublicKey(username: String) -> RootKeyLoadResult {
        guard isSafeUsername(username) else { return .untrusted }
        let dirs = ["Library", "Application Support", "WiredDisplay", "pam_keys"]
        var cur = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard cur >= 0 else { return .untrusted }
        guard checkSecureFD(cur, isDir: true, rejectACL: false) != nil else {
            close(cur)
            return .untrusted
        }

        for (idx, dir) in dirs.enumerated() {
            errno = 0
            let next = openat(cur, dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(cur)
            if next < 0 {
                return errno == ENOENT ? .absent : .untrusted
            }
            guard checkSecureFD(next, isDir: true, rejectACL: idx >= 2) != nil else {
                close(next)
                return .untrusted
            }
            cur = next
        }

        errno = 0
        let fd = openat(cur, "\(username).pub", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        close(cur)
        if fd < 0 {
            return errno == ENOENT ? .absent : .untrusted
        }
        defer { close(fd) }

        guard let before = checkSecureFD(fd, isDir: false, rejectACL: true),
              before.st_size > 0, before.st_size <= 512 else { return .untrusted }

        let expected = Int(before.st_size)
        var buf = [UInt8](repeating: 0, count: expected)
        var got = 0
        while got < expected {
            let r = buf.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress! + got, expected - got)
            }
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { return .untrusted }
            got += r
        }
        var extra: UInt8 = 0
        var after = stat()
        guard Darwin.read(fd, &extra, 1) == 0,
              fstat(fd, &after) == 0,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { return .untrusted }

        guard let text = String(bytes: buf, encoding: .utf8) else { return .untrusted }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: cleaned),
              data.count == BiometricAuthMessage.p256PublicKeyLength,
              data.first == 0x04 else { return .untrusted }
        return .loaded(Array(data))
    }

    static func verifyP256Signature(publicKey: [UInt8], message: [UInt8], signature: [UInt8]) -> Bool {
        guard publicKey.count == BiometricAuthMessage.p256PublicKeyLength, publicKey.first == 0x04 else { return false }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 256,
        ]
        guard let secKey = SecKeyCreateWithData(Data(publicKey) as CFData, attrs as CFDictionary, nil) else {
            return false
        }
        return SecKeyVerifySignature(
            secKey,
            .ecdsaSignatureMessageX962SHA256,
            Data(message) as CFData,
            Data(signature) as CFData,
            nil
        )
    }

    // MARK: - Apple Platform Code Signing Verification

    private enum AppleAuthTarget {
        case standalone(String)
        case systemSettingsSheet(String)
        /// Apple Passwords app (`com.apple.Passwords`): single secure field in its unlock window/sheet.
        case passwordsApp(String)
        /// Safari native Passwords unlock sheet: strictly AXSheet that NEVER crosses AXWebArea.
        case safariSheet(String)
    }

    /// Verifies that `pid` is one of Apple's built-in authentication UI processes
    /// (`coreautha`, `LocalAuthenticationRemoteService`, `SecurityAgent`, `System Settings`,
    /// Apple-signed System Settings ExtensionKit panes, Apple Passwords, or Safari native Passwords sheet).
    /// All targets must pass `SecCodeCheckValidity` against `anchor apple` (SIP/Apple Platform signed).
    private static func matchingAppleAuthTarget(pid: pid_t) -> AppleAuthTarget? {
        var codeRef: SecCode?
        let attrs = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &codeRef) == errSecSuccess,
              let code = codeRef else { return nil }

        let standaloneIDs = [
            "com.apple.LocalAuthentication.UIAgent",
            "com.apple.LocalAuthenticationRemoteService",
            "com.apple.SecurityAgent",
        ]
        for bundleID in standaloneIDs {
            let reqString = "anchor apple and identifier \"\(bundleID)\""
            var reqRef: SecRequirement?
            if SecRequirementCreateWithString(reqString as CFString, [], &reqRef) == errSecSuccess,
               let req = reqRef,
               SecCodeCheckValidity(code, [], req) == errSecSuccess {
                return .standalone(bundleID)
            }
        }

        // System Settings (`com.apple.systempreferences`), Apple Passwords (`com.apple.Passwords`),
        // Safari (`com.apple.Safari*`), or any Apple-signed ExtensionKit pane under SIP-protected
        // `/System/Library/ExtensionKit/Extensions/`.
        var appleReqRef: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, [], &appleReqRef) == errSecSuccess,
              let appleReq = appleReqRef,
              SecCodeCheckValidity(code, [], appleReq) == errSecSuccess else { return nil }

        var staticRef: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticRef) == errSecSuccess,
              let staticCode = staticRef else { return nil }
        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any],
              let ident = info[kSecCodeInfoIdentifier as String] as? String else { return nil }

        if ident == systemSettingsBundleID {
            return .systemSettingsSheet(ident)
        }
        if ident == "com.apple.Passwords" {
            return .passwordsApp(ident)
        }
        if ident == "com.apple.Safari" || ident == "com.apple.SafariTechnologyPreview" {
            return .safariSheet(ident)
        }
        var pathBuf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        if pathLen > 0 {
            let procPath = pathBuf.withUnsafeBufferPointer { buf -> String in
                let bytes = buf.prefix(Int(pathLen)).map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self)
            }
            if procPath.hasPrefix("/System/Library/ExtensionKit/Extensions/") {
                return .systemSettingsSheet(ident)
            }
        }
        return nil
    }

    private static func isApplePlatformCoreAuthA(pid: pid_t) -> Bool {
        if case .standalone(coreAuthABundleID) = matchingAppleAuthTarget(pid: pid) {
            return true
        }
        return false
    }

    private static func signingIdentifier(pid: pid_t) -> String? {
        var codeRef: SecCode?
        let attrs = [kSecGuestAttributePid: pid] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &codeRef) == errSecSuccess,
              let code = codeRef else { return nil }
        var staticRef: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticRef) == errSecSuccess,
              let staticCode = staticRef else { return nil }
        var infoRef: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any] else { return nil }
        return info[kSecCodeInfoIdentifier as String] as? String
    }

    // MARK: - Accessibility Detection & Injection (locale-independent)

    private func detectDialog() -> DialogState {
        // Path 1: System-wide focused AXSecureTextField owned by an Apple-signed auth UI process.
        // Covers embedded XPC sheets (`LocalAuthenticationRemoteService.xpc`), `SecurityAgent`,
        // `coreautha`, and native System Settings (`com.apple.systempreferences`) auth sheets
        // (hardened: System Settings must be an AXSheet containing exactly one secure text field).
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.3)
        if let focused = axElement(systemWide, kAXFocusedUIElementAttribute as String),
           (subrole(of: focused) == (kAXSecureTextFieldSubrole as String) || role(of: focused) == "AXSecureTextField") {
            var pid: pid_t = 0
            if AXUIElementGetPid(focused, &pid) == .success {
                if let target = Self.matchingAppleAuthTarget(pid: pid) {
                    let hit = enclosingContainerInfo(of: focused)
                    let container = hit?.container ?? focused
                    let cRole = role(of: container) ?? ""
                    switch target {
                    case .standalone:
                        let promptText = extractPromptText(under: container, maxDepth: 4)
                        return .ready(pid: pid, window: container, ui: container, field: focused, promptText: promptText)
                    case .systemSettingsSheet:
                        // Hardened: System Settings panes must be an AXSheet with exactly one secure text field
                        // (excludes multi-field forms such as Change Password).
                        if cRole == "AXSheet" && countSecureFields(under: container, maxDepth: 6) == 1 {
                            let promptText = extractPromptText(under: container, maxDepth: 4)
                            return .ready(pid: pid, window: container, ui: container, field: focused, promptText: promptText)
                        }
                    case .passwordsApp:
                        // Hardened: Apple Passwords unlock screen has exactly one secure field.
                        if (cRole == "AXSheet" || cRole == "AXWindow") && countSecureFields(under: container, maxDepth: 6) == 1 {
                            let promptText = extractPromptText(under: container, maxDepth: 4) ?? "Unlock Apple Passwords"
                            return .ready(pid: pid, window: container, ui: container, field: focused, promptText: promptText)
                        }
                    case .safariSheet:
                        // Hardened: Safari native Passwords sheet MUST be an AXSheet that NEVER crosses AXWebArea
                        // (guarantees web page login forms can never trigger autofill).
                        if cRole == "AXSheet", hit?.crossedWebArea == false, countSecureFields(under: container, maxDepth: 6) == 1 {
                            let promptText = extractPromptText(under: container, maxDepth: 4) ?? "Unlock Safari Passwords"
                            return .ready(pid: pid, window: container, ui: container, field: focused, promptText: promptText)
                        }
                    }
                } else {
                    let ownerPID = pid
                    let shouldLog = stateLock.withLock { st -> Bool in
                        guard st.lastSkippedPID != ownerPID else { return false }
                        st.lastSkippedPID = ownerPID
                        return true
                    }
                    if shouldLog {
                        let ident = Self.signingIdentifier(pid: ownerPID) ?? "unknown"
                        let cRole = enclosingContainer(of: focused).flatMap { role(of: $0) } ?? "none"
                        Log.info("localauth: skipped focused secure field (pid \(ownerPID), id '\(ident)', container \(cRole))")
                    }
                }
            }
        }

        // Path 2: Direct window scan of `coreautha` (`com.apple.LocalAuthentication.UIAgent`).
        // Needed when `coreautha` is still on its Touch ID page (no focused password field yet).
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.coreAuthABundleID)
        for app in apps {
            let pid = app.processIdentifier
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appEl, 0.3)
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let windows = windowsRef as? [AXUIElement], !windows.isEmpty else { continue }
            for window in windows {
                guard let ui = children(of: window).first(where: { identifier(of: $0) == "authentication_ui" }) else {
                    continue
                }
                guard Self.isApplePlatformCoreAuthA(pid: pid) else { return .untrusted }
                let kids = children(of: ui)
                let promptText = extractPromptText(from: kids)
                if let field = kids.first(where: { subrole(of: $0) == (kAXSecureTextFieldSubrole as String) }) {
                    return .ready(pid: pid, window: window, ui: ui, field: field, promptText: promptText)
                }
                let buttons = kids.filter { role(of: $0) == "AXButton" }
                if buttons.count == 2,
                   kids.contains(where: { role(of: $0) == "AXImage" && identifier(of: $0) == "touchid" }) {
                    return .touchID(pid: pid, window: window, ui: ui, usePasswordButton: buttons[0], promptText: promptText)
                }
            }
        }
        return .notPresent
    }

    private func enclosingContainerInfo(of el: AXUIElement) -> (container: AXUIElement, crossedWebArea: Bool)? {
        var current: AXUIElement? = el
        var crossedWebArea = false
        for _ in 0..<12 {
            guard let node = current else { break }
            let r = role(of: node)
            if r == "AXWebArea" { crossedWebArea = true }
            if r == "AXSheet" || r == "AXWindow" { return (node, crossedWebArea) }
            current = axElement(node, kAXParentAttribute as String)
        }
        return nil
    }

    private func enclosingContainer(of el: AXUIElement) -> AXUIElement? {
        enclosingContainerInfo(of: el)?.container
    }

    private func extractPromptText(from kids: [AXUIElement]) -> String? {
        let texts = kids
            .filter { role(of: $0) == "AXStaticText" }
            .compactMap { stringValue(of: $0) }
            .filter { !$0.isEmpty }
        guard !texts.isEmpty else { return nil }
        return texts.joined(separator: " ")
    }

    private func extractPromptText(under root: AXUIElement, maxDepth: Int) -> String? {
        var texts: [String] = []
        func walk(_ el: AXUIElement, depth: Int) {
            guard depth >= 0, texts.count < 6 else { return }
            if role(of: el) == "AXStaticText", let s = stringValue(of: el), !s.isEmpty {
                texts.append(s)
                return
            }
            for kid in children(of: el) {
                walk(kid, depth: depth - 1)
            }
        }
        walk(root, depth: maxDepth)
        guard !texts.isEmpty else { return nil }
        return texts.joined(separator: " ")
    }

    private func countSecureFields(under root: AXUIElement, maxDepth: Int) -> Int {
        var count = 0
        func walk(_ el: AXUIElement, depth: Int) {
            guard depth >= 0, count < 2 else { return }
            if subrole(of: el) == (kAXSecureTextFieldSubrole as String) || role(of: el) == "AXSecureTextField" {
                count += 1
                return
            }
            for kid in children(of: el) {
                walk(kid, depth: depth - 1)
                if count >= 2 { return }
            }
        }
        walk(root, depth: maxDepth)
        return count
    }

    private func collectButtons(under root: AXUIElement, maxDepth: Int) -> [AXUIElement] {
        var out: [AXUIElement] = []
        func walk(_ el: AXUIElement, depth: Int) {
            guard depth >= 0, out.count < 16 else { return }
            if role(of: el) == "AXButton" {
                out.append(el)
                return
            }
            for kid in children(of: el) {
                walk(kid, depth: depth - 1)
            }
        }
        walk(root, depth: maxDepth)
        return out
    }

    @discardableResult
    private func injectAndSubmit(password: String, field: AXUIElement, window: AXUIElement, ui: AXUIElement) -> Bool {
        _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        let setErr = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, password as CFString)
        guard setErr == .success else {
            Log.warn("localauth: kAXValueAttribute write failed (AXError \(setErr.rawValue))")
            return false
        }
        Thread.sleep(forTimeInterval: 0.15)
        if let defBtn = axElement(window, "AXDefaultButton") {
            let pressErr = AXUIElementPerformAction(defBtn, kAXPressAction as CFString)
            if pressErr == .success {
                Log.info("localauth: submitted coreautha sheet via AXDefaultButton")
                return true
            }
        }
        // Fallback: press the non-Cancel action button inside `ui` (never press window traffic-light controls).
        let excludedSubroles: Set<String> = [
            "AXCloseButton", "AXMinimizeButton", "AXFullScreenButton", "AXZoomButton", "AXCancelButton",
        ]
        let cancelBtn = axElement(window, "AXCancelButton")
        let actionButtons = collectButtons(under: ui, maxDepth: 4).filter { el in
            if let cancelBtn, CFEqual(el, cancelBtn) { return false }
            if let sr = subrole(of: el), excludedSubroles.contains(sr) { return false }
            if title(of: el)?.caseInsensitiveCompare("Cancel") == .orderedSame { return false }
            return true
        }
        if let primary = actionButtons.last,
           AXUIElementPerformAction(primary, kAXPressAction as CFString) == .success {
            Log.info("localauth: submitted sheet via non-Cancel button fallback")
            return true
        }
        if AXUIElementPerformAction(field, kAXConfirmAction as CFString) == .success {
            Log.info("localauth: submitted sheet via kAXConfirmAction")
            return true
        }
        Log.warn("localauth: could not press submit button on coreautha sheet")
        return false
    }

    private func children(of el: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &ref) == .success,
              let kids = ref as? [AXUIElement] else { return [] }
        return kids
    }

    private func identifier(of el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXIdentifierAttribute as CFString, &ref)
        return ref as? String
    }

    private func role(of el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &ref)
        return ref as? String
    }

    private func subrole(of el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &ref)
        return ref as? String
    }

    private func title(of el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &ref)
        if let s = ref as? String, !s.isEmpty { return s }
        AXUIElementCopyAttributeValue(el, kAXDescriptionAttribute as CFString, &ref)
        return ref as? String
    }

    private func stringValue(of el: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &ref)
        return ref as? String
    }

    private func axElement(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }
}
