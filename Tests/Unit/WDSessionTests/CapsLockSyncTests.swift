import XCTest
@testable import WDSession

/// P1-157: each Caps Lock press on the iPad keyboard toggles the Mac's Caps Lock.
final class CapsLockSyncTests: XCTestCase {
    let caps = KeyMap.capsLockUsage
    let letterA: UInt16 = 0x04
    let shift: UInt16 = 0xE1

    func testEachPressToggles() {
        var sync = CapsLockSync()
        XCTAssertEqual(sync.key(usage: caps, down: true), [.key(usage: caps, down: true)])
        XCTAssertEqual(sync.key(usage: caps, down: false), [])
        XCTAssertEqual(sync.key(usage: caps, down: true), [.key(usage: caps, down: false)])
        XCTAssertEqual(sync.key(usage: caps, down: false), [])
        XCTAssertFalse(sync.isOn)
    }

    func testOtherKeysNeverChangeTheState() {
        // Device log 13:35:48–49: letters right after Caps Lock carried a
        // stale flag and turned it back; letters no longer touch it.
        var sync = CapsLockSync()
        _ = sync.key(usage: caps, down: true)
        for usage in [letterA, shift] {
            XCTAssertEqual(sync.key(usage: usage, down: true), [])
            XCTAssertEqual(sync.key(usage: usage, down: false), [])
        }
        XCTAssertTrue(sync.isOn)
    }

    func testResetTurnsOffOnce() {
        var sync = CapsLockSync()
        XCTAssertEqual(sync.reset(), [])
        _ = sync.key(usage: caps, down: true)
        XCTAssertEqual(sync.reset(), [.key(usage: caps, down: false)])
        XCTAssertEqual(sync.reset(), [])
        XCTAssertEqual(sync.key(usage: caps, down: true), [.key(usage: caps, down: true)])
    }
}

final class KeyMapDeviceMaskTests: XCTestCase {
    func testLeftAndRightModifiersHaveDistinctDeviceBits() {
        let modifiers: [UInt16] = [0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7]
        let masks = modifiers.map(KeyMap.deviceModifierMask(forUsage:))
        XCTAssertFalse(masks.contains(0))
        XCTAssertEqual(Set(masks).count, modifiers.count)
        XCTAssertEqual(KeyMap.deviceModifierMask(forUsage: 0x04), 0) // a letter
        XCTAssertEqual(KeyMap.deviceModifierMask(forUsage: KeyMap.capsLockUsage), 0)
    }
}
