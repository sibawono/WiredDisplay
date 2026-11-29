import Foundation

/// Decides when admin-dialog Touch ID requests are a loop to pause (audit 2026-11-29 #9).
/// The third request within `window` seconds pauses Touch ID for `pause` seconds; one quick
/// retry by a person still gets Touch ID.
public struct AdminPromptGuard: Sendable, Equatable {
    public var window: TimeInterval = 10
    public var pause: TimeInterval = 30
    public var loopCount = 3
    public private(set) var recentStarts: [TimeInterval] = []
    public private(set) var pausedUntil: TimeInterval = 0

    public init() {}

    /// Records an admin request at `now` (seconds of uptime); true when it must be suppressed.
    public mutating func suppresses(at now: TimeInterval) -> Bool {
        if now < pausedUntil { return true }
        recentStarts = recentStarts.filter { now - $0 < window } + [now]
        guard recentStarts.count >= loopCount else { return false }
        pausedUntil = now + pause
        recentStarts = []
        return true
    }
}
