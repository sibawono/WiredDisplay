/// `kVTCompressionPropertyKey_DataRateLimits` values: pairs of
/// (bytes, seconds), each a ceiling the encoder stays under.
public enum EncoderRateLimits {
    /// - Parameters:
    ///   - bitsPerSecond: the average bitrate target.
    ///   - wifi: over Wi-Fi the encoder sent ~55 Mbit/s for 2 s against a
    ///     35 Mbit/s target (measured 2026-12-07 15:57:50), which the 1.5x
    ///     per-second ceiling allowed; those bursts queued up to 925 KB in the
    ///     Mac's send buffer (P1-170). Wi-Fi gets 1.1x per second and 1.5x per
    ///     100 ms, so a keyframe or a large screen change is spread over
    ///     several frames instead of sent at once. USB-C keeps 1.5x per second.
    public static func dataRateLimits(bitsPerSecond: Int, wifi: Bool) -> [Double] {
        let bytesPerSecond = Double(max(1, bitsPerSecond)) / 8
        let cap = Double(Int32.max)
        guard wifi else { return [min(bytesPerSecond * 1.5, cap).rounded(.down), 1] }
        return [min(bytesPerSecond * 1.1, cap).rounded(.down), 1,
                min(bytesPerSecond * 1.5 * 0.1, cap).rounded(.down), 0.1]
    }

    /// True when the negotiated USB link is SuperSpeed (USB 3.0 / 3.1 / 3.2 / USB 4 / Thunderbolt, >= 5 Gbit/s).
    public static func isUSBSuperSpeed(bps: Int?) -> Bool {
        (bps ?? 0) >= 5_000_000_000
    }

    /// Default USB-C bitrate target in Mbit/s when the user did not override `--bitrate`.
    /// Scales safely with negotiated USB link speed (`usbmuxd` / IOKit) and refresh rate:
    /// - USB 2.0 (480 Mbit/s) or unknown: 80 Mbit/s at <=60 Hz, 110 Mbit/s at >60 Hz.
    /// - USB 3 / USB 4 / Thunderbolt (>=5 Gbit/s): 110 Mbit/s at <=60 Hz, 160 Mbit/s at >60 Hz,
    ///   or 200 Mbit/s when the opt-in Pro bitrate toggle is enabled.
    public static func usbTargetBitrateMbps(baseMbps: Int, fps: Int, usbLinkSpeedBps: Int?,
                                            proBitrate: Bool = false) -> Int {
        guard baseMbps == 80 else { return baseMbps }
        let superSpeed = isUSBSuperSpeed(bps: usbLinkSpeedBps)
        if proBitrate && superSpeed { return 200 }
        switch (superSpeed, fps > 60) {
        case (true, true): return 160
        case (true, false): return 110
        case (false, true): return 110
        case (false, false): return 80
        }
    }

    /// Converts IOKit `IOUSBHostDevice` `"Device Speed"` enum (0..6) to bit/s.
    /// `usbmuxd` on macOS often hardcodes `ConnectionSpeed` to 480 Mbps even on 5/10 Gbps links,
    /// whereas IOKit reports the true negotiated physical link speed shown in System Information.
    public static func usbLinkSpeedBps(iokitDeviceSpeed: Int) -> Int? {
        switch iokitDeviceSpeed {
        case 0: return 1_500_000          // Low Speed (1.5 Mbps)
        case 1: return 12_000_000         // Full Speed (12 Mbps)
        case 2: return 480_000_000        // High Speed (USB 2.0, 480 Mbps)
        case 3: return 5_000_000_000      // SuperSpeed (USB 3.0, 5 Gbps)
        case 4: return 10_000_000_000     // SuperSpeedPlus (USB 3.1/3.2, 10 Gbps)
        case 5: return 20_000_000_000     // SuperSpeedPlusBy2 (20 Gbps)
        case 6: return 40_000_000_000     // USB4 / Thunderbolt (40 Gbps)
        default: return nil
        }
    }

    /// Human-readable USB-C category and link-speed detail for the Live Performance UI,
    /// sized to fit cleanly without truncation in the 3-column diagnostics card.
    public static func usbTransportDisplay(bps: Int?) -> (title: String, detail: String?) {
        guard let bps, bps >= 1_000_000 else { return ("USB-C", nil) }
        switch bps {
        case 40_000_000_000...:
            return ("Thunderbolt", "\(bps / 1_000_000_000) Gb/s")
        case 20_000_000_000..<40_000_000_000:
            return ("USB 3.2", "\(bps / 1_000_000_000) Gb/s")
        case 10_000_000_000..<20_000_000_000:
            return ("USB 3.1/3.2", "\(bps / 1_000_000_000) Gb/s")
        case 5_000_000_000..<10_000_000_000:
            return ("USB 3.0", "\(bps / 1_000_000_000) Gb/s")
        default:
            return ("USB-C 2.0", "\(bps / 1_000_000) Mb/s")
        }
    }

    /// Adaptive motion pipelining threshold: when consecutive frames arrive within 25 ms
    /// (>= 40 fps, covering continuous 60 Hz and 120 Hz motion), Apple Silicon HEVC runs
    /// asynchronously (depth 3) instead of blocking per-frame on `CompleteFrames`.
    /// Slower bursts (typing, clicks, idle updates) flush synchronously for ~9.6 ms latency.
    public static let motionPipelineThresholdNanos: UInt64 = 25_000_000

    public static func shouldPipelineHEVC(sinceLastSubmitNanos delta: UInt64?) -> Bool {
        guard let delta else { return false }
        return delta < motionPipelineThresholdNanos
    }

    /// Idle flush delay after an async HEVC submission: comfortably above one frame period
    /// (8.33 ms at 120 Hz, 16.67 ms at 60 Hz) so continuous motion never triggers false flushes,
    /// while promptly draining the final frame of a burst when motion stops.
    public static func hevcIdleFlushDelay(fps: Int) -> Double {
        fps > 60 ? 0.012 : 0.022
    }

    /// Compact link-speed suffix for logs (e.g. "480M", "5G", "10G", "40G"), or nil if unknown.
    public static func usbLinkSpeedLabel(bps: Int?) -> String? {
        guard let bps, bps >= 1_000_000 else { return nil }
        if bps >= 1_000_000_000 {
            let gbps = Double(bps) / 1_000_000_000
            if gbps.rounded() == gbps { return "\(Int(gbps))G" }
            return String(format: "%.1fG", gbps)
        }
        return "\(bps / 1_000_000)M"
    }
}
