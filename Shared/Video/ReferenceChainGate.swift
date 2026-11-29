/// Decides which encoded frames of an H.264/HEVC stream without B-frames may pass
/// once frames start being dropped. A dropped frame breaks the reference chain, so
/// after a drop only a keyframe may pass; everything else would decode into garbage
/// until the next periodic keyframe (CAM-AUDIT-004).
public struct ReferenceChainGate: Sendable {
    public enum Decision: Equatable, Sendable {
        /// Send or decode this frame.
        case pass
        /// Drop it; the chain is broken, so ask the encoder for a keyframe.
        case dropNeedKeyframe
    }

    public private(set) var awaitingKeyframe = false

    public init() {}

    /// `congested`: the caller cannot take this frame now (queue full, link behind).
    public mutating func admit(isKeyframe: Bool, congested: Bool) -> Decision {
        if isKeyframe {
            awaitingKeyframe = false
        } else if awaitingKeyframe {
            return .dropNeedKeyframe
        }
        if congested {
            awaitingKeyframe = true
            return .dropNeedKeyframe
        }
        return .pass
    }

    public mutating func reset() {
        awaitingKeyframe = false
    }
}
