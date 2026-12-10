import XCTest
@testable import WDSession

final class DecodeBacklogTests: XCTestCase {
    func testDecoderKeepingUpDecodesEverything() {
        var backlog = DecodeBacklog(limit: 3)
        XCTAssertEqual(backlog.admit(isKeyframe: true), .decode)
        backlog.finished()
        for _ in 0..<600 {
            XCTAssertEqual(backlog.admit(isKeyframe: false), .decode)
            backlog.finished()
        }
        XCTAssertEqual(backlog.queued, 0)
    }

    /// Issue #1: a decoder slower than the stream must not build a queue of
    /// seconds; frames beyond the limit are dropped until a keyframe.
    func testSlowDecoderIsBoundedAndWaitsForAKeyframe() {
        var backlog = DecodeBacklog(limit: 3)
        XCTAssertEqual(backlog.admit(isKeyframe: true), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false), .drop(overflow: true))
        XCTAssertEqual(backlog.admit(isKeyframe: false), .drop(overflow: false))
        XCTAssertEqual(backlog.queued, 3, "never more than the limit waiting")
        // The decoder catches up, but P-frames still wait for a keyframe:
        // their references were dropped.
        backlog.finished(); backlog.finished(); backlog.finished()
        XCTAssertEqual(backlog.admit(isKeyframe: false), .drop(overflow: false))
        XCTAssertEqual(backlog.admit(isKeyframe: true), .decodeSkippingQueued)
        XCTAssertEqual(backlog.admit(isKeyframe: false), .decode)
    }

    func testKeyframeIntoAFullQueueSkipsTheOlderFrames() {
        var backlog = DecodeBacklog(limit: 2)
        _ = backlog.admit(isKeyframe: true)
        _ = backlog.admit(isKeyframe: false)
        XCTAssertEqual(backlog.admit(isKeyframe: true), .decodeSkippingQueued)
        XCTAssertEqual(backlog.queued, 3, "skipped frames still finish and are counted until then")
        backlog.finished(); backlog.finished(); backlog.finished()
        XCTAssertEqual(backlog.queued, 0)
    }

    func testOneOverflowEventPerStall() {
        var backlog = DecodeBacklog(limit: 1)
        _ = backlog.admit(isKeyframe: true)
        var overflows = 0
        for _ in 0..<10 { if case .drop(true) = backlog.admit(isKeyframe: false) { overflows += 1 } }
        XCTAssertEqual(overflows, 1)
    }

    func testFinishedNeverGoesNegative() {
        var backlog = DecodeBacklog()
        backlog.finished()
        XCTAssertEqual(backlog.queued, 0)
    }

    func testResetEndsTheWaitForAKeyframe() {
        var backlog = DecodeBacklog(limit: 1)
        _ = backlog.admit(isKeyframe: true)
        _ = backlog.admit(isKeyframe: false) // overflow, now waiting
        backlog.finished()
        backlog.reset()
        XCTAssertEqual(backlog.admit(isKeyframe: false), .decode)
    }

    /// P1-170: ten frames arriving together after a Wi-Fi gap are all decoded;
    /// the old 6-frame bound dropped them and asked for a keyframe.
    func testWiFiBurstIsDecodedNotDropped() {
        var backlog = DecodeBacklog(limit: 30, skipAfter: 6, maxAge: 0.15)
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0), .decode)
        backlog.finished()
        for i in 0..<10 {
            XCTAssertEqual(backlog.admit(isKeyframe: false, now: 1.0 + Double(i) * 0.0005), .decode)
        }
        XCTAssertEqual(backlog.queued, 10)
        // The decoder clears the burst at ~5 ms a frame while the stream goes on.
        for i in 0..<10 {
            backlog.finished()
            XCTAssertEqual(backlog.admit(isKeyframe: false, now: 1.005 + Double(i) * 0.005), .decode)
        }
    }

    /// Issue #1 still holds: a decoder that keeps falling behind is cut off
    /// once its oldest frame has waited longer than `maxAge`.
    func testOldestFrameTooOldDropsUntilAKeyframe() {
        var backlog = DecodeBacklog(limit: 30, skipAfter: 6, maxAge: 0.15)
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.10), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.16), .drop(overflow: true))
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.17), .drop(overflow: false))
        backlog.finished(); backlog.finished()
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.18), .drop(overflow: false),
                       "P-frames after a drop lack their references")
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0.20), .decodeSkippingQueued)
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.21), .decode)
    }

    func testFrameCountLimitStillApplies() {
        var backlog = DecodeBacklog(limit: 4, skipAfter: 2, maxAge: 10)
        for _ in 0..<4 { XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0), .decode) }
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0), .drop(overflow: true))
    }

    func testKeyframeSkipsQueuedFramesAfterSkipAfter() {
        var backlog = DecodeBacklog(limit: 30, skipAfter: 2, maxAge: 10)
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0), .decode, "one waiting frame: not behind")
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0), .decodeSkippingQueued)
    }

    /// P1-245: flush() advances generation so invalidated async decode frames never call
    /// finished(). reset() must clear `admitted`, otherwise a zombie timestamp trips
    /// `maxAge` permanently and locks rendering to keyframes (~1.5 fps).
    func testResetClearsStaleInFlightTimestamps() {
        var backlog = DecodeBacklog(limit: 30, skipAfter: 6, maxAge: 0.15)
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 0.0), .decode)
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 0.016), .decode)
        // Simulate flush() while those 2 async frames are still in flight (no finished() calls).
        backlog.reset()
        XCTAssertEqual(backlog.queued, 0)
        // 1 second later (> maxAge): new stream must decode smoothly, never stall.
        XCTAssertEqual(backlog.admit(isKeyframe: true, now: 1.0), .decode)
        backlog.finished()
        XCTAssertEqual(backlog.admit(isKeyframe: false, now: 1.016), .decode)
        backlog.finished()
        XCTAssertEqual(backlog.queued, 0)
    }
}
