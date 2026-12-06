import Foundation

public enum WiFiConnectionPriority {
    public static let directDiscoveryGrace: TimeInterval = 3

    public struct Candidate: Sendable {
        public let id: String
        public let hasDirectLink: Bool

        public init(id: String, hasDirectLink: Bool) {
            self.id = id
            self.hasDirectLink = hasDirectLink
        }
    }

    public struct Attempt: Sendable, Equatable {
        public let peerID: String
        public let direct: Bool
    }

    /// The grace period starts when a peer appears on this connection attempt,
    /// including reconnects, rather than when the Bonjour browser was created.
    public static func shouldWaitForDirect(_ candidates: [Candidate], elapsed: TimeInterval) -> Bool {
        !candidates.isEmpty && !candidates.contains(where: \.hasDirectLink)
            && elapsed < directDiscoveryGrace
    }

    /// Try every direct link before allowing a system-selected path via a router.
    public static func attempts(for candidates: [Candidate]) -> [Attempt] {
        candidates.filter(\.hasDirectLink).map { Attempt(peerID: $0.id, direct: true) }
            + candidates.map { Attempt(peerID: $0.id, direct: false) }
    }
}
