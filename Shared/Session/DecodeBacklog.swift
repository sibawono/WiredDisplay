/// Bounds the frames waiting for the iPad's decoder, so a slow decoder skips
/// ahead instead of falling seconds behind (issue #1). Past the bound, frames
/// are dropped up to the next keyframe.
///
/// Over Wi-Fi, frames often arrive in bursts after a radio gap: 6 to 10 frames
/// at once, which the decoder clears in tens of milliseconds (4 to 8 ms each).
/// Those are decoded, not dropped: a drop costs a keyframe request, and the
/// large keyframe causes the next gap (P1-170). The bound is the age of the
/// oldest waiting frame (`maxAge`) plus a frame count (`limit`); a burst stays
/// under both, a decoder that keeps falling behind does not.
public struct DecodeBacklog: Sendable, Equatable {
    public enum Decision: Sendable, Equatable {
        case decode
        /// A keyframe that arrived while behind: older queued frames are skipped.
        case decodeSkippingQueued
        /// Drop it and ask for a keyframe; `overflow` marks the first drop of a stall.
        case drop(overflow: Bool)
    }

    /// Most frames that may wait for the decoder.
    public let limit: Int
    /// A keyframe arriving while this many frames wait skips them (it supersedes them).
    public let skipAfter: Int
    /// Longest wait, in seconds, of the oldest frame before new frames are dropped.
    public let maxAge: Double
    /// Admitted and not yet finished, skipped frames included.
    public var queued: Int { admitted.count }
    /// Arrival times of the waiting frames, oldest first. The decoder finishes
    /// frames in admission order (one serial queue).
    private var admitted: [Double] = []
    private var waitingForKeyframe = false

    public init(limit: Int = 3, skipAfter: Int? = nil, maxAge: Double = .infinity) {
        precondition(limit >= 1)
        self.limit = limit
        self.skipAfter = max(1, min(skipAfter ?? limit, limit))
        self.maxAge = maxAge
    }

    /// - Parameter now: the arrival time in seconds, on any monotonic clock.
    public mutating func admit(isKeyframe: Bool, now: Double = 0) -> Decision {
        if isKeyframe {
            let behind = queued >= skipAfter || waitingForKeyframe || isTooOld(now)
            waitingForKeyframe = false
            admitted.append(now)
            return behind ? .decodeSkippingQueued : .decode
        }
        if waitingForKeyframe { return .drop(overflow: false) }
        if queued >= limit || isTooOld(now) {
            waitingForKeyframe = true
            return .drop(overflow: true)
        }
        admitted.append(now)
        return .decode
    }

    /// One admitted frame left the queue (decoded, failed or skipped).
    public mutating func finished() {
        if !admitted.isEmpty { admitted.removeFirst() }
    }

    /// The renderer was flushed (and generation advanced): clear pending admission
    /// timestamps so invalidated in-flight async frames cannot leave zombie entries
    /// that permanently trip `maxAge` and lock the decoder to keyframe-only 1.5 fps.
    public mutating func reset() {
        admitted.removeAll(keepingCapacity: true)
        waitingForKeyframe = false
    }

    private func isTooOld(_ now: Double) -> Bool {
        guard let oldest = admitted.first else { return false }
        return now - oldest > maxAge
    }
}
