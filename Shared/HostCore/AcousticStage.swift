import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Physical placement of the iPad relative to the Mac when **Both Speakers (Mac + iPad)** is active.
/// Shapes the Mac mirror and iPad stereo feeds to avoid treble comb-filtering and widen the soundstage.
public enum SpeakerPlacement: String, CaseIterable, Sendable {
    /// Identical stereo on both Mac and iPad (classic Both Speakers behavior).
    case standard
    /// iPad positioned above a Mac mini (primary display): Mac plays a warm low-pass bass fill
    /// (< 380 Hz, immune to treble comb-filtering) while iPad plays full crisp wide stereo.
    case aboveMac
    /// iPad positioned to the left of the Mac: iPad emphasizes Left, Mac emphasizes Right.
    case leftOfMac
    /// iPad positioned to the right of the Mac: Mac emphasizes Left, iPad emphasizes Right.
    case rightOfMac

    public var title: String {
        switch self {
        case .standard: return "Standard"
        case .aboveMac: return "Above"
        case .leftOfMac: return "Left"
        case .rightOfMac: return "Right"
        }
    }

    public var detail: String {
        switch self {
        case .standard:
            return "Identical stereo on both Mac and iPad."
        case .aboveMac:
            return "iPad above Mac: Mac adds bass-mid body (auto-tuned for your Mac speaker) while iPad plays wide stereo."
        case .leftOfMac:
            return "iPad on the left: iPad leads the left channel, Mac leads the right."
        case .rightOfMac:
            return "iPad on the right: Mac leads the left channel, iPad leads the right."
        }
    }
}

/// Hardware speaker capability profile for the Mac mirror in `.aboveMac` mode.
/// Auto-detected from the Mac model (via CoreTypes UTType) and CoreAudio output transport.
public enum MacSpeakerProfile: String, Sendable, Equatable {
    /// Mac mini built-in compact single driver: 90 Hz sub-bass protection + gentle treble shelf.
    case macMiniBuiltIn
    /// Mac Studio built-in driver (larger chassis): 75 Hz HPF + gentle treble shelf.
    case macStudioBuiltIn
    /// Mac Pro built-in driver: 70 Hz HPF + gentle treble shelf.
    case macProBuiltIn
    /// MacBook Pro / MacBook Air / iMac built-in multi-speaker array: 50 Hz HPF + subtle treble shelf.
    case multiSpeakerBuiltIn
    /// External speakers, monitors, USB DAC, HDMI, Bluetooth, or 3.5 mm line-out:
    /// full-range passband with DC rumble protection only.
    case fullRangeExternal

    /// Classifies a Mac from its UTType/model identifier string and whether output is built-in speaker.
    public static func classify(modelIdentifier: String, isBuiltInSpeaker: Bool) -> MacSpeakerProfile {
        guard isBuiltInSpeaker else { return .fullRangeExternal }
        let id = modelIdentifier.lowercased()
        if id.contains("macmini") { return .macMiniBuiltIn }
        if id.contains("macstudio") { return .macStudioBuiltIn }
        if id.contains("macpro") { return .macProBuiltIn }
        return .multiSpeakerBuiltIn
    }

    /// Resolves the current Mac's CoreTypes UTType identifier (works on Intel and Apple Silicon
    /// `Mac14,x`–`Mac18,x`+), falling back to raw `hw.model`.
    public static func currentMacModelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let hwModel = String(decoding: buf.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
        #if canImport(UniformTypeIdentifiers)
        if let uti = UTType(tag: hwModel,
                            tagClass: UTTagClass(rawValue: "com.apple.device-model-code"),
                            conformingTo: nil) {
            return uti.identifier
        }
        #endif
        return hwModel
    }

    /// Native SF Symbol matching the current Mac hardware family.
    public static func currentMacSFSymbol(modelIdentifier: String = currentMacModelIdentifier()) -> String {
        let id = modelIdentifier.lowercased()
        if id.contains("macbook") { return "laptopcomputer" }
        if id.contains("macmini") { return "macmini.fill" }
        if id.contains("macstudio") { return "macstudio.fill" }
        if id.contains("macpro") { return "macpro.gen3.fill" }
        return "desktopcomputer"
    }
}

/// Real-time safe 2nd-order Butterworth high-pass biquad filter (zero heap allocation).
/// Protects small Mac mini drivers from sub-bass over-excursion ("pok-pok" thumping).
public struct BiquadHighPass: Sendable {
    private let b0: Float, b1: Float, b2: Float
    private let a1: Float, a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    public init(cutoffHz: Double = 115, sampleRate: Double = 48_000) {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let q = sqrt(0.5)
        let alpha = sinW0 / (2.0 * q)
        let a0 = 1.0 + alpha
        self.b0 = Float(((1.0 + cosW0) * 0.5) / a0)
        self.b1 = Float((-(1.0 + cosW0)) / a0)
        self.b2 = Float(((1.0 + cosW0) * 0.5) / a0)
        self.a1 = Float((-2.0 * cosW0) / a0)
        self.a2 = Float((1.0 - alpha) / a0)
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }
}

/// Real-time safe 2nd-order Butterworth low-pass biquad filter (zero heap allocation).
/// Used on the Mac mini mirror speaker in `.aboveMac` mode so treble never comb-filters
/// against the iPad's speakers while low frequencies (< 380 Hz) add natural warmth and body.
public struct BiquadLowPass: Sendable {
    private let b0: Float, b1: Float, b2: Float
    private let a1: Float, a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    public init(cutoffHz: Double = 380, sampleRate: Double = 48_000) {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let q = sqrt(0.5) // Butterworth maximally flat passband (Q = 0.7071)
        let alpha = sinW0 / (2.0 * q)
        let a0 = 1.0 + alpha
        self.b0 = Float(((1.0 - cosW0) * 0.5) / a0)
        self.b1 = Float((1.0 - cosW0) / a0)
        self.b2 = Float(((1.0 - cosW0) * 0.5) / a0)
        self.a1 = Float((-2.0 * cosW0) / a0)
        self.a2 = Float((1.0 - alpha) / a0)
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        // Transposed Direct Form II: numerically stable and branch-free for audio IO threads.
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }
}

/// Real-time safe 1st-order low-pass filter (6 dB/oct, zero heap allocation).
/// Introduces minimal phase shift in the bass-mid band (100–600 Hz) so the Mac speaker sums
/// constructively in phase with the iPad above instead of cancelling mid-bass detail.
public struct OnePoleLowPass: Sendable {
    private let alpha: Float
    private var state: Float = 0

    public init(cutoffHz: Double = 1400, sampleRate: Double = 48_000) {
        self.alpha = Float(1.0 - exp(-2.0 * Double.pi * cutoffHz / sampleRate))
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        state += alpha * (x - state)
        return state
    }

    public mutating func reset() {
        state = 0
    }
}

/// Real-time safe 2nd-order Peaking EQ biquad filter (Audio EQ Cookbook, zero heap allocation).
/// Adds warm, round bass-mid body (~185 Hz) to small Mac speakers so cutting sub-bass never sounds hollow.
public struct BiquadPeakingEQ: Sendable {
    private let b0: Float, b1: Float, b2: Float
    private let a1: Float, a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    public init(centerHz: Double = 185, q: Double = 0.85, gainDB: Double = 2.8, sampleRate: Double = 48_000) {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * centerHz / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)
        let a0 = 1.0 + alpha / a
        self.b0 = Float((1.0 + alpha * a) / a0)
        self.b1 = Float((-2.0 * cosW0) / a0)
        self.b2 = Float((1.0 - alpha * a) / a0)
        self.a1 = Float((-2.0 * cosW0) / a0)
        self.a2 = Float((1.0 - alpha / a) / a0)
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }
}

/// Real-time safe 2nd-order High-Shelf biquad filter (Audio EQ Cookbook, zero heap allocation).
/// Gently tames upper treble on the Mac speaker so the iPad above leads crisp vocals & highs
/// without muffling the Mac's natural midrange or altering its factory speaker voicing.
public struct BiquadHighShelf: Sendable {
    private let b0: Float, b1: Float, b2: Float
    private let a1: Float, a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    public init(cutoffHz: Double = 2400, gainDB: Double = -3.5, sampleRate: Double = 48_000) {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 * sqrt(0.5) // Butterworth maximally flat shelf (S = 1.0)
        let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
        let a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha
        self.b0 = Float((a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha)) / a0)
        self.b1 = Float((-2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0)) / a0)
        self.b2 = Float((a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha)) / a0)
        self.a1 = Float((2.0 * ((a - 1.0) - (a + 1.0) * cosW0)) / a0)
        self.a2 = Float(((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha) / a0)
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }
}

/// RT-safe acoustic DSP for Dual-Speaker placement (`HostAudioBridge`).
public struct AcousticStageDSP: Sendable {
    public let speakerProfile: MacSpeakerProfile
    private var highPassLeft: BiquadHighPass
    private var highPassRight: BiquadHighPass
    private var highShelfLeft: BiquadHighShelf
    private var highShelfRight: BiquadHighShelf
    private let aboveMacLevel: Float
    private let clipThreshold: Float
    private let clipCeiling: Float
    private var lastPlacement: SpeakerPlacement = .standard
    /// 10 ms (480 frames @ 48 kHz) linear crossfade counter for clickless placement switches.
    private var crossfadeRemaining = 0
    private static let crossfadeFrames = 480

    public init(speakerProfile: MacSpeakerProfile = .macMiniBuiltIn) {
        self.speakerProfile = speakerProfile
        switch speakerProfile {
        case .macMiniBuiltIn:
            // Transparent tuning: preserves Apple's natural Mac mini voicing (zero double-EQ),
            // blocks <85 Hz driver excursion, and gently shelves treble (-3.5 dB > 2.4 kHz).
            highPassLeft = BiquadHighPass(cutoffHz: 90, sampleRate: 48_000)
            highPassRight = BiquadHighPass(cutoffHz: 90, sampleRate: 48_000)
            highShelfLeft = BiquadHighShelf(cutoffHz: 2400, gainDB: -3.5, sampleRate: 48_000)
            highShelfRight = BiquadHighShelf(cutoffHz: 2400, gainDB: -3.5, sampleRate: 48_000)
            aboveMacLevel = 0.90
            clipThreshold = 0.78
            clipCeiling = 0.94
        case .macStudioBuiltIn:
            highPassLeft = BiquadHighPass(cutoffHz: 75, sampleRate: 48_000)
            highPassRight = BiquadHighPass(cutoffHz: 75, sampleRate: 48_000)
            highShelfLeft = BiquadHighShelf(cutoffHz: 2600, gainDB: -3.0, sampleRate: 48_000)
            highShelfRight = BiquadHighShelf(cutoffHz: 2600, gainDB: -3.0, sampleRate: 48_000)
            aboveMacLevel = 0.92
            clipThreshold = 0.80
            clipCeiling = 0.95
        case .macProBuiltIn:
            highPassLeft = BiquadHighPass(cutoffHz: 70, sampleRate: 48_000)
            highPassRight = BiquadHighPass(cutoffHz: 70, sampleRate: 48_000)
            highShelfLeft = BiquadHighShelf(cutoffHz: 2600, gainDB: -3.0, sampleRate: 48_000)
            highShelfRight = BiquadHighShelf(cutoffHz: 2600, gainDB: -3.0, sampleRate: 48_000)
            aboveMacLevel = 0.92
            clipThreshold = 0.80
            clipCeiling = 0.95
        case .multiSpeakerBuiltIn:
            // MacBook Pro / MacBook Air / iMac multi-speaker array: keep deep woofer bass intact.
            highPassLeft = BiquadHighPass(cutoffHz: 50, sampleRate: 48_000)
            highPassRight = BiquadHighPass(cutoffHz: 50, sampleRate: 48_000)
            highShelfLeft = BiquadHighShelf(cutoffHz: 3000, gainDB: -2.5, sampleRate: 48_000)
            highShelfRight = BiquadHighShelf(cutoffHz: 3000, gainDB: -2.5, sampleRate: 48_000)
            aboveMacLevel = 0.94
            clipThreshold = 0.82
            clipCeiling = 0.96
        case .fullRangeExternal:
            // External speakers / monitors / DAC / line-out: nearly untouched full-range.
            highPassLeft = BiquadHighPass(cutoffHz: 30, sampleRate: 48_000)
            highPassRight = BiquadHighPass(cutoffHz: 30, sampleRate: 48_000)
            highShelfLeft = BiquadHighShelf(cutoffHz: 3500, gainDB: -1.5, sampleRate: 48_000)
            highShelfRight = BiquadHighShelf(cutoffHz: 3500, gainDB: -1.5, sampleRate: 48_000)
            aboveMacLevel = 0.96
            clipThreshold = 0.85
            clipCeiling = 0.97
        }
    }

    /// Processes planar Float32 stereo samples in-place on the Mac mirror render thread.
    /// Zero heap allocations, zero locks.
    public mutating func processMacMirror(left: UnsafeMutablePointer<Float>?,
                                          right: UnsafeMutablePointer<Float>?,
                                          frames: Int,
                                          placement: SpeakerPlacement) {
        if placement != lastPlacement {
            highPassLeft.reset()
            highPassRight.reset()
            highShelfLeft.reset()
            highShelfRight.reset()
            lastPlacement = placement
            crossfadeRemaining = Self.crossfadeFrames
        }
        guard frames > 0, let left else { return }
        if placement == .standard {
            if crossfadeRemaining > 0 {
                // Smooth 10 ms ramp back to dry standard stereo to avoid switch ticks.
                for i in 0..<frames {
                    guard crossfadeRemaining > 0 else { break }
                    let alpha = 1.0 - Float(crossfadeRemaining) / Float(Self.crossfadeFrames)
                    let gain = 0.5 + 0.5 * alpha
                    left[i] *= gain
                    right?[i] *= gain
                    crossfadeRemaining -= 1
                }
            }
            return
        }
        switch placement {
        case .standard:
            break
        case .aboveMac:
            // Transparent, profile-adaptive shaping: preserves natural Mac voicing while
            // protecting small drivers from sub-bass excursion and gently shelving treble.
            let level = aboveMacLevel
            if let right {
                for i in 0..<frames {
                    let rawL = left[i], rawR = right[i]
                    let wetL = Self.softClip(highShelfLeft.process(highPassLeft.process(rawL)) * level,
                                             threshold: clipThreshold, ceiling: clipCeiling)
                    let wetR = Self.softClip(highShelfRight.process(highPassRight.process(rawR)) * level,
                                             threshold: clipThreshold, ceiling: clipCeiling)
                    if crossfadeRemaining > 0 {
                        let alpha = 1.0 - Float(crossfadeRemaining) / Float(Self.crossfadeFrames)
                        left[i] = rawL * (1 - alpha) + wetL * alpha
                        right[i] = rawR * (1 - alpha) + wetR * alpha
                        crossfadeRemaining -= 1
                    } else {
                        left[i] = wetL
                        right[i] = wetR
                    }
                }
            } else {
                for i in 0..<frames {
                    let rawL = left[i]
                    let wetL = Self.softClip(highShelfLeft.process(highPassLeft.process(rawL)) * level,
                                             threshold: clipThreshold, ceiling: clipCeiling)
                    if crossfadeRemaining > 0 {
                        let alpha = 1.0 - Float(crossfadeRemaining) / Float(Self.crossfadeFrames)
                        left[i] = rawL * (1 - alpha) + wetL * alpha
                        crossfadeRemaining -= 1
                    } else {
                        left[i] = wetL
                    }
                }
            }
        case .leftOfMac:
            // iPad is on the left -> Mac emphasizes Right channel with gentle Left crossfeed.
            guard let right else { return }
            for i in 0..<frames {
                let l = left[i], r = right[i]
                let wetL = max(-1, min(1, 0.25 * l + 0.80 * r))
                let wetR = max(-1, min(1, 0.12 * l + 0.92 * r))
                if crossfadeRemaining > 0 {
                    let alpha = 1.0 - Float(crossfadeRemaining) / Float(Self.crossfadeFrames)
                    left[i] = l * (1 - alpha) + wetL * alpha
                    right[i] = r * (1 - alpha) + wetR * alpha
                    crossfadeRemaining -= 1
                } else {
                    left[i] = wetL
                    right[i] = wetR
                }
            }
        case .rightOfMac:
            // iPad is on the right -> Mac emphasizes Left channel with gentle Right crossfeed.
            guard let right else { return }
            for i in 0..<frames {
                let l = left[i], r = right[i]
                let wetL = max(-1, min(1, 0.92 * l + 0.12 * r))
                let wetR = max(-1, min(1, 0.80 * l + 0.25 * r))
                if crossfadeRemaining > 0 {
                    let alpha = 1.0 - Float(crossfadeRemaining) / Float(Self.crossfadeFrames)
                    left[i] = l * (1 - alpha) + wetL * alpha
                    right[i] = r * (1 - alpha) + wetR * alpha
                    crossfadeRemaining -= 1
                } else {
                    left[i] = wetL
                    right[i] = wetR
                }
            }
        }
    }

    /// Recommended Sync delay (ms) for Both Speakers based on active transport.
    public static func recommendedSyncDelayMs(isWiFi: Bool) -> Double {
        isWiFi ? 65 : 45
    }

    /// Generates a gentle 3-chime Left -> Center -> Right stereo test sequence (48 kHz Int16 stereo)
    /// split into 10 ms packets (480 frames each) for live Dual-Speaker testing.
    public static func generateStereoTestChunks(sampleRate: Int = 48_000, chunkFrames: Int = 480) -> [[Int16]] {
        // 3 soft musical chimes: A4 (440 Hz) Left, C5 (523.25 Hz) Center, E5 (659.25 Hz) Right.
        let notes: [(freq: Double, leftGain: Double, rightGain: Double)] = [
            (440.00, 1.0, 0.0),
            (523.25, 0.72, 0.72),
            (659.25, 0.0, 1.0),
        ]
        let toneFrames = Int(Double(sampleRate) * 0.38)
        let gapFrames = Int(Double(sampleRate) * 0.10)
        let amplitude = 0.28 * Double(Int16.max)
        var interleaved: [Int16] = []
        interleaved.reserveCapacity(notes.count * (toneFrames + gapFrames) * 2)

        for note in notes {
            for i in 0..<toneFrames {
                let t = Double(i) / Double(sampleRate)
                let progress = Double(i) / Double(toneFrames)
                // Smooth raised-cosine fade in/out (zero click) + gentle warm 2nd harmonic
                let env: Double = progress < 0.08
                    ? 0.5 - 0.5 * cos(.pi * progress / 0.08)
                    : (progress > 0.72 ? 0.5 + 0.5 * cos(.pi * (progress - 0.72) / 0.28) : 1.0)
                let wave = (0.82 * sin(2.0 * .pi * note.freq * t) + 0.18 * sin(2.0 * .pi * note.freq * 2.0 * t)) * env * amplitude
                interleaved.append(clampInt16(Float(wave * note.leftGain)))
                interleaved.append(clampInt16(Float(wave * note.rightGain)))
            }
            interleaved.append(contentsOf: repeatElement(Int16(0), count: gapFrames * 2))
        }

        let chunkSamples = chunkFrames * 2
        var chunks: [[Int16]] = []
        chunks.reserveCapacity((interleaved.count + chunkSamples - 1) / chunkSamples)
        var offset = 0
        while offset < interleaved.count {
            let end = min(offset + chunkSamples, interleaved.count)
            var slice = Array(interleaved[offset..<end])
            if slice.count < chunkSamples {
                slice.append(contentsOf: repeatElement(Int16(0), count: chunkSamples - slice.count))
            }
            chunks.append(slice)
            offset = end
        }
        return chunks
    }

    /// Processes interleaved Int16 stereo samples for the iPad speaker when Both Speakers is active.
    /// Returns the original array untouched for `.standard` (zero copy).
    public static func processIPadSamples(_ samples: [Int16], channels: Int, placement: SpeakerPlacement) -> [Int16] {
        guard placement != .standard, channels == 2, samples.count >= 2 else { return samples }
        let frameCount = samples.count / 2
        var out = samples
        switch placement {
        case .standard:
            break
        case .aboveMac:
            // Keep center Mid full and warm (0.96x headroom) while gently widening Side (+14%),
            // with soft-knee limiting so hot deep-bass masters never hard-clip on iPad speakers.
            for i in 0..<frameCount {
                let idx = i * 2
                let l = Float(out[idx])
                let r = Float(out[idx + 1])
                let mid = (l + r) * 0.5 * 0.96
                let side = (l - r) * 0.5 * 1.14
                out[idx] = clampInt16Soft(mid + side)
                out[idx + 1] = clampInt16Soft(mid - side)
            }
        case .leftOfMac:
            // iPad is on the left -> emphasize Left channel while keeping natural stereo body.
            for i in 0..<frameCount {
                let idx = i * 2
                let l = Float(out[idx])
                let r = Float(out[idx + 1])
                out[idx] = clampInt16(0.92 * l + 0.12 * r)
                out[idx + 1] = clampInt16(0.75 * l + 0.28 * r)
            }
        case .rightOfMac:
            // iPad is on the right -> emphasize Right channel while keeping natural stereo body.
            for i in 0..<frameCount {
                let idx = i * 2
                let l = Float(out[idx])
                let r = Float(out[idx + 1])
                out[idx] = clampInt16(0.28 * l + 0.75 * r)
                out[idx + 1] = clampInt16(0.12 * l + 0.92 * r)
            }
        }
        return out
    }

    /// C1-smooth soft-knee limiter: linear up to `threshold`, smoothly compresses toward `ceiling`.
    @inline(__always)
    private static func softClip(_ x: Float, threshold: Float = 0.72, ceiling: Float = 0.92) -> Float {
        let ax = abs(x)
        if ax <= threshold { return x }
        let headroom = ceiling - threshold
        let compressed = threshold + headroom * tanh((ax - threshold) / headroom)
        return x >= 0 ? compressed : -compressed
    }

    @inline(__always)
    private static func clampInt16Soft(_ value: Float) -> Int16 {
        let norm = value / 32767.0
        let limited = softClip(norm, threshold: 0.90, ceiling: 0.995)
        return clampInt16(limited * 32767.0)
    }

    @inline(__always)
    private static func clampInt16(_ value: Float) -> Int16 {
        if value >= Float(Int16.max) { return Int16.max }
        if value <= Float(Int16.min) { return Int16.min }
        return Int16(value.rounded())
    }
}
