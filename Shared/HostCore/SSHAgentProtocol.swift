import Foundation

/// Pure OpenSSH `PROTOCOL.agent` wire codec for WiredDisplay's Touch ID / Face ID `ssh-agent`.
/// Supports Ed25519 (`ssh-ed25519`) identities and signing (`ssh`, `git push`, `git commit -S`).
public enum SSHAgentProtocol {
    public static let failure: UInt8 = 5
    public static let requestIdentities: UInt8 = 11
    public static let identitiesAnswer: UInt8 = 12
    public static let signRequest: UInt8 = 13
    public static let signResponse: UInt8 = 14

    public static let maxMessageLength = 256 * 1024
    public static let ed25519KeyType = "ssh-ed25519"

    public struct SignRequest: Equatable, Sendable {
        public let keyBlob: Data
        public let dataToSign: Data
        public let flags: UInt32
    }

    /// Encodes a 32-byte raw Ed25519 public key into the SSH wire public key blob:
    /// `string("ssh-ed25519") || string(raw32)`.
    public static func ed25519PublicKeyBlob(rawPublicKey: Data) -> Data {
        var out = Data()
        appendSSHString(Data(ed25519KeyType.utf8), to: &out)
        appendSSHString(rawPublicKey, to: &out)
        return out
    }

    /// Formats a 32-byte raw Ed25519 public key as a standard OpenSSH `authorized_keys` line.
    public static func authorizedKeyLine(rawPublicKey: Data, comment: String) -> String {
        let blob = ed25519PublicKeyBlob(rawPublicKey: rawPublicKey)
        return "\(ed25519KeyType) \(blob.base64EncodedString()) \(comment)"
    }

    /// Encodes a 64-byte raw Ed25519 signature into the SSH wire signature blob:
    /// `string("ssh-ed25519") || string(sig64)`.
    public static func ed25519SignatureBlob(rawSignature: Data) -> Data {
        var out = Data()
        appendSSHString(Data(ed25519KeyType.utf8), to: &out)
        appendSSHString(rawSignature, to: &out)
        return out
    }

    /// Wraps a payload with its 4-byte big-endian length prefix (`uint32(len) || payload`).
    public static func frame(payload: Data) -> Data {
        var out = Data(capacity: 4 + payload.count)
        appendUInt32(UInt32(payload.count), to: &out)
        out.append(payload)
        return out
    }

    public static func failureFrame() -> Data {
        frame(payload: Data([failure]))
    }

    public static func identitiesAnswerFrame(identities: [(keyBlob: Data, comment: String)]) -> Data {
        var payload = Data([identitiesAnswer])
        appendUInt32(UInt32(identities.count), to: &payload)
        for item in identities {
            appendSSHString(item.keyBlob, to: &payload)
            appendSSHString(Data(item.comment.utf8), to: &payload)
        }
        return frame(payload: payload)
    }

    public static func signResponseFrame(signatureBlob: Data) -> Data {
        var payload = Data([signResponse])
        appendSSHString(signatureBlob, to: &payload)
        return frame(payload: payload)
    }

    /// Parses the body of an `SSH_AGENTC_SIGN_REQUEST` (excluding the leading opcode byte).
    public static func parseSignRequest(body: Data) -> SignRequest? {
        var offset = 0
        guard let keyBlob = readSSHString(from: body, offset: &offset),
              let dataToSign = readSSHString(from: body, offset: &offset),
              let flags = readUInt32(from: body, offset: &offset) else {
            return nil
        }
        return SignRequest(keyBlob: keyBlob, dataToSign: dataToSign, flags: flags)
    }

    // MARK: - Wire Primitives

    public static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    public static func appendSSHString(_ bytes: Data, to data: inout Data) {
        appendUInt32(UInt32(bytes.count), to: &data)
        data.append(bytes)
    }

    public static func readUInt32(from data: Data, offset: inout Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        let b0 = UInt32(data[data.startIndex + offset]) << 24
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 16
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 8
        let b3 = UInt32(data[data.startIndex + offset + 3])
        offset += 4
        return b0 | b1 | b2 | b3
    }

    public static func readSSHString(from data: Data, offset: inout Int) -> Data? {
        guard let len = readUInt32(from: data, offset: &offset) else { return nil }
        let count = Int(len)
        guard count >= 0, offset + count <= data.count else { return nil }
        let slice = data[(data.startIndex + offset)..<(data.startIndex + offset + count)]
        offset += count
        return Data(slice)
    }
}
