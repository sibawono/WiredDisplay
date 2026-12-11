import CoreGraphics

/// "Looks like" sizes offered for the virtual display: `larger` enlarges UI (~0.86x, matching
/// native @2x on iPads using iPadOS Display Zoom: More Space); `native` is the panel at @2x;
/// `more` and `most` scale the UI down. The panel is always streamed at its native pixels.
public enum DisplaySpace: String, CaseIterable, Sendable {
    case larger, native, more, most

    public var title: String {
        switch self {
        case .larger: return "Larger"
        case .native: return "Default"
        case .more: return "More"
        case .most: return "Most"
        }
    }

    public var factor: Double {
        switch self {
        case .larger: return 0.8591
        case .native: return 1
        case .more: return 1.125
        case .most: return 1.25
        }
    }

    /// Stable wire identifier for `.displaySpace(UInt8)` so older iPad clients keep
    /// 0 = Default, 1 = More, 2 = Most, while newer clients also understand 3 = Larger.
    public var wireID: UInt8 {
        switch self {
        case .native: return 0
        case .more: return 1
        case .most: return 2
        case .larger: return 3
        }
    }

    public init?(wireID: UInt8) {
        switch wireID {
        case 0: self = .native
        case 1: self = .more
        case 2: self = .most
        case 3: self = .larger
        default: return nil
        }
    }

    /// Point sizes for every space: even sides, the panel's aspect.
    public static func modeSizes(panelWidth: UInt32, panelHeight: UInt32, hiDPI: Bool) -> [DisplaySpace: CGSize] {
        let divisor = hiDPI ? 2.0 : 1.0
        var sizes: [DisplaySpace: CGSize] = [:]
        for space in allCases {
            let width = (Double(panelWidth) / divisor * space.factor / 2).rounded() * 2
            let height = (width * Double(panelHeight) / Double(panelWidth) / 2).rounded() * 2
            sizes[space] = CGSize(width: width, height: height)
        }
        return sizes
    }

    /// The space whose size is exactly these points, if any (a size the user set by hand is none).
    public static func matching(points: CGSize, panelWidth: UInt32, panelHeight: UInt32, hiDPI: Bool) -> DisplaySpace? {
        let sizes = modeSizes(panelWidth: panelWidth, panelHeight: panelHeight, hiDPI: hiDPI)
        return allCases.first { sizes[$0] == points }
    }

    /// Physical display dimensions in millimeters that macOS 26.1/27 will bring online at HiDPI.
    /// macOS 26.1 refuses virtual displays under ~160 cm^2 with >2000 px descriptors, and
    /// macOS 27 falls back to 1x when width < 166 mm (common in portrait).
    public static func safePhysicalSizeMillimeters(pixelWidth: UInt32, pixelHeight: UInt32,
                                                   pixelsPerInch: UInt16, hiDPI: Bool) -> CGSize {
        let w = Double(max(pixelWidth, 1))
        let h = Double(max(pixelHeight, 1))
        let ppi = Double(pixelsPerInch == 0 ? 264 : pixelsPerInch)
        var mmW = w / ppi * 25.4
        var mmH = h / ppi * 25.4

        guard hiDPI else { return CGSize(width: mmW, height: mmH) }

        let minWidthMm = 175.0
        let minAreaMm2 = 16_500.0
        if mmW < minWidthMm {
            let scale = minWidthMm / mmW
            mmW *= scale
            mmH *= scale
        }
        let area = mmW * mmH
        if area < minAreaMm2 {
            let scale = (minAreaMm2 / area).squareRoot()
            mmW *= scale
            mmH *= scale
        }
        return CGSize(width: mmW, height: mmH)
    }
}

/// What ScreenCaptureKit should deliver and what VideoEncoder should encode.
public enum CaptureSizing {
    private static func validSameAspect(_ source: CGSize, panel: CGSize) -> Bool {
        source.width >= 640 && source.height >= 480 &&
        source.width <= 8192 && source.height <= 8192 &&
        panel.width > 0 && panel.height > 0 &&
        abs(source.width / source.height - panel.width / panel.height) < 0.005
    }

    /// What ScreenCaptureKit should deliver:
    /// - `More`/`Most` (`framebuffer > panel`): full HiDPI framebuffer when `wantsBGRA`, so
    ///   `ChromaConverter` downscales on the GPU with its area filter instead of SCK's scaler.
    /// - `Larger` (`framebuffer < panel`): full HiDPI framebuffer (for all lanes), so macOS's
    ///   native 1:1 pixels are captured and encoded directly without host-side upscaling.
    /// - Otherwise: panel size.
    public static func size(panel: CGSize, framebuffer: CGSize?, ownDownscale: Bool, wantsBGRA: Bool) -> CGSize {
        guard ownDownscale, let source = framebuffer,
              source.width != panel.width || source.height != panel.height,
              validSameAspect(source, panel: panel) else { return panel }
        if source.width < panel.width && source.height < panel.height {
            return CGSize(width: Double(Int(source.width) & ~1), height: Double(Int(source.height) & ~1))
        }
        guard wantsBGRA else { return panel }
        return source
    }

    /// What VideoEncoder should encode:
    /// - `Larger` (`framebuffer < panel`): encode the native HiDPI framebuffer 1:1 (no pre-encode
    ///   upscale blur, +35% bits/pixel, lower latency); the iPad Metal renderer upscales directly
    ///   to the panel in one sharp pass.
    /// - `Default`, `More`, `Most`: encode at the panel's native pixel dimensions.
    public static func encodeSize(panel: CGSize, framebuffer: CGSize?, ownDownscale: Bool) -> CGSize {
        guard ownDownscale, let source = framebuffer,
              source.width < panel.width && source.height < panel.height,
              validSameAspect(source, panel: panel) else { return panel }
        let w = Int(source.width) & ~1
        let h = Int(source.height) & ~1
        guard w >= 640, h >= 480 else { return panel }
        return CGSize(width: Double(w), height: Double(h))
    }
}
