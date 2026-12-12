import CryptoKit
import Darwin
import Foundation
import os
import Security
import WDHostCore
import WDSession

/// Opt-in OpenSSH `ssh-agent` Unix socket server gated by live iPad Touch ID / Face ID.
///
/// Works with `ssh`, `git push`, and `git commit -S` (`gpg.format = ssh`):
/// 1. Listens at `~/Library/Caches/dev.wireddisplay.host/ssh-agent.sock` (mode 0600, same-UID peer only).
/// 2. Manages a dedicated Ed25519 key in this Mac's login Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
/// 3. Every `SSH_AGENTC_SIGN_REQUEST` sends a fresh 32-byte nonce to the connected iPad (`service = "ssh"`)
///    and verifies the returned Secure Enclave ECDSA P-256 signature (fail-closed against the enrolled key)
///    before signing with the Ed25519 key.
final class SSHAgentServer: @unchecked Sendable {
    static let enabledKey = "wd.sshAgentEnabled"
    private static let keychainService = "dev.wireddisplay.ssh.ed25519"
    private static let keyComment = "WiredDisplay Touch ID"

    static var socketPath: String {
        PamBridgeServer.cacheDirectory.appendingPathComponent("ssh-agent.sock").path
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: (
        enabled: UserDefaults.standard.bool(forKey: SSHAgentServer.enabledKey),
        started: false,
        listenFD: Int32(-1),
        boundDev: dev_t(0),
        boundIno: ino_t(0),
        hasBoundStat: false,
        publicKeyRaw: Data?.none
    ))
    private let socketLifecycleLock = NSLock()

    var onRequestBiometricAuth: (@Sendable (PamBridgeServer.Request) -> (PamBridgeServer.Response, [UInt8]?))?
    var onCanAnswerBiometric: (@Sendable () -> Bool)?
    var onChange: (@Sendable () -> Void)?

    var isEnabled: Bool {
        stateLock.withLock { $0.enabled }
    }

    var isListening: Bool {
        stateLock.withLock { $0.listenFD >= 0 }
    }

    var authorizedKeyLine: String? {
        guard let raw = stateLock.withLock({ $0.publicKeyRaw }) else { return nil }
        let host = Host.current().localizedName ?? "Mac"
        return SSHAgentProtocol.authorizedKeyLine(rawPublicKey: raw, comment: "wireddisplay@\(host)")
    }

    var shortFingerprint: String? {
        guard let raw = stateLock.withLock({ $0.publicKeyRaw }) else { return nil }
        let blob = SSHAgentProtocol.ed25519PublicKeyBlob(rawPublicKey: raw)
        let digest = SHA256.hash(data: blob)
        return "SHA256:" + Data(digest).base64EncodedString().trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }

    init() {
        if let raw = Self.loadPublicKeyRaw() {
            stateLock.withLock { $0.publicKeyRaw = raw }
        }
    }

    deinit { stop() }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        let shouldStart: Bool = stateLock.withLock { st in
            st.enabled = enabled
            return st.started && st.enabled
        }
        if enabled {
            ensureKeyExists()
        }
        if shouldStart {
            startSocketIfNeeded()
        } else {
            stopSocket()
        }
        Log.info("ssh-agent: \(enabled ? "enabled" : "disabled")")
        onChange?()
    }

    func start() {
        let shouldStart: Bool = stateLock.withLock { st in
            st.started = true
            return st.enabled
        }
        if shouldStart {
            ensureKeyExists()
            startSocketIfNeeded()
        }
    }

    func stop() {
        stateLock.withLock { $0.started = false }
        stopSocket()
    }

    // MARK: - Keychain Ed25519 Key

    private enum KeyLoadResult {
        case found(Curve25519.Signing.PrivateKey)
        case notFound
        case unavailable(OSStatus)
    }

    @discardableResult
    private func ensureKeyExists() -> Data? {
        if let existing = stateLock.withLock({ $0.publicKeyRaw }) {
            return existing
        }
        switch Self.loadPrivateKeyResult() {
        case .found(let key):
            let pub = key.publicKey.rawRepresentation
            stateLock.withLock { $0.publicKeyRaw = pub }
            return pub
        case .unavailable(let status):
            Log.warn("ssh-agent: Keychain read unavailable (OSStatus \(status)); refusing to overwrite existing SSH key")
            return nil
        case .notFound:
            let key = Curve25519.Signing.PrivateKey()
            var rawPriv = key.rawRepresentation
            defer { rawPriv.resetBytes(in: 0..<rawPriv.count) }
            guard Self.saveNewPrivateKeyRaw(rawPriv) else { return nil }
            let pub = key.publicKey.rawRepresentation
            stateLock.withLock { $0.publicKeyRaw = pub }
            Log.info("ssh-agent: generated new Ed25519 key in Keychain")
            return pub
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

    /// Saves a brand-new SSH private key without ever calling `SecItemDelete` first,
    /// so a transient Keychain error or locked Keychain can never destroy an existing key.
    private static func saveNewPrivateKeyRaw(_ raw: Data) -> Bool {
        var dpAdd = baseKeychainQuery(dataProtection: true)
        dpAdd[kSecValueData as String] = raw
        dpAdd[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var st = SecItemAdd(dpAdd as CFDictionary, nil)
        if st == errSecMissingEntitlement {
            var legacyAdd = baseKeychainQuery(dataProtection: false)
            legacyAdd[kSecValueData as String] = raw
            legacyAdd[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            st = SecItemAdd(legacyAdd as CFDictionary, nil)
        }
        if st != errSecSuccess {
            Log.warn("ssh-agent: Keychain save failed (OSStatus \(st))")
            return false
        }
        return true
    }

    private static func loadPrivateKeyResult() -> KeyLoadResult {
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
        if st == errSecItemNotFound {
            return .notFound
        }
        guard st == errSecSuccess, var data = ref as? Data else {
            return .unavailable(st)
        }
        defer { data.resetBytes(in: 0..<data.count) }
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else {
            return .unavailable(errSecDecode)
        }
        return .found(key)
    }

    private static func loadPrivateKey() -> Curve25519.Signing.PrivateKey? {
        if case .found(let key) = loadPrivateKeyResult() { return key }
        return nil
    }

    private static func loadPublicKeyRaw() -> Data? {
        loadPrivateKey()?.publicKey.rawRepresentation
    }

    // MARK: - Unix Domain Socket Server

    private static func matchesBoundSocket(path: String, dev: dev_t, ino: ino_t) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFSOCK && st.st_dev == dev && st.st_ino == ino
    }

    func ensureSocketAlive() {
        let snapshot = stateLock.withLock {
            ($0.started, $0.enabled, $0.listenFD, $0.boundDev, $0.boundIno, $0.hasBoundStat)
        }
        guard snapshot.0, snapshot.1 else { return }
        if snapshot.2 >= 0, snapshot.5,
           Self.matchesBoundSocket(path: Self.socketPath, dev: snapshot.3, ino: snapshot.4) {
            return
        }

        socketLifecycleLock.lock()
        defer { socketLifecycleLock.unlock() }
        let current = stateLock.withLock {
            ($0.started, $0.enabled, $0.listenFD, $0.boundDev, $0.boundIno, $0.hasBoundStat)
        }
        guard current.0, current.1 else { return }
        if current.2 >= 0, current.5,
           Self.matchesBoundSocket(path: Self.socketPath, dev: current.3, ino: current.4) {
            return
        }
        startSocketLocked(rebindReason: "socket missing or replaced at \(Self.socketPath); re-binding")
    }

    private func startSocketIfNeeded() {
        socketLifecycleLock.lock()
        defer { socketLifecycleLock.unlock() }
        let alreadyRunning = stateLock.withLock { st in
            st.listenFD >= 0 && st.hasBoundStat &&
                Self.matchesBoundSocket(path: Self.socketPath, dev: st.boundDev, ino: st.boundIno)
        }
        guard !alreadyRunning else { return }
        startSocketLocked(rebindReason: nil)
    }

    private func startSocketLocked(rebindReason: String?) {
        let oldFD = stateLock.withLock { st -> Int32 in
            let prev = st.listenFD
            st.listenFD = -1
            st.hasBoundStat = false
            return prev
        }
        if oldFD >= 0 {
            shutdown(oldFD, SHUT_RDWR)
            Darwin.close(oldFD)
        }

        if let rebindReason {
            Log.warn("ssh-agent: \(rebindReason)")
        }

        do {
            try FileManager.default.createDirectory(at: PamBridgeServer.cacheDirectory, withIntermediateDirectories: true)
            chmod(PamBridgeServer.cacheDirectory.path, 0o700)
        } catch {
            Log.warn("ssh-agent: could not create cache dir: \(error)")
            return
        }

        let path = Self.socketPath
        unlink(path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            Log.warn("ssh-agent: socket() failed: errno \(errno)")
            return
        }
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            Darwin.close(fd)
            Log.warn("ssh-agent: socket path too long")
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            Darwin.close(fd)
            Log.warn("ssh-agent: bind(\(path)) failed: errno \(errno)")
            return
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            unlink(path)
            Log.warn("ssh-agent: listen() failed: errno \(errno)")
            return
        }

        var st = stat()
        let hasStat = (lstat(path, &st) == 0)
        let boundDev: dev_t = hasStat ? st.st_dev : 0
        let boundIno: ino_t = hasStat ? st.st_ino : 0
        stateLock.withLock { state in
            state.listenFD = fd
            state.boundDev = boundDev
            state.boundIno = boundIno
            state.hasBoundStat = hasStat
        }
        Log.info("ssh-agent: listening at \(path)")
        Thread.detachNewThread { [weak self] in self?.acceptLoop(fd: fd) }
    }

    private func stopSocket() {
        socketLifecycleLock.lock()
        defer { socketLifecycleLock.unlock() }
        let prev = stateLock.withLock { st -> (fd: Int32, dev: dev_t, ino: ino_t, hasStat: Bool) in
            let out = (st.listenFD, st.boundDev, st.boundIno, st.hasBoundStat)
            st.listenFD = -1
            st.hasBoundStat = false
            return out
        }
        if prev.fd >= 0 {
            shutdown(prev.fd, SHUT_RDWR)
            Darwin.close(prev.fd)
            if prev.hasStat && Self.matchesBoundSocket(path: Self.socketPath, dev: prev.dev, ino: prev.ino) {
                unlink(Self.socketPath)
            }
        }
    }

    private func acceptLoop(fd: Int32) {
        while stateLock.withLock({ $0.listenFD == fd }) {
            var clientAddr = sockaddr_un()
            var addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(fd, $0, &addrLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR { continue }
                if stateLock.withLock({ $0.listenFD != fd }) { break }
                if errno == EBADF || errno == EINVAL { break }
                Thread.sleep(forTimeInterval: 0.1)
                continue
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFD)
            }
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { Darwin.close(fd) }
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 30, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        // Only accept connections from the same user (prevent other local accounts from using the agent).
        var euid: uid_t = 0
        var egid: gid_t = 0
        guard getpeereid(fd, &euid, &egid) == 0, euid == getuid() else {
            Log.warn("ssh-agent: refused peer uid \(euid)")
            return
        }

        let caller = AuthCallerClassifier.classify(socketFD: fd)
        while let payload = readFrame(fd) {
            guard let opcode = payload.first else {
                writeAll(fd, SSHAgentProtocol.failureFrame())
                return
            }
            let reply: Data
            switch opcode {
            case SSHAgentProtocol.requestIdentities:
                if let rawPub = ensureKeyExists() {
                    let blob = SSHAgentProtocol.ed25519PublicKeyBlob(rawPublicKey: rawPub)
                    reply = SSHAgentProtocol.identitiesAnswerFrame(identities: [(blob, Self.keyComment)])
                } else {
                    reply = SSHAgentProtocol.identitiesAnswerFrame(identities: [])
                }
            case SSHAgentProtocol.signRequest:
                reply = handleSignRequest(body: Data(payload.dropFirst()), caller: caller)
            default:
                reply = SSHAgentProtocol.failureFrame()
            }
            guard writeAll(fd, reply) else { return }
        }
    }

    private func handleSignRequest(body: Data, caller: AuthCaller) -> Data {
        guard let req = SSHAgentProtocol.parseSignRequest(body: body),
              let rawPub = stateLock.withLock({ $0.publicKeyRaw }) else {
            return SSHAgentProtocol.failureFrame()
        }
        let expectedBlob = SSHAgentProtocol.ed25519PublicKeyBlob(rawPublicKey: rawPub)
        guard req.keyBlob == expectedBlob else {
            Log.warn("ssh-agent: sign request for unknown key")
            return SSHAgentProtocol.failureFrame()
        }
        guard onCanAnswerBiometric?() == true else {
            Log.info("AUDIT auth: service=ssh user=\(NSUserName()) caller=\(caller.auditLabel) result=unavailable")
            return SSHAgentProtocol.failureFrame()
        }

        let username = NSUserName()
        var nonce = [UInt8](repeating: 0, count: BiometricAuthMessage.nonceLength)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess else {
            return SSHAgentProtocol.failureFrame()
        }

        let reason = AuthCallerClassifier.formatReason(service: "SSH", username: username, caller: caller)
        let authReq = PamBridgeServer.Request(
            service: "ssh",
            username: username,
            reason: reason,
            nonce: nonce,
            timeoutSeconds: 20
        )
        Log.info("ssh-agent: requesting iPad Touch ID / Face ID for SSH signature (caller=\(caller.auditLabel))")
        guard let (response, liveKey) = onRequestBiometricAuth?(authReq),
              response.status == 0,
              !response.signature.isEmpty else {
            Log.info("AUDIT auth: service=ssh user=\(username) caller=\(caller.auditLabel) result=cancelled")
            return SSHAgentProtocol.failureFrame()
        }

        let rootResult = LocalAuthAutofill.loadRootEnrolledPublicKey(username: username)
        if case .untrusted = rootResult {
            Log.warn("AUDIT auth: service=ssh user=\(username) caller=\(caller.auditLabel) result=denied(untrusted_root_key)")
            return SSHAgentProtocol.failureFrame()
        }
        guard let verifyKey = LocalAuthPolicy.selectVerificationKey(rootKey: rootResult, liveKey: liveKey) else {
            Log.warn("AUDIT auth: service=ssh user=\(username) caller=\(caller.auditLabel) result=denied(no_key)")
            return SSHAgentProtocol.failureFrame()
        }
        let canonical = BiometricAuthMessage.canonical(service: "ssh", username: username, nonce: nonce)
        guard LocalAuthAutofill.verifyP256Signature(publicKey: verifyKey, message: canonical, signature: response.signature) else {
            Log.warn("AUDIT auth: service=ssh user=\(username) caller=\(caller.auditLabel) result=denied(bad_signature)")
            return SSHAgentProtocol.failureFrame()
        }

        guard let privKey = Self.loadPrivateKey(),
              let rawSig = try? privKey.signature(for: req.dataToSign) else {
            Log.warn("ssh-agent: failed to sign with Keychain Ed25519 key")
            return SSHAgentProtocol.failureFrame()
        }
        Log.info("AUDIT auth: service=ssh user=\(username) caller=\(caller.auditLabel) result=approved")
        let sigBlob = SSHAgentProtocol.ed25519SignatureBlob(rawSignature: rawSig)
        return SSHAgentProtocol.signResponseFrame(signatureBlob: sigBlob)
    }

    // MARK: - Socket Framing Helpers

    private func readFrame(_ fd: Int32) -> Data? {
        guard let lenBytes = readExact(fd, count: 4) else { return nil }
        let len = (Int(lenBytes[0]) << 24) | (Int(lenBytes[1]) << 16) | (Int(lenBytes[2]) << 8) | Int(lenBytes[3])
        guard len > 0, len <= SSHAgentProtocol.maxMessageLength else { return nil }
        return readExact(fd, count: len)
    }

    private func readExact(_ fd: Int32, count: Int) -> Data? {
        var buf = Data(count: count)
        var offset = 0
        while offset < count {
            let n = buf.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress! + offset, count - offset)
            }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            offset += n
        }
        return buf
    }

    @discardableResult
    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var sent = 0
        while sent < data.count {
            let n = data.withUnsafeBytes { raw in
                Darwin.write(fd, raw.baseAddress! + sent, data.count - sent)
            }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return false }
            sent += n
        }
        return true
    }
}
