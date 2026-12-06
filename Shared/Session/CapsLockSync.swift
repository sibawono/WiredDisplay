/// Caps Lock from the iPad's hardware keyboard, for the Mac.
///
/// The host cannot toggle the Mac's real Caps Lock (a headless Mac has no
/// keyboard whose lock state could change), so the iPad sends the state
/// itself: `.key(usage: KeyMap.capsLockUsage, down: on)` means "Caps Lock is
/// now on/off", not a physical press.
///
/// Each press of the Caps Lock key toggles. `UIKey.modifierFlags.alphaShift`
/// is not read: on the device it lagged behind the light, on the Caps Lock
/// key's own events and on the letters after it, and re-reading it turned
/// Caps Lock straight back (P1-157, host log 2026-12-04 13:33 and 13:35).
public struct CapsLockSync: Sendable, Equatable {
    /// The state the host has; a new session on the host starts off.
    public private(set) var isOn = false

    public init() {}

    /// A hardware key went down or up.
    public mutating func key(usage: UInt16, down: Bool) -> [InputEvent] {
        guard usage == KeyMap.capsLockUsage, down else { return [] }
        isOn.toggle()
        return [.key(usage: KeyMap.capsLockUsage, down: isOn)]
    }

    /// Session end or a reset view: back to off on both sides, so the next
    /// session (whose host starts off) agrees.
    public mutating func reset() -> [InputEvent] {
        guard isOn else { return [] }
        isOn = false
        return [.key(usage: KeyMap.capsLockUsage, down: false)]
    }
}
