import CryptoKit
import Foundation
import Security

/// Long-term identity and the list of trusted peers (D-023).
///
/// Production storage is the Keychain (generic password items, this device
/// only); tests use `MemoryStorage`. Peer public keys are not secret, but they
/// sit in the Keychain too so another app cannot quietly add a peer.
public final class TrustStore: @unchecked Sendable {
    public struct TrustedPeer: Codable, Sendable, Equatable {
        public var identityKey: [UInt8]
        public var name: String
        public var added: Date
        /// Model name ("iPad Air 13-inch (M2)"); nil for peers saved before it
        /// was recorded, or when the model could not be read.
        public var model: String? = nil
        public var fingerprint: String { SecureChannel.fingerprint(identityKey) }
    }

    public protocol Storage: Sendable {
        func read(_ account: String) -> Data?
        func readStrict(_ account: String) throws -> Data?
        func write(_ account: String, _ data: Data) throws
        func delete(_ account: String)
    }

    private let storage: Storage
    private let lock = NSLock()
    private static let identityAccount = "identity.ed25519"
    private static let peersAccount = "trusted-peers"

    public init(storage: Storage) { self.storage = storage }

    /// Keychain storage under `service` (e.g. "dev.wireddisplay.host").
    public convenience init(keychainService service: String) {
        self.init(storage: KeychainStorage(service: service))
    }

    /// Loads the identity, creating and saving one on first use (`errSecItemNotFound`).
    /// Never overwrites an existing identity if Keychain is locked or returns a read error.
    public func identity() throws -> Curve25519.Signing.PrivateKey {
        try lock.withLock {
            if let data = try storage.readStrict(Self.identityAccount) {
                return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
            }
            let key = Curve25519.Signing.PrivateKey()
            try storage.write(Self.identityAccount, key.rawRepresentation)
            return key
        }
    }

    public var peers: [TrustedPeer] {
        lock.withLock { (try? loadPeersStrict()) ?? [] }
    }

    public func isTrusted(_ identityKey: [UInt8]) -> Bool {
        lock.withLock { ((try? loadPeersStrict()) ?? []).contains { $0.identityKey == identityKey } }
    }

    public func trust(_ identityKey: [UInt8], name: String) throws {
        try lock.withLock {
            var peers = try loadPeersStrict().filter { $0.identityKey != identityKey }
            peers.append(TrustedPeer(identityKey: identityKey, name: name, added: Date()))
            try storage.write(Self.peersAccount, try JSONEncoder().encode(peers))
        }
    }

    /// Updates the display name of a trusted peer (names arrive after trust).
    public func rename(_ identityKey: [UInt8], to name: String) {
        lock.withLock {
            guard var peers = try? loadPeersStrict() else { return }
            guard let index = peers.firstIndex(where: { $0.identityKey == identityKey }), peers[index].name != name else { return }
            peers[index].name = name
            guard let encoded = try? JSONEncoder().encode(peers) else { return }
            try? storage.write(Self.peersAccount, encoded)
        }
    }

    /// Updates name and model together (the host reads both from the device).
    /// A nil `model` keeps the stored one.
    public func update(_ identityKey: [UInt8], name: String, model: String?) {
        lock.withLock {
            guard var peers = try? loadPeersStrict() else { return }
            guard let index = peers.firstIndex(where: { $0.identityKey == identityKey }) else { return }
            let newModel = model ?? peers[index].model
            guard peers[index].name != name || peers[index].model != newModel else { return }
            peers[index].name = name
            peers[index].model = newModel
            guard let encoded = try? JSONEncoder().encode(peers) else { return }
            try? storage.write(Self.peersAccount, encoded)
        }
    }

    public func forgetAllPeers() {
        lock.withLock { storage.delete(Self.peersAccount) }
    }

    private func loadPeersStrict() throws -> [TrustedPeer] {
        guard let data = try storage.readStrict(Self.peersAccount) else { return [] }
        return try JSONDecoder().decode([TrustedPeer].self, from: data)
    }
}

public extension TrustStore.Storage {
    func readStrict(_ account: String) throws -> Data? { read(account) }
}

public final class MemoryStorage: TrustStore.Storage, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    public init() {}
    public func read(_ account: String) -> Data? { lock.withLock { items[account] } }
    public func write(_ account: String, _ data: Data) throws { lock.withLock { items[account] = data } }
    public func delete(_ account: String) { _ = lock.withLock { items.removeValue(forKey: account) } }
}

public struct KeychainStorage: TrustStore.Storage {
    public struct Failure: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String { "Keychain error \(status)" }
    }

    public let service: String
    public init(service: String) { self.service = service }

    private func query(_ account: String, dataProtection: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
        if dataProtection {
            q[kSecUseDataProtectionKeychain as String] = true
        }
        #endif
        return q
    }

    public func read(_ account: String) -> Data? {
        try? readStrict(account)
    }

    /// Distinguishes `errSecItemNotFound` (returns `nil`) from genuine Keychain errors
    /// (throws `Failure`), preventing transient/locked Keychain errors from overwriting secrets.
    public func readStrict(_ account: String) throws -> Data? {
        #if os(macOS)
        var dpReq = query(account, dataProtection: true)
        dpReq[kSecReturnData as String] = true
        dpReq[kSecMatchLimit as String] = kSecMatchLimitOne
        var dpResult: CFTypeRef?
        let dpStatus = SecItemCopyMatching(dpReq as CFDictionary, &dpResult)
        if dpStatus == errSecSuccess {
            return dpResult as? Data
        }
        if dpStatus == errSecItemNotFound {
            return nil
        }
        // Only fall back to legacy login Keychain when Data Protection Keychain is unavailable
        // (unsigned/ad-hoc builds or unit tests without a provisioning profile). Never trigger
        // a blocking login Keychain ACL prompt on a Developer ID signed headless host.
        if dpStatus != errSecMissingEntitlement {
            throw Failure(status: dpStatus)
        }
        #endif
        var request = query(account, dataProtection: false)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess { return result as? Data }
        if status == errSecItemNotFound { return nil }
        throw Failure(status: status)
    }

    public func write(_ account: String, _ data: Data) throws {
        #if os(macOS)
        let dpStatus = SecItemUpdate(query(account, dataProtection: true) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if dpStatus == errSecSuccess { return }
        if dpStatus == errSecItemNotFound {
            var dpItem = query(account, dataProtection: true)
            dpItem[kSecValueData as String] = data
            dpItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(dpItem as CFDictionary, nil)
            if added == errSecSuccess { return }
            if added != errSecMissingEntitlement { throw Failure(status: added) }
        } else if dpStatus != errSecMissingEntitlement {
            throw Failure(status: dpStatus)
        }
        #endif
        let status = SecItemUpdate(query(account, dataProtection: false) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Failure(status: status) }
        var item = query(account, dataProtection: false)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }

    public func delete(_ account: String) {
        #if os(macOS)
        SecItemDelete(query(account, dataProtection: true) as CFDictionary)
        #endif
        SecItemDelete(query(account, dataProtection: false) as CFDictionary)
    }
}
