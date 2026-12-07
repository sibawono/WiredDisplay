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
}
