import CoreGraphics
import XCTest
import WDSession
@testable import WDHostCore

final class InputGateTests: XCTestCase {
    private let move = InputEvent.pointer(phase: .move, button: .none, x: 0.5, y: 0.5)
    private let click = InputEvent.pointer(phase: .down, button: .left, x: 0.5, y: 0.5)
    private let release = InputEvent.pointer(phase: .up, button: .left, x: 0.5, y: 0.5)

    func testEverythingPassesWhenAwakeAndUnlocked() {
        for event in [move, click, release, .key(usage: 4, down: true), .releaseAll] {
            XCTAssertEqual(InputGate.decision(for: event, state: PowerState()), .inject)
        }
    }

    func testLockedLetsMovesWakeAndNeverTypesOrClicks() {
        let locked = PowerState(locked: true)
        XCTAssertEqual(InputGate.decision(for: move, state: locked), .moveOnly)
        XCTAssertEqual(InputGate.decision(for: click, state: locked), .wakeAndDrop)
        XCTAssertEqual(InputGate.decision(for: .key(usage: 4, down: true), state: locked), .wakeAndDrop)
        XCTAssertEqual(InputGate.decision(for: .scroll(dx: 0, dy: 3), state: locked), .wakeAndDrop)
        XCTAssertEqual(InputGate.decision(for: .gestureScroll(dx: 0, dy: 1, phase: .began, momentum: .none), state: locked), .wakeAndDrop)
    }

    func testReleasesAndGestureStepsWhileLockedAreDropped() {
        let locked = PowerState(locked: true)
        XCTAssertEqual(InputGate.decision(for: release, state: locked), .drop)
        XCTAssertEqual(InputGate.decision(for: .key(usage: 4, down: false), state: locked), .drop)
        XCTAssertEqual(InputGate.decision(for: .gestureScroll(dx: 0, dy: 1, phase: .changed, momentum: .none), state: locked), .drop)
    }

    func testNothingPassesAsleepOrInAnotherSession() {
        for state in [PowerState(systemAsleep: true), PowerState(locked: true, sessionActive: false), PowerState(sessionActive: false)] {
            for event in [move, click, .key(usage: 4, down: true)] {
                XCTAssertEqual(InputGate.decision(for: event, state: state), .drop)
            }
        }
    }

    func testDisplaysAsleepAloneDoesNotBlock() {
        XCTAssertEqual(InputGate.decision(for: click, state: PowerState(displaysAsleep: true)), .inject)
    }
}

final class DisplaySpaceTests: XCTestCase {
    func testIPadAir13Sizes() {
        let sizes = DisplaySpace.modeSizes(panelWidth: 2732, panelHeight: 2048, hiDPI: true)
        XCTAssertEqual(sizes[.larger], CGSize(width: 1174, height: 880))
        XCTAssertEqual(sizes[.native], CGSize(width: 1366, height: 1024))
        XCTAssertEqual(sizes[.more], CGSize(width: 1536, height: 1152))
        XCTAssertEqual(sizes[.most], CGSize(width: 1708, height: 1280))
    }

    func testLargerMatchesNative2xUnderIPadOSMoreSpaceZoom() {
        let sizes = DisplaySpace.modeSizes(panelWidth: 3180, panelHeight: 2384, hiDPI: true)
        XCTAssertEqual(sizes[.larger], CGSize(width: 1366, height: 1024))
        XCTAssertEqual(DisplaySpace.native.wireID, 0)
        XCTAssertEqual(DisplaySpace.more.wireID, 1)
        XCTAssertEqual(DisplaySpace.most.wireID, 2)
        XCTAssertEqual(DisplaySpace.larger.wireID, 3)
        for space in DisplaySpace.allCases {
            XCTAssertEqual(DisplaySpace(wireID: space.wireID), space)
        }
        XCTAssertNil(DisplaySpace(wireID: 99))
    }

    func testSidesAreEvenInPortraitToo() {
        for (space, size) in DisplaySpace.modeSizes(panelWidth: 2048, panelHeight: 2732, hiDPI: true) {
            XCTAssertEqual(Int(size.width) % 2, 0, "\(space)")
            XCTAssertEqual(Int(size.height) % 2, 0, "\(space)")
        }
    }

    func testMatchingFindsOnlyExactSizes() {
        XCTAssertEqual(DisplaySpace.matching(points: CGSize(width: 1536, height: 1152), panelWidth: 2732, panelHeight: 2048, hiDPI: true), .more)
        XCTAssertNil(DisplaySpace.matching(points: CGSize(width: 1440, height: 1080), panelWidth: 2732, panelHeight: 2048, hiDPI: true))
    }

    func testSafePhysicalSizeMeetsMacOS26And27HiDPIFloors() {
        // Portrait iPad mini (1488x2266 @ 326 ppi) has nominal width ~116 mm (< 166 mm macOS 27 floor).
        let portrait = DisplaySpace.safePhysicalSizeMillimeters(pixelWidth: 1488, pixelHeight: 2266, pixelsPerInch: 326, hiDPI: true)
        XCTAssertGreaterThanOrEqual(portrait.width, 175.0)
        XCTAssertGreaterThanOrEqual(portrait.width * portrait.height, 16_500.0)
        XCTAssertEqual(portrait.width / portrait.height, 1488.0 / 2266.0, accuracy: 0.001)

        // Landscape iPad Air 13" (2732x2048 @ 264 ppi) already exceeds both floors.
        let landscape = DisplaySpace.safePhysicalSizeMillimeters(pixelWidth: 2732, pixelHeight: 2048, pixelsPerInch: 264, hiDPI: true)
        XCTAssertEqual(landscape.width, 2732.0 / 264.0 * 25.4, accuracy: 0.1)
        XCTAssertEqual(landscape.height, 2048.0 / 264.0 * 25.4, accuracy: 0.1)

        // Default PPI (0 -> 264) works without division by zero.
        let fallback = DisplaySpace.safePhysicalSizeMillimeters(pixelWidth: 2048, pixelHeight: 2732, pixelsPerInch: 0, hiDPI: true)
        XCTAssertGreaterThanOrEqual(fallback.width, 175.0)
    }
}

final class CaptureSizingTests: XCTestCase {
    private let panel = CGSize(width: 2732, height: 2048)

    func testLargerFramebufferIsCapturedWhole() {
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: CGSize(width: 3072, height: 2304), ownDownscale: true, wantsBGRA: true),
                       CGSize(width: 3072, height: 2304))
    }

    func testSmallerFramebufferIsCapturedAndEncodedNativeForLargerSpace() {
        // Larger display space (0.86x): capture & encode raw HiDPI framebuffer 1:1
        // without host upscaling (all lanes) so iPad Metal upscales crisp native pixels once.
        let largerSpace = CGSize(width: 2352, height: 1764)
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: largerSpace, ownDownscale: true, wantsBGRA: true),
                       largerSpace)
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: largerSpace, ownDownscale: true, wantsBGRA: false),
                       largerSpace, "4:2:0 SCK lane also captures Larger 1:1")
        XCTAssertEqual(CaptureSizing.encodeSize(panel: panel, framebuffer: largerSpace, ownDownscale: true),
                       largerSpace, "Larger encodes 1:1 native framebuffer")
        XCTAssertEqual(CaptureSizing.encodeSize(panel: panel, framebuffer: largerSpace, ownDownscale: false),
                       panel, "ownDownscale off falls back to panel")
        XCTAssertEqual(CaptureSizing.encodeSize(panel: panel, framebuffer: CGSize(width: 3072, height: 2304), ownDownscale: true),
                       panel, "More/Most still encode at panel size after GPU downscale")
        XCTAssertEqual(CaptureSizing.encodeSize(panel: panel, framebuffer: panel, ownDownscale: true),
                       panel, "Default encodes at panel size")
    }

    func testPanelSizeOtherwise() {
        let more = CGSize(width: 3072, height: 2304)
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: more, ownDownscale: false, wantsBGRA: true), panel, "flag off")
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: more, ownDownscale: true, wantsBGRA: false), panel, "8-bit 4:2:0 lane")
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: panel, ownDownscale: true, wantsBGRA: true), panel, "native")
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: CGSize(width: 5120, height: 2880), ownDownscale: true, wantsBGRA: true),
                       panel, "mirroring another aspect")
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: CGSize(width: 9000, height: 6750), ownDownscale: true, wantsBGRA: true),
                       panel, "over 8192")
        XCTAssertEqual(CaptureSizing.size(panel: panel, framebuffer: nil, ownDownscale: true, wantsBGRA: true), panel, "no mode")
    }
}

final class AdaptiveBitrateTests: XCTestCase {
    private func feed(_ c: inout AdaptiveBitrateController, rtt: Double, at now: Double,
                      dropped: Int = 0, skipped: Int = 0, queue: Int = 0) -> Int? {
        c.observe(rttMs: rtt, droppedFrames: dropped, skippedFrames: skipped, queueDepth: queue, now: now)
    }

    func testWiFiStartsHighWithAReadableFloor() {
        let c = AdaptiveBitrateController(config: .wifi(ceilingMbps: 80))
        XCTAssertEqual(c.currentMbps, 30)
        XCTAssertEqual(c.config.minMbps, 12)
        XCTAssertEqual(AdaptiveBitrateController(config: .wifi(ceilingMbps: 4)).config.maxMbps, 12)
    }

    /// The 2026-12-04 log: RTT 7 ms with lone radio spikes of 72-283 ms took the
    /// old controller from 25 to 6 Mbit/s in 7 s. A lone spike changes nothing now.
    func testLoneRadioSpikeDoesNotLowerTheBitrate() {
        var c = AdaptiveBitrateController(config: .wifi(ceilingMbps: 50))
        XCTAssertNil(feed(&c, rtt: 7, at: 0.0))
        XCTAssertNil(feed(&c, rtt: 283, at: 0.5))
        XCTAssertEqual(c.lastQueuingDelayMs, 276)
        XCTAssertNil(feed(&c, rtt: 8, at: 1.0))
        XCTAssertNil(feed(&c, rtt: 72, at: 1.5))
        XCTAssertNil(feed(&c, rtt: 7, at: 2.0))
        XCTAssertEqual(c.currentMbps, 30)
    }

    func testLastingDelayLowersTheBitrate() {
        var c = AdaptiveBitrateController(config: .wifi(ceilingMbps: 50))
        XCTAssertNil(feed(&c, rtt: 7, at: 0.0))
        XCTAssertNil(feed(&c, rtt: 60, at: 0.5))
        XCTAssertEqual(feed(&c, rtt: 70, at: 1.0), 25) // 30 * 0.85
    }

    func testDropsAndBacklogLowerTheBitrateWithCooldown() {
        var c = AdaptiveBitrateController(config: .wifi(ceilingMbps: 50))
        XCTAssertEqual(feed(&c, rtt: 7, at: 0.0, dropped: 3), 22) // 30 * 0.75
        XCTAssertNil(feed(&c, rtt: 7, at: 0.5, skipped: 2), "cooldown")
        XCTAssertEqual(feed(&c, rtt: 7, at: 1.0, skipped: 2), 18) // 22 * 0.85
        XCTAssertEqual(feed(&c, rtt: 7, at: 2.0, queue: 2), 15)
    }

    func testRecoversEverySecondWhileHealthy() {
        var c = AdaptiveBitrateController(config: .init(minMbps: 12, maxMbps: 50, initialMbps: 12))
        XCTAssertNil(feed(&c, rtt: 7, at: 0.0))
        XCTAssertNil(feed(&c, rtt: 7, at: 0.5))
        XCTAssertEqual(feed(&c, rtt: 8, at: 1.0), 14)
        XCTAssertNil(feed(&c, rtt: 7, at: 1.5))
        XCTAssertEqual(feed(&c, rtt: 7, at: 2.0), 16)
        // A spike above the target pauses the climb without lowering the bitrate.
        XCTAssertNil(feed(&c, rtt: 30, at: 2.5))
        XCTAssertNil(feed(&c, rtt: 7, at: 3.0))
        XCTAssertNil(feed(&c, rtt: 7, at: 3.5))
        XCTAssertEqual(feed(&c, rtt: 7, at: 4.0), 18)
    }

    func testRespectsMinAndMaxBounds() {
        var c = AdaptiveBitrateController(config: .init(minMbps: 6, maxMbps: 10, initialMbps: 8, decreaseCooldown: 0, increaseInterval: 1))
        for i in 0..<10 { _ = feed(&c, rtt: 100, at: Double(i), dropped: 3, queue: 4) }
        XCTAssertEqual(c.currentMbps, 6)
        for i in 10..<25 { _ = feed(&c, rtt: 5, at: Double(i)) }
        XCTAssertEqual(c.currentMbps, 10)
    }
}

final class PipelineMetricsTests: XCTestCase {
    func testPercentilesAndDropCounters() {
        var metrics = PipelineMetrics(capacity: 100)
        for v in 1...100 {
            metrics.recordLatencyMs(Double(v))
        }
        metrics.noteEncoderDrop()
        metrics.noteNetworkDrop()
        metrics.noteNetworkDrop()
        metrics.noteDecoderDrop()

        let s = metrics.summary()
        XCTAssertEqual(s.count, 100)
        XCTAssertEqual(s.p50Ms, 50)
        XCTAssertEqual(s.p95Ms, 95)
        XCTAssertEqual(s.p99Ms, 99)
        XCTAssertEqual(s.maxMs, 100)
        XCTAssertEqual(s.encoderDrops, 1)
        XCTAssertEqual(s.networkDrops, 2)
        XCTAssertEqual(s.decoderDrops, 1)
    }
}

/// BUG-02 (audit 2026-11-28): the Security tab reports every part of Install Extras, not the .so alone.
final class TouchIDSetupTests: XCTestCase {
    func testStatusNamesWhatIsMissing() {
        XCTAssertEqual(TouchIDSetup(sudoModule: false, lockScreenPlugin: false, installedKey: nil, iPadKey: "A").status,
                       .notInstalled)
        XCTAssertEqual(TouchIDSetup(sudoModule: true, lockScreenPlugin: false, installedKey: "A\n", iPadKey: "A").status,
                       .partial(missing: [.lockScreenPlugin]))
        XCTAssertEqual(TouchIDSetup(sudoModule: true, lockScreenPlugin: true, installedKey: "", iPadKey: nil).status,
                       .partial(missing: [.key]))
    }

    func testKeyComparison() {
        XCTAssertEqual(TouchIDSetup(sudoModule: true, lockScreenPlugin: true, installedKey: "A\n", iPadKey: "A").status,
                       .installed)
        XCTAssertEqual(TouchIDSetup(sudoModule: true, lockScreenPlugin: true, installedKey: "A", iPadKey: "B").status,
                       .keyChanged)
        XCTAssertEqual(TouchIDSetup(sudoModule: true, lockScreenPlugin: true, installedKey: "A", iPadKey: nil).status,
                       .installed, "no iPad connected: nothing to compare")
    }
}

final class AdminPromptGuardTests: XCTestCase {
    func testOneQuickRetryStillGetsTouchID() {
        var guardState = AdminPromptGuard()
        XCTAssertFalse(guardState.suppresses(at: 100))
        XCTAssertFalse(guardState.suppresses(at: 101), "a person reopening the dialog within 5 s must not be blocked")
    }

    func testThirdRequestWithinTenSecondsPausesForThirtySeconds() {
        var guardState = AdminPromptGuard()
        XCTAssertFalse(guardState.suppresses(at: 100))
        XCTAssertFalse(guardState.suppresses(at: 102.5))
        XCTAssertTrue(guardState.suppresses(at: 104.4))
        XCTAssertEqual(guardState.pausedUntil, 134.4, accuracy: 0.001)
        XCTAssertTrue(guardState.suppresses(at: 120))
        XCTAssertFalse(guardState.suppresses(at: 135), "Touch ID comes back after the pause")
    }

    func testRequestsSpreadOverTimeNeverPause() {
        var guardState = AdminPromptGuard()
        for t in stride(from: 0.0, to: 120, by: 6) {
            XCTAssertFalse(guardState.suppresses(at: t))
        }
    }
}

final class AdaptiveBitrateDirectWiFiTests: XCTestCase {
    func testDirectWiFiStartsHigherAndFloorsHigherThanRouterWiFi() {
        let direct = AdaptiveBitrateController.Config.wifiDirect(ceilingMbps: 60)
        let router = AdaptiveBitrateController.Config.wifi(ceilingMbps: 60)
        XCTAssertGreaterThan(direct.initialMbps, router.initialMbps)
        XCTAssertGreaterThan(direct.minMbps, router.minMbps)
        XCTAssertLessThan(direct.increaseInterval, router.increaseInterval)
    }

    func testDirectWiFiIgnoresSingleRTTSpikeAndRecoversQuickly() {
        var abr = AdaptiveBitrateController(config: .wifiDirect(ceilingMbps: 60))
        XCTAssertEqual(abr.currentMbps, 40)
        // Baseline ping
        XCTAssertNil(abr.observe(rttMs: 3.0, droppedFrames: 0, skippedFrames: 0, queueDepth: 0, now: 1.0))
        // Single AWDL radio spike must not cut bitrate
        XCTAssertNil(abr.observe(rttMs: 55.0, droppedFrames: 0, skippedFrames: 0, queueDepth: 0, now: 1.5))
        XCTAssertEqual(abr.currentMbps, 40)
        // Backlog triggers a cut, then healthy samples step back up within 0.75 s
        let cut = abr.observe(rttMs: 4.0, droppedFrames: 0, skippedFrames: 1, queueDepth: 2, now: 2.0)
        XCTAssertNotNil(cut)
        XCTAssertLessThan(abr.currentMbps, 40)
        XCTAssertNil(abr.observe(rttMs: 3.2, droppedFrames: 0, skippedFrames: 0, queueDepth: 0, now: 2.5))
        let recovered = abr.observe(rttMs: 3.1, droppedFrames: 0, skippedFrames: 0, queueDepth: 0, now: 3.3)
        XCTAssertNotNil(recovered)
        XCTAssertGreaterThan(recovered ?? 0, cut ?? 0)
    }
}

final class DisplayPositionTests: XCTestCase {
    func testOriginAndInferRoundTripForAllFourSides() {
        let main = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let ipad = CGSize(width: 1366, height: 1024)
        for pos in DisplayPosition.allCases {
            let origin = pos.origin(for: ipad, relativeTo: main)
            let bounds = CGRect(origin: origin, size: ipad)
            XCTAssertEqual(DisplayPosition.infer(displayBounds: bounds, relativeTo: main), pos)
        }
        XCTAssertEqual(DisplayPosition.left.origin(for: ipad, relativeTo: main), CGPoint(x: -1366, y: 208))
        XCTAssertEqual(DisplayPosition.right.origin(for: ipad, relativeTo: main), CGPoint(x: 2560, y: 208))
        XCTAssertEqual(DisplayPosition.above.origin(for: ipad, relativeTo: main), CGPoint(x: 597, y: -1024))
        XCTAssertEqual(DisplayPosition.below.origin(for: ipad, relativeTo: main), CGPoint(x: 597, y: 1440))
    }
}
