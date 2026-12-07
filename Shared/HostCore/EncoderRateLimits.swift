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
}
