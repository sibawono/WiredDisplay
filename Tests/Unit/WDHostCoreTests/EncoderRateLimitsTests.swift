import XCTest
import WDHostCore

final class EncoderRateLimitsTests: XCTestCase {
    func testUSBKeepsOnePointFiveTimesPerSecond() {
        XCTAssertEqual(EncoderRateLimits.dataRateLimits(bitsPerSecond: 80_000_000, wifi: false),
                       [15_000_000, 1])
    }

    /// P1-170: 35 Mbit/s over Wi-Fi allows ~38.5 Mbit/s per second and
    /// ~52.5 Mbit/s over any 100 ms, not 52.5 Mbit/s for a whole second.
    func testWiFiAddsAShortWindowAndTightensTheSecond() {
        let limits = EncoderRateLimits.dataRateLimits(bitsPerSecond: 35_000_000, wifi: true)
        XCTAssertEqual(limits, [4_812_500, 1, 656_250, 0.1])
    }

    func testLimitsStayWithinInt32() {
        let limits = EncoderRateLimits.dataRateLimits(bitsPerSecond: Int(Int32.max) * 16, wifi: false)
        XCTAssertLessThanOrEqual(limits[0], Double(Int32.max))
    }

    func testUSBTargetBitrateScalesWithLinkSpeedAndRefreshRate() {
        // USB 2.0 (480 Mbps) and unknown speed stay conservative.
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 60, usbLinkSpeedBps: 480_000_000), 80)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: 480_000_000), 110)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 60, usbLinkSpeedBps: nil), 80)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: nil), 110)

        // SuperSpeed USB 3 / USB 4 / Thunderbolt (>= 5 Gbps) unlocks higher headroom.
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 60, usbLinkSpeedBps: 5_000_000_000), 110)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: 10_000_000_000), 160)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: 40_000_000_000), 160)

        // Explicit user --bitrate overrides are always respected verbatim.
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 50, fps: 120, usbLinkSpeedBps: 10_000_000_000), 50)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 140, fps: 60, usbLinkSpeedBps: 480_000_000), 140)

        // Pro bitrate (200 Mb/s) applies only on SuperSpeed USB 3 / Thunderbolt and never saturates USB 2.0.
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 60, usbLinkSpeedBps: 10_000_000_000, proBitrate: true), 200)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: 5_000_000_000, proBitrate: true), 200)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 60, usbLinkSpeedBps: 480_000_000, proBitrate: true), 80)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 80, fps: 120, usbLinkSpeedBps: nil, proBitrate: true), 110)
        XCTAssertEqual(EncoderRateLimits.usbTargetBitrateMbps(baseMbps: 90, fps: 60, usbLinkSpeedBps: 10_000_000_000, proBitrate: true), 90)
    }

    func testUSBLinkSpeedLabelFormatting() {
        XCTAssertNil(EncoderRateLimits.usbLinkSpeedLabel(bps: nil))
        XCTAssertNil(EncoderRateLimits.usbLinkSpeedLabel(bps: 0))
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedLabel(bps: 480_000_000), "480M")
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedLabel(bps: 5_000_000_000), "5G")
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedLabel(bps: 10_000_000_000), "10G")
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedLabel(bps: 40_000_000_000), "40G")
    }

    func testIOKitUSBDeviceSpeedMapping() {
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 2), 480_000_000)
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 3), 5_000_000_000)
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 4), 10_000_000_000)
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 5), 20_000_000_000)
        XCTAssertEqual(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 6), 40_000_000_000)
        XCTAssertNil(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: -1))
        XCTAssertNil(EncoderRateLimits.usbLinkSpeedBps(iokitDeviceSpeed: 99))
    }

    func testUSBTransportDisplayCategories() {
        let unknown = EncoderRateLimits.usbTransportDisplay(bps: nil)
        XCTAssertEqual(unknown.title, "USB-C")
        XCTAssertNil(unknown.detail)

        let usb2 = EncoderRateLimits.usbTransportDisplay(bps: 480_000_000)
        XCTAssertEqual(usb2.title, "USB-C 2.0")
        XCTAssertEqual(usb2.detail, "480 Mb/s")

        let usb30 = EncoderRateLimits.usbTransportDisplay(bps: 5_000_000_000)
        XCTAssertEqual(usb30.title, "USB 3.0")
        XCTAssertEqual(usb30.detail, "5 Gb/s")

        let usb32 = EncoderRateLimits.usbTransportDisplay(bps: 10_000_000_000)
        XCTAssertEqual(usb32.title, "USB 3.1/3.2")
        XCTAssertEqual(usb32.detail, "10 Gb/s")

        let usb32x2 = EncoderRateLimits.usbTransportDisplay(bps: 20_000_000_000)
        XCTAssertEqual(usb32x2.title, "USB 3.2")
        XCTAssertEqual(usb32x2.detail, "20 Gb/s")

        let tb = EncoderRateLimits.usbTransportDisplay(bps: 40_000_000_000)
        XCTAssertEqual(tb.title, "Thunderbolt")
        XCTAssertEqual(tb.detail, "40 Gb/s")
    }

    func testAdaptiveMotionPipeliningDecision() {
        // First frame or slow typing/idle (>= 25 ms gap): flush synchronously for ~9.6 ms latency.
        XCTAssertFalse(EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: nil))
        XCTAssertFalse(EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: 25_000_000))
        XCTAssertFalse(EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: 120_000_000))

        // Continuous 60 Hz (16.67 ms) and 120 Hz (8.33 ms) motion: pipeline asynchronously.
        XCTAssertTrue(EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: 16_666_667))
        XCTAssertTrue(EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: 8_333_333))

        // Idle flush delay stays safely above one frame interval at both 60 Hz and 120 Hz.
        XCTAssertGreaterThan(EncoderRateLimits.hevcIdleFlushDelay(fps: 60), 1.0 / 60.0)
        XCTAssertGreaterThan(EncoderRateLimits.hevcIdleFlushDelay(fps: 120), 1.0 / 120.0)
        XCTAssertEqual(EncoderRateLimits.hevcIdleFlushDelay(fps: 60), 0.022, accuracy: 0.0001)
        XCTAssertEqual(EncoderRateLimits.hevcIdleFlushDelay(fps: 120), 0.012, accuracy: 0.0001)
    }
}
