import CoreMedia
import Foundation
import os
import VideoToolbox
import WDHostCore
import WDSession
import WDVideo

/// Chroma handling (BUG-034).
enum ChromaMode: String, Sendable {
    /// 4:2:0 low-latency only (default before hybrid).
    case c420 = "420"
    /// HEVC RExt 4:4:4 for every frame. Sharp colour edges, but the standard
    /// rate controller it needs made the cursor lag (measured 200+ ms gaps).
    case c444 = "444"
    /// 4:2:0 low-latency while the screen moves; once it is still, a 4:4:4
    /// keyframe (plus refinements) replaces it. Motion resumes on 4:2:0 with a
    /// keyframe.
    case hybrid
}

/// Real-time hardware encoder (R-VID-01). Output arrives on VideoToolbox's
/// thread as wire-ready access units; keyframes carry parameter sets in-band.
/// H.264 uses High profile (the spec's "baseline" means the default codec,
/// not the Baseline profile; iPad decoders handle High). HEVC is optional and
/// falls back to H.264 if the hardware session cannot be created.
final class VideoEncoder: @unchecked Sendable {
    enum Error: Swift.Error, CustomStringConvertible {
        case create(OSStatus)
        var description: String {
            switch self { case .create(let status): return "VTCompressionSessionCreate failed: \(status)" }
        }
    }

    /// One compression session plus the optional GPU conversion feeding it.
    private struct Lane: @unchecked Sendable {
        let session: VTCompressionSession
        let transfer: VTPixelTransferSession?
        let pool: CVPixelBufferPool?
        let label: String
        /// 4:2:0 lanes: GPU conversion with filtered chroma (VideoToolbox
        /// point-samples it); nil = VideoToolbox.
        var gpu: ChromaConverter? = nil

        /// Converts `source` for this lane (matrix only, no gamma change, then
        /// tagged 709 like the rest of the pipeline). Returns the source as-is
        /// when the lane takes the capture format directly.
        func prepare(_ source: CVPixelBuffer) -> CVPixelBuffer? {
            guard let transfer, let pool else { return source }
            var converted: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &converted) == kCVReturnSuccess, let converted else { return nil }
            if let gpu, gpu.convert(source, into: converted) { return converted }
            guard VTPixelTransferSessionTransferImage(transfer, from: source, to: converted) == noErr else { return nil }
            CVBufferSetAttachment(converted, kCVImageBufferTransferFunctionKey,
                                  kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            return converted
        }

        func warmUp(displayP3: Bool, tenBit: Bool) {
            guard let pool else { return }
            var allocated: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &allocated) == kCVReturnSuccess,
                  let buffer = allocated,
                  CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return }
            for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
                if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                    let count = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
                    if tenBit {
                        let black: UInt16 = plane == 0 ? 0x1000 : 0x8000
                        base.assumingMemoryBound(to: UInt16.self).initialize(repeating: black, count: count / 2)
                    } else {
                        memset(base, plane == 0 ? 16 : 128, count)
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey,
                                  displayP3 ? kCVImageBufferColorPrimaries_P3_D65 : kCVImageBufferColorPrimaries_ITU_R_709_2,
                                  .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
            let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            // The first real frame is forced to be a keyframe. This frame never reaches the peer.
            let status = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer,
                                                         presentationTimeStamp: .zero, duration: .invalid,
                                                         frameProperties: nil, infoFlagsOut: nil) { status, _, _ in
                if status != noErr { Log.warn("4:4:4 encoder warm-up output failed: \(status)") }
            }
            guard status == noErr else {
                Log.warn("4:4:4 encoder warm-up submission failed: \(status)")
                return
            }
            let drain = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .zero)
            if drain == noErr {
                let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- started) / 1e6
                Log.info(String(format: "encoder warm-up: %@ %.1f ms", label, elapsed))
            } else {
                Log.warn("4:4:4 encoder warm-up drain failed: \(drain)")
            }
        }

        func invalidate() {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
            if let transfer { VTPixelTransferSessionInvalidate(transfer) }
        }
    }

    /// Encoder tuning (D-037); command-line switches for A/B tests.
    nonisolated(unsafe) static var powerEfficient = false
    nonisolated(unsafe) static var periodicKeyframes = false
    /// GPU conversion for every BGRA lane (filtered 4:2:0 chroma; faster 4:4:4); `--chroma-filter off` = VideoToolbox.
    nonisolated(unsafe) static var filteredChroma = true
    /// "More/most space": capture the full HiDPI framebuffer and downscale it
    /// to the panel here (area filter) instead of in ScreenCaptureKit;
    /// `--own-downscale off` for A/B tests.
    nonisolated(unsafe) static var ownDownscale = true

    let codec: VideoCodec
    let chroma: ChromaMode
    /// True when the capture must deliver BGRA (4:4:4 or 10-bit lanes convert it).
    var wantsBGRA: Bool { chroma != .c420 || tenBit }
    /// HEVC Main10 / RExt 10-bit: keeps the precision of dithered gradients
    /// that 8-bit encoding rounds into visible bands (BUG-035).
    let tenBit: Bool
    private let motion: Lane
    private let still: Lane?
    private let fps: Int
    /// Maximum frames allowed in-flight inside VideoToolbox concurrently.
    /// Apple Silicon Media Engine is internally pipelined: keeping 2-3 frames
    /// in flight lets 120 Hz sustain full 120 fps even when single-frame encode
    /// latency is ~9-10 ms, while still bounding latency tightly.
    private let maxInFlightEncode: Int
    /// Idle flush delay after the last HEVC frame submission so low-FPS typing
    /// or clicks never sit in Apple Silicon's 1-frame lookahead buffer, while
    /// continuous 60/120 Hz motion never blocks on CompleteFrames.
    private let idleFlushDelay: Double
    private let onUnit: @Sendable (SampleBuffers.EncodedFrame, UInt64) -> Void
    private let invalidated = OSAllocatedUnfairLock(initialState: false)
    private let signposter = OSSignposter(subsystem: "com.wireddisplay.host", category: "encoder")

    /// Frame state. Last captured frame (unconverted), re-encoded for keyframe
    /// requests and refinement because ScreenCaptureKit only delivers changed
    /// frames (review finding 5).
    private let stateLock = NSLock()
    private var lastSource: CVPixelBuffer?
    private var frameGeneration: UInt64 = 0
    private var stillActive = false
    /// Increments on frames that count as motion; refinement (and the switch
    /// to the 4:4:4 lane) waits for it to stay unchanged.
    private var motionGeneration: UInt64 = 0
    private var lastCursor = CGPoint.zero
    private var lastCursorMove: UInt64 = 0
    /// False with the local cursor (D-038): the pointer is not in the video,
    /// so moving it must not hold the screen on the 4:2:0 lane or delay the
    /// 4:4:4 refinement (audit B-5).
    private let cursorInVideo: Bool
    /// Last input event from the iPad (key, click, scroll); key presses on
    /// the Mac's own keyboard are read from the event system. Typing changes
    /// only a few hundred pixels, but it must not wait for the slower 4:4:4
    /// lane (measured p95 52-83 ms vs 24 ms while typing).
    private var lastInput: UInt64 = 0
    private let stats = LaneStats()
    /// Consumed by whichever lane submits next; set on start, on request and on
    /// every lane switch (the decoder must restart at a keyframe).
    private var pendingKeyframe = true

    /// Output ordering across lanes: a unit is sent only if its lane epoch is
    /// still current, checked and sent under one lock, so a late frame from
    /// the previous lane can never follow the new lane's keyframe.
    private let outputLock = NSLock()
    private var epoch: UInt64 = 0

    private let repeatQueue = DispatchQueue(label: "wireddisplay.host.encoder.repeat")

    /// Conversion runs here, never on ScreenCaptureKit's callback. GPU conversion
    /// completes asynchronously into `encodeQueue`, allowing frame N+1's GPU
    /// conversion to overlap with frame N's hardware HEVC encode (bounded to at
    /// most 2 in-flight GPU conversions so stale frames still coalesce).
    private let submitQueue = DispatchQueue(label: "wireddisplay.host.encoder.submit", qos: .userInteractive)
    private let encodeQueue = DispatchQueue(label: "wireddisplay.host.encoder.encode", qos: .userInteractive)
    private var submitting = false
    private var inFlightGPU = 0
    private var waitingSubmit: (job: Job, time: CMTime)?

    /// Send backpressure (Wi-Fi, P1-154): video frames still waiting to be
    /// sent. While `backlogLimit` or more wait, a new frame is held here
    /// (newest wins, its keyframe request carried over) instead of encoded,
    /// so the sender never has to drop its queue and ask for a keyframe.
    /// Set once, before the first frame.
    var sendBacklog: (@Sendable () -> Int)?
    /// Wi-Fi session: tighter burst limits (P1-170).
    private let wifi: Bool
    static let backlogLimit = 2
    private var heldForBacklog: (job: Job, time: CMTime)?
    private var backlogRetryScheduled = false
    private let skippedLock = OSAllocatedUnfairLock(initialState: 0)

    /// Frames held back for send backpressure since the last call.
    func takeSkippedForBacklog() -> Int { skippedLock.withLock { v in defer { v = 0 }; return v } }

    /// Latest live telemetry (FPS and encode p50 ms) for the Host Diagnostics UI.
    var liveTelemetry: (fps: Double, encodeP50Ms: Double) { stats.currentSummary() }

    init(codec: VideoCodec, width: Int, height: Int, fps: Int, bitrateMbps: Int, displayP3: Bool,
         chroma requested: ChromaMode = .c420, tenBit requestedTenBit: Bool = false, cursorInVideo: Bool = true,
         wifi: Bool = false,
         onUnit: @escaping @Sendable (SampleBuffers.EncodedFrame, UInt64) -> Void) throws {
        self.codec = codec
        self.fps = max(fps, 1)
        self.maxInFlightEncode = 3
        self.idleFlushDelay = EncoderRateLimits.hevcIdleFlushDelay(fps: self.fps)
        self.cursorInVideo = cursorInVideo
        self.wifi = wifi
        self.onUnit = onUnit
        let chroma: ChromaMode = codec == .hevc ? requested : .c420 // 4:4:4 needs HEVC RExt
        self.chroma = chroma
        let tenBit = requestedTenBit && codec == .hevc // no hardware 10-bit H.264
        self.tenBit = tenBit
        let common = (codec: codec, width: width, height: height, fps: fps, bitrateMbps: bitrateMbps,
                      displayP3: displayP3, tenBit: tenBit, wifi: wifi)
        switch chroma {
        case .c420:
            motion = try Self.makeLane(common, full444: false, convertFromBGRA: tenBit)
            still = nil
        case .c444:
            motion = try Self.makeLane(common, full444: true, convertFromBGRA: true)
            still = nil
        case .hybrid:
            let motionLane = try Self.makeLane(common, full444: false, convertFromBGRA: true)
            do {
                still = try Self.makeLane(common, full444: true, convertFromBGRA: true)
            } catch {
                motionLane.invalidate()
                throw error
            }
            motion = motionLane
        }
        still?.warmUp(displayP3: displayP3, tenBit: tenBit)
        let rcDescription: String = {
            if chroma == .c444 { return "standard (4:4:4)" }
            if codec == .hevc { return "standard (HEVC speed-priority)" }
            if fps > 60 { return "standard (high refresh)" }
            return chroma == .hybrid ? "low-latency, standard on the 4:4:4 lane" : "low-latency"
        }()
        Log.info("encoder ready: \(codec) \(width)x\(height) \(fps) fps \(bitrateMbps) Mbit/s, " +
                 "\(displayP3 ? "P3" : "sRGB") tags, chroma \(chroma.rawValue), \(tenBit ? 10 : 8)-bit, " +
                 "rate control \(rcDescription), " +
                 "periodic keyframes \(Self.periodicKeyframes)")
    }

    private static func makeLane(_ c: (codec: VideoCodec, width: Int, height: Int, fps: Int, bitrateMbps: Int, displayP3: Bool, tenBit: Bool, wifi: Bool),
                                 full444: Bool, convertFromBGRA: Bool) throws -> Lane {
        // Low-latency rate control only produces 4:2:0 (measured: it silently
        // falls back to Main 4:2:0), so the 4:4:4 lane uses the standard one.
        var specification: [CFString: Any] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
        // On Apple Silicon, EnableLowLatencyRateControl on HEVC 4:2:0/10 paced at ~15 ms
        // (with 130 ms burst stalls) and rejected PrioritizeEncodingSpeedOverQuality (-12900),
        // whereas standard hardware RC with MaxFrameDelayCount=0 + ExpectedFrameRate>=120 +
        // PrioritizeEncodingSpeedOverQuality sustains 60-120 fps at ~5-9 ms (D-036 / P1-164).
        let lowLatency = !full444 && c.codec == .h264 && c.fps <= 60
        if lowLatency { specification[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
        var created: VTCompressionSession?
        var status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(c.width), height: Int32(c.height),
            codecType: c.codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            encoderSpecification: specification as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        // Fallback when low-latency rate control is rejected by the hardware encoder (e.g. AMD Macs).
        if (status != noErr || created == nil) && lowLatency {
            Log.warn("low-latency encoder creation failed (\(status)); retrying standard hardware rate control")
            specification.removeValue(forKey: kVTVideoEncoderSpecification_EnableLowLatencyRateControl)
            status = VTCompressionSessionCreate(
                allocator: nil, width: Int32(c.width), height: Int32(c.height),
                codecType: c.codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
                encoderSpecification: specification as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
                outputCallback: nil, refcon: nil, compressionSessionOut: &created)
        }
        guard status == noErr, let session = created else { throw Error.create(status) }

        // kVTCompressionPropertyKey_AverageBitRate is signed 32-bit; clamp to Int32.max to prevent wrap/-12900.
        let bitsPerSecond = Self.clampedBitsPerSecond(mbps: c.bitrateMbps)
        var properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,          // no B-frames: lowest latency
            kVTCompressionPropertyKey_AverageBitRate: bitsPerSecond,
            // Cap bursts: 1.5x the average per second; over Wi-Fi tighter, with a 100 ms window (P1-170).
            kVTCompressionPropertyKey_DataRateLimits: EncoderRateLimits.dataRateLimits(bitsPerSecond: bitsPerSecond,
                                                                                       wifi: c.wifi) as CFArray,
            // On Apple Silicon standard-RC HEVC uses ExpectedFrameRate for Media Engine
            // DVFS P-state pacing: at 60 it clocks down to ~16 ms after ~5 s of light frames
            // (BN-01). Hinting 120 keeps the Media Engine in its fast P-state while
            // AverageBitRate / DataRateLimits still bound actual bandwidth.
            kVTCompressionPropertyKey_ExpectedFrameRate: lowLatency ? c.fps : max(c.fps, 120),
            // Latency over battery: do not let the media engine slow down to
            // just meet the frame rate (D-037).
            kVTCompressionPropertyKey_MaximizePowerEfficiency: VideoEncoder.powerEfficient,
            // No periodic keyframes (D-037): each one is a large frame and a
            // visible hitch; the iPad asks for one when it needs it.
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: VideoEncoder.periodicKeyframes ? 2 : 3600,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: VideoEncoder.periodicKeyframes ? 120 : 216_000,
            // Display P3 primaries only with --color p3 (BUG-033; sRGB is the default).
            kVTCompressionPropertyKey_ColorPrimaries: c.displayP3
                ? kCVImageBufferColorPrimaries_P3_D65 : kCVImageBufferColorPrimaries_ITU_R_709_2,
            // BT.709 transfer, not sRGB: with the sRGB tag the iPad rendered every
            // tone ~10 levels brighter (mid-grey 148 -> 158); with 709 it matches
            // the Mac within 1 level (BUG-034, measured A/B).
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ]
        // Low-latency rate control already holds no frames and rejects this key (-12900);
        // Apple Silicon HEVC standard RC also rejects it (-12900, flushed via CompleteFrames).
        let usesLowLatency = specification[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] != nil
        if c.codec == .h264 && !usesLowLatency {
            properties[kVTCompressionPropertyKey_MaxFrameDelayCount] = 0
        }
        // Prioritize encoding speed over quality on both 4:4:4 and 4:2:0 HEVC lanes
        // to keep hardware encode latency well below one 60 Hz frame budget (16.67 ms).
        if c.codec == .hevc { properties[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality] = true }
        if !full444 { // 4:4:4: the encoder picks HEVC RExt from the source format
            properties[kVTCompressionPropertyKey_ProfileLevel] = c.codec == .hevc
                ? (c.tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel)
                : kVTProfileLevel_H264_High_AutoLevel
        }
        for (key, value) in properties {
            let result = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
            if result != noErr { Log.warn("encoder property \(key) not applied: \(result)") }
        }
        VTCompressionSessionPrepareToEncodeFrames(session)

        guard convertFromBGRA else { return Lane(session: session, transfer: nil, pool: nil, label: "4:2:0") }
        var transferSession: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transferSession) == noErr,
              let transferSession else {
            VTCompressionSessionInvalidate(session)
            throw Error.create(-1)
        }
        // Matrix conversion only: keep the source's sRGB-encoded values (no gamma
        // change), exactly as ScreenCaptureKit's own 4:2:0 output delivers them
        // (measured: otherwise ~11 levels darker).
        VTSessionSetProperty(transferSession, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
                             value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        VTSessionSetProperty(transferSession, key: kVTPixelTransferPropertyKey_DestinationColorPrimaries,
                             value: c.displayP3 ? kCVImageBufferColorPrimaries_P3_D65 : kCVImageBufferColorPrimaries_ITU_R_709_2)
        VTSessionSetProperty(transferSession, key: kVTPixelTransferPropertyKey_DestinationTransferFunction,
                             value: kCVImageBufferTransferFunction_sRGB)
        // When the capture is larger than the panel ("more/most space", own
        // downscale): scale to fill exactly (same aspect) with an averaging
        // downsampler, the quality counterpart of ChromaConverter's area filter.
        VTSessionSetProperty(transferSession, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal)
        VTSessionSetProperty(transferSession, key: kVTPixelTransferPropertyKey_DownsamplingMode,
                             value: kVTDownsamplingMode_Average)
        var pool: CVPixelBufferPool?
        let format = switch (full444, c.tenBit) {
        case (true, true): kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
        case (true, false): kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange
        case (false, true): kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        case (false, false): kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: format,
                                           kCVPixelBufferWidthKey: c.width, kCVPixelBufferHeightKey: c.height,
                                           kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                                           kCVPixelBufferMetalCompatibilityKey: true]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        guard let pool else {
            VTPixelTransferSessionInvalidate(transferSession)
            VTCompressionSessionInvalidate(session)
            throw Error.create(-2)
        }
        var lane = Lane(session: session, transfer: transferSession, pool: pool,
                        label: (full444 ? "4:4:4" : "4:2:0") + (c.tenBit ? "/10" : ""))
        if VideoEncoder.filteredChroma {
            lane.gpu = ChromaConverter(tenBit: c.tenBit, full444: full444, displayP3: c.displayP3)
            let format = full444 ? "4:4:4" : "4:2:0"
            Log.info("encoder: \(format) conversion \(lane.gpu != nil ? "on the GPU" : "by VideoToolbox (GPU converter unavailable)")")
        }
        return lane
    }

    deinit { invalidate() }

    private static func clampedBitsPerSecond(mbps: Int) -> Int {
        let clampedMbps = max(1, min(mbps, 2000))
        return min(clampedMbps * 1_000_000, Int(Int32.max))
    }

    /// Updates target bitrate live on active VTCompressionSessions without rebuilding them.
    /// Runs asynchronously on `encodeQueue` so it never blocks input handling on `HostController.queue`.
    func updateBitrate(_ mbps: Int) {
        encodeQueue.async { [weak self] in
            guard let self else { return }
            self.submitLock.lock()
            defer { self.submitLock.unlock() }
            guard !self.invalidated.withLock({ $0 }) else { return }
            let bps = Self.clampedBitsPerSecond(mbps: mbps)
            let limits = EncoderRateLimits.dataRateLimits(bitsPerSecond: bps, wifi: self.wifi) as CFArray
            let lanes: [Lane] = [self.motion] + (self.still.map { [$0] } ?? [])
            for lane in lanes {
                VTSessionSetProperty(lane.session, key: kVTCompressionPropertyKey_AverageBitRate, value: bps as CFNumber)
                VTSessionSetProperty(lane.session, key: kVTCompressionPropertyKey_DataRateLimits, value: limits)
            }
            Log.info("encoder bitrate updated live to \(mbps) Mbit/s")
        }
    }

    private var dropReplayScheduled = false

    /// Re-encodes the last captured frame after one frame interval so a dropped
    /// final frame of a burst never leaves the Mac and iPad displays diverged.
    func requestDropReplay() {
        let (shouldSchedule, generation): (Bool, UInt64) = stateLock.withLock {
            guard !dropReplayScheduled else { return (false, frameGeneration) }
            dropReplayScheduled = true
            return (true, frameGeneration)
        }
        guard shouldSchedule else { return }
        let delay = max(1.0 / Double(fps), 0.008)
        repeatQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            let job: Job? = self.stateLock.withLock {
                self.dropReplayScheduled = false
                guard !self.invalidated.withLock({ $0 }),
                      self.frameGeneration == generation, !self.submitting, self.inFlightGPU == 0 else { return nil }
                return self.takeJob()
            }
            if let job {
                self.schedule(job, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
            }
        }
    }

    func requestKeyframe() {
        let generation = stateLock.withLock { () -> UInt64 in
            pendingKeyframe = true
            return frameGeneration
        }
        repeatQueue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            let job: Job? = self.stateLock.withLock {
                guard self.frameGeneration == generation, self.pendingKeyframe else { return nil }
                return self.takeJob()
            }
            guard let job else { return } // a new frame already carried the keyframe
            self.schedule(job, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
        }
    }

    /// What one submission needs, decided atomically under `stateLock`.
    private var lastCaptureTime = CMTime.invalid

    /// Crosses to the submit queue; its buffer is only read there.
    private struct Job: @unchecked Sendable {
        let captureTime: CMTime
        let source: CVPixelBuffer
        let lane: Lane
        let force: Bool
        let epoch: UInt64

        /// This job, carrying the keyframe of one it replaces.
        func forcing(_ also: Bool) -> Job {
            Job(captureTime: captureTime, source: source, lane: lane, force: force || also, epoch: epoch)
        }
    }

    /// Hands a job to the submit queue; a job already waiting there is
    /// replaced by this newer one (its keyframe request carries over).
    private func schedule(_ job: Job, presentationTime: CMTime) {
        if let backlog = sendBacklog, backlog() >= Self.backlogLimit {
            let retry: Bool = stateLock.withLock {
                heldForBacklog = (job.forcing(heldForBacklog?.job.force ?? false), presentationTime)
                guard !backlogRetryScheduled else { return false }
                backlogRetryScheduled = true
                return true
            }
            skippedLock.withLock { $0 += 1 }
            if retry { retryHeldFrame() }
            return
        }
        let pendingJob: Job? = stateLock.withLock {
            // Supersede any older frame held for backlog so retryHeldFrame() cannot
            // later submit a stale frame out of order after this newer one.
            let staleHeld = heldForBacklog
            heldForBacklog = nil
            let effectiveJob = job.forcing(staleHeld?.job.force ?? false)
            if submitting || inFlightGPU >= 2 {
                let replaced = waitingSubmit
                waitingSubmit = (effectiveJob.forcing(replaced?.job.force ?? false), presentationTime)
                if replaced != nil { stats.coalesced() }
                return nil
            }
            submitting = true
            return effectiveJob
        }
        guard let pendingJob else { return }
        submitQueue.async { [weak self] in self?.drainSubmits(pendingJob, presentationTime) }
    }

    /// Polls every 4 ms (a quarter frame) until the send queue has room, then
    /// encodes the newest held frame, so the iPad never stays behind the Mac.
    private func retryHeldFrame() {
        repeatQueue.asyncAfter(deadline: .now() + 0.004) { [weak self] in
            guard let self else { return }
            if self.invalidated.withLock({ $0 }) {
                self.stateLock.withLock { self.heldForBacklog = nil; self.backlogRetryScheduled = false }
                return
            }
            if let backlog = self.sendBacklog, backlog() >= Self.backlogLimit {
                self.retryHeldFrame()
                return
            }
            let held: (job: Job, time: CMTime)? = self.stateLock.withLock {
                self.backlogRetryScheduled = false
                defer { self.heldForBacklog = nil }
                return self.heldForBacklog
            }
            if let held { self.schedule(held.job, presentationTime: held.time) }
        }
    }

    private func drainSubmits(_ first: Job, _ time: CMTime) {
        var next: (job: Job, time: CMTime)? = (first, time)
        while let current = next {
            submit(current.job, presentationTime: current.time)
            next = stateLock.withLock {
                guard inFlightGPU < 2, let waiting = waitingSubmit else {
                    submitting = false
                    return nil
                }
                waitingSubmit = nil
                return waiting
            }
        }
    }

    private func releaseGPUSlot() {
        let next: (job: Job, time: CMTime)? = stateLock.withLock {
            inFlightGPU = max(0, inFlightGPU - 1)
            guard !submitting, inFlightGPU < 2, let waiting = waitingSubmit else { return nil }
            waitingSubmit = nil
            submitting = true
            return waiting
        }
        if let next {
            submitQueue.async { [weak self] in self?.drainSubmits(next.job, next.time) }
        }
    }

    /// Call with `stateLock` held. Lock order: stateLock, then outputLock.
    private func takeJob() -> Job? {
        guard let source = lastSource else { return nil }
        let force = pendingKeyframe
        pendingKeyframe = false
        return Job(captureTime: lastCaptureTime, source: source, lane: stillActive ? still! : motion, force: force,
                   epoch: outputLock.withLock { epoch })
    }

    /// Call with `stateLock` held: makes the other lane current.
    private func switchLane(toStill: Bool) {
        stillActive = toStill
        pendingKeyframe = true
        stats.laneSwitch()
        outputLock.withLock { epoch &+= 1 }
    }

    /// Hybrid policy: a frame is motion if more than this share of the screen
    /// changed, or the cursor moved within `cursorWindow`. Small updates (a
    /// spinner, a clock, a caret) do not hold the screen on the 4:2:0 lane.
    /// 10 %: measured background activity (an app's progress animation)
    /// redrew 7.5 % of the screen continuously; at 2 % the 4:4:4 lane never
    /// engaged. Animations above 10 % (22.7 % for the test pattern, scrolling,
    /// window drags) stay on 4:2:0; smaller updates encode on the 4:4:4 lane
    /// at p50 ~16 ms, p95 ~24 ms (measured).
    private static let motionDirtyShare = 0.1
    private static let cursorWindowNanos: UInt64 = 200_000_000
    /// Typing cadence is ~150-300 ms per key; 320 ms keeps rapid typing on the
    /// fast 4:2:0 lane while sharpening to 4:4:4 10-bit promptly once typing pauses.
    private static let inputWindowNanos: UInt64 = 320_000_000

    /// Called for every input event the iPad sends.
    func noteInput() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        stateLock.withLock { lastInput = now }
    }

    /// Call with `stateLock` held: which recent activity makes this a motion
    /// frame, if any (for the lane statistics).
    private func activityReason(_ now: UInt64, sinceKey: Double) -> String? {
        if now &- lastCursorMove < Self.cursorWindowNanos { return "cursor" }
        if now &- lastInput < Self.inputWindowNanos { return "ipad-input" }
        if sinceKey.isFinite, sinceKey >= 0, sinceKey * 1e9 < Double(Self.inputWindowNanos) { return "typing" }
        return nil
    }

    /// Call with `stateLock` held: nanoseconds until neither the cursor nor
    /// iPad input counts as recent activity (0 = quiet now).
    private func activityRemaining(_ now: UInt64) -> UInt64 {
        let cursor = Self.cursorWindowNanos &- min(now &- lastCursorMove, Self.cursorWindowNanos)
        let input = Self.inputWindowNanos &- min(now &- lastInput, Self.inputWindowNanos)
        // Typing on any keyboard: the Mac's own, or the iPad's (injected).
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let keyNanos = sinceKey.isFinite && sinceKey >= 0 ? UInt64(min(sinceKey, 10) * 1e9) : UInt64.max
        let typing = Self.inputWindowNanos &- min(keyNanos, Self.inputWindowNanos)
        return max(cursor, input, typing)
    }

    /// A new captured frame. `dirtyFraction` is the changed share of the frame.
    /// One black keyframe (capture lost: display sleep, lock), so the iPad
    /// shows what the Mac's own displays show instead of a stale desktop.
    func encodeBlackFrame(width: Int, height: Int) {
        // Every preset converts from BGRA; the CLI-only 4:2:0 8-bit path
        // feeds the encoder directly and is left alone.
        guard wantsBGRA, !invalidated.withLock({ $0 }) else { return }
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                                           kCVPixelBufferMetalCompatibilityKey: true]
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 0, CVPixelBufferGetDataSize(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        stateLock.withLock { pendingKeyframe = true }
        encode(buffer, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    func encode(_ source: CVPixelBuffer, presentationTime: CMTime, dirtyFraction: Double = 1, captureTime: CMTime = .invalid) {
        guard !invalidated.withLock({ $0 }) else { return }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let cursor = cursorInVideo ? CGEvent(source: nil)?.location ?? .zero : .zero
        // Read keyboard recency outside `stateLock` to avoid holding the lock across an IPC call.
        let sinceKey: Double = (still != nil && dirtyFraction <= Self.motionDirtyShare)
            ? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            : .infinity
        let (job, motionFrame, reason): (Job?, Bool, String) = stateLock.withLock {
            lastSource = source
            lastCaptureTime = captureTime
            frameGeneration &+= 1
            if cursorInVideo, cursor != lastCursor { lastCursor = cursor; lastCursorMove = now }
            let reason = still == nil ? "single-lane" : dirtyFraction > Self.motionDirtyShare ? "dirty"
                : activityReason(now, sinceKey: sinceKey) ?? "still"
            let isMotion = reason != "still"
            if isMotion {
                motionGeneration &+= 1
                if stillActive { switchLane(toStill: false) }
            }
            return (takeJob(), isMotion, reason)
        }
        stats.frame(dirty: dirtyFraction, motion: motionFrame, reason: reason)
        if let job { schedule(job, presentationTime: presentationTime) }
        if motionFrame { scheduleRefinement(step: 0) }
    }

    /// Keeps `invalidate` from tearing a session down under a running submission.
    private let submitLock = NSLock()

    private struct SendableBuffer: @unchecked Sendable {
        let buffer: CVPixelBuffer
    }

    private struct PreparedFrame: @unchecked Sendable {
        var job: Job
        let pixelBuffer: CVPixelBuffer
        let presentationTime: CMTime
        let sourceAgeAtSubmit: Double
        let convertStart: UInt64
        let converted: UInt64
    }

    /// Single-slot latest-wins handoff to `encodeQueue`: prevents unbounded queue buildup
    /// when GPU conversion (~1.5 ms) outpaces VideoToolbox encoding (e.g. 4:4:4 keyframes or 120 Hz),
    /// while allowing up to `maxInFlightEncode` frames in VideoToolbox concurrently so Apple Silicon's
    /// pipelined Media Engine sustains full 120 fps.
    private let encodeHandoffLock = NSLock()
    private var encodeRunning = false
    private var inFlightEncode = 0
    private var hevcEncodeSeq: UInt64 = 0
    /// Monotonic timestamp (CLOCK_UPTIME_RAW) of the previous submission on `encodeQueue`.
    /// Accessed exclusively on `encodeQueue` to distinguish continuous motion (< 25 ms gap)
    /// from idle/typing bursts (>= 25 ms gap) without extra locking.
    private var lastSubmitNanos: UInt64 = 0
    private var pendingEncode: PreparedFrame?

    private func enqueuePrepared(_ frame: PreparedFrame) {
        let shouldStart: Bool = encodeHandoffLock.withLock {
            if encodeRunning || inFlightEncode >= maxInFlightEncode {
                var next = frame
                if let replaced = pendingEncode {
                    next.job = next.job.forcing(replaced.job.force)
                    stats.coalesced()
                }
                pendingEncode = next
                return false
            }
            encodeRunning = true
            inFlightEncode += 1
            return true
        }
        guard shouldStart else { return }
        encodeQueue.async { [weak self] in self?.drainEncodes(frame) }
    }

    private func drainEncodes(_ first: PreparedFrame) {
        var current: PreparedFrame? = first
        while let item = current {
            encodePrepared(item.job, pixelBuffer: item.pixelBuffer, presentationTime: item.presentationTime,
                           sourceAgeAtSubmit: item.sourceAgeAtSubmit, convertStart: item.convertStart, converted: item.converted)
            current = encodeHandoffLock.withLock {
                if inFlightEncode < maxInFlightEncode, let next = pendingEncode {
                    pendingEncode = nil
                    inFlightEncode += 1
                    return next
                }
                encodeRunning = false
                return nil
            }
        }
    }

    private func releaseEncodeSlot() {
        let next: PreparedFrame? = encodeHandoffLock.withLock {
            inFlightEncode = max(0, inFlightEncode - 1)
            guard !encodeRunning, inFlightEncode < maxInFlightEncode, let pending = pendingEncode else { return nil }
            pendingEncode = nil
            encodeRunning = true
            inFlightEncode += 1
            return pending
        }
        if let next {
            encodeQueue.async { [weak self] in self?.drainEncodes(next) }
        }
    }

    /// Flushes Apple Silicon's HEVC lookahead buffer only when a burst goes idle
    /// and a frame is still held inside VideoToolbox. Continuous 60/120 Hz motion
    /// supersedes the sequence number before the timer fires, so it never stalls.
    private func scheduleIdleFlush(lane: Lane, sequence: UInt64) {
        repeatQueue.asyncAfter(deadline: .now() + idleFlushDelay) { [weak self] in
            guard let self, !self.invalidated.withLock({ $0 }) else { return }
            let stillPending = self.encodeHandoffLock.withLock {
                self.hevcEncodeSeq == sequence && self.inFlightEncode > 0
            }
            guard stillPending else { return }
            self.encodeQueue.async { [weak self] in
                guard let self, !self.invalidated.withLock({ $0 }) else { return }
                let shouldFlush = self.encodeHandoffLock.withLock {
                    self.hevcEncodeSeq == sequence && self.inFlightEncode > 0
                }
                guard shouldFlush else { return }
                self.submitLock.lock()
                defer { self.submitLock.unlock() }
                guard !self.invalidated.withLock({ $0 }) else { return }
                VTCompressionSessionCompleteFrames(lane.session, untilPresentationTimeStamp: .invalid)
            }
        }
    }

    private func submit(_ job: Job, presentationTime: CMTime) {
        guard !invalidated.withLock({ $0 }) else { return }
        let lane = job.lane
        let hostAtSubmit = CMClockGetTime(CMClockGetHostTimeClock())
        let sourceAgeAtSubmit = CMTimeGetSeconds(CMTimeSubtract(hostAtSubmit, job.captureTime))
        let convertStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if let gpu = lane.gpu, let pool = lane.pool {
            var destination: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(nil, pool, &destination) == kCVReturnSuccess, let destination {
                stateLock.withLock { inFlightGPU += 1 }
                let box = SendableBuffer(buffer: destination)
                let laneLabel = lane.label
                let enqueued = gpu.convertAsync(job.source, into: destination) { [weak self] succeeded in
                    guard let self else { return }
                    let converted = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                    self.stats.converted(nanos: converted &- convertStart)
                    self.releaseGPUSlot()
                    guard succeeded else {
                        Log.warn("\(laneLabel) async GPU conversion failed; frame dropped")
                        if job.force { self.stateLock.withLock { self.pendingKeyframe = true } }
                        return
                    }
                    self.enqueuePrepared(PreparedFrame(job: job, pixelBuffer: box.buffer, presentationTime: presentationTime,
                                                       sourceAgeAtSubmit: sourceAgeAtSubmit, convertStart: convertStart, converted: converted))
                }
                if enqueued { return }
                releaseGPUSlot()
            }
        }
        let prepared: CVPixelBuffer? = {
            submitLock.lock()
            defer { submitLock.unlock() }
            guard !invalidated.withLock({ $0 }) else { return nil }
            return lane.prepare(job.source)
        }()
        if invalidated.withLock({ $0 }) { return }
        let converted = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if lane.transfer != nil { stats.converted(nanos: converted &- convertStart) }
        guard let pixelBuffer = prepared else {
            Log.warn("\(lane.label) conversion failed; frame dropped")
            if job.force { stateLock.withLock { pendingKeyframe = true } }
            return
        }
        enqueuePrepared(PreparedFrame(job: job, pixelBuffer: pixelBuffer, presentationTime: presentationTime,
                                      sourceAgeAtSubmit: sourceAgeAtSubmit, convertStart: convertStart, converted: converted))
    }

    private func encodePrepared(_ job: Job, pixelBuffer: CVPixelBuffer, presentationTime: CMTime,
                                sourceAgeAtSubmit: Double, convertStart: UInt64, converted: UInt64) {
        let lane = job.lane
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let delta: UInt64? = lastSubmitNanos == 0 ? nil : (now &- lastSubmitNanos)
        let pipelineAsync = codec == .hevc && EncoderRateLimits.shouldPipelineHEVC(sinceLastSubmitNanos: delta)
        lastSubmitNanos = now
        let submittedOK: Bool = {
            submitLock.lock()
            defer { submitLock.unlock() }
            guard !invalidated.withLock({ $0 }), outputLock.withLock({ job.epoch == epoch }) else { return false }
            let frameEpoch = job.epoch
            let frameProperties = job.force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
            let kind: VideoCodecKind = codec == .hevc ? .hevc : .h264
            let onUnit = onUnit
            let outputLock = outputLock
            let stats = stats
            let submitted = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let label = lane.label
            let signposter = signposter
            let signpostID = signposter.makeSignpostID()
            let signpostState = signposter.beginInterval("encodeFrame", id: signpostID)
            let status = VTCompressionSessionEncodeFrame(
                lane.session, imageBuffer: pixelBuffer, presentationTimeStamp: presentationTime, duration: .invalid,
                frameProperties: frameProperties, infoFlagsOut: nil) { [weak self] status, _, sample in
                    defer { self?.releaseEncodeSlot() }
                    signposter.endInterval("encodeFrame", signpostState)
                    guard status == noErr, let sample else {
                        if status != noErr { Log.warn("encode failed: \(status)") }
                        return
                    }
                    do {
                        let frame = try SampleBuffers.annexBPayload(from: sample, codec: kind)
                        stats.encoded(label: label, nanos: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- submitted,
                                      bytes: frame.annexB.count)
                        outputLock.lock()
                        defer { outputLock.unlock() }
                        guard self?.epoch == frameEpoch else { return } // superseded lane
                        let sent = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                        if FrameSampling.isSampled(sent), sourceAgeAtSubmit.isFinite {
                            let toSendQueue = Double(sent &- convertStart) / 1e6
                            Log.info(String(format: "frame host %llu: capture->sendQueue %.3f ms; capture->convert %.3f; convert %.3f; convert->submit %.3f; encode+pack %.3f",
                                            sent, sourceAgeAtSubmit * 1000 + toSendQueue, sourceAgeAtSubmit * 1000,
                                            Double(converted &- convertStart) / 1e6,
                                            Double(submitted &- converted) / 1e6,
                                            Double(sent &- submitted) / 1e6))
                        }
                        onUnit(frame, sent)
                    } catch {
                        Log.warn("encoded sample not convertible: \(error)")
                    }
                }
            if status != noErr {
                Log.warn("encode submit failed: \(status)")
                if job.force { requestKeyframe() }
                return false
            }
            // Adaptive Motion Pipelining: for isolated/low-FPS frames (typing, clicks, idle
            // updates with >= 25 ms gap), flush immediately for ~9.6 ms latency. During
            // continuous 60/120 Hz motion (< 25 ms gap), skip the sync flush so Apple Silicon's
            // Media Engine pipelines up to 3 frames concurrently (sustaining 60 fps 4:4:4 10-bit
            // @ 200 Mb/s and 120 fps 4:2:0 10-bit).
            if codec == .hevc && !pipelineAsync {
                VTCompressionSessionCompleteFrames(lane.session, untilPresentationTimeStamp: presentationTime)
            }
            return true
        }()
        if !submittedOK {
            releaseEncodeSlot()
            return
        }
        if pipelineAsync {
            let seq = encodeHandoffLock.withLock { () -> UInt64 in
                hevcEncodeSeq &+= 1
                return hevcEncodeSeq
            }
            scheduleIdleFlush(lane: lane, sequence: seq)
        }
    }

    /// Idle refinement (BUG-034): ScreenCaptureKit stops delivering frames when
    /// the screen is still, so the last frame of an animation would stay at the
    /// quality the rate controller gave it mid-motion. Re-encode the still frame
    /// a few times so it converges to full quality. In hybrid mode the first
    /// refinement switches to the 4:4:4 lane with a keyframe.
    /// First step 0.18 s: safely above 10 fps (100 ms) animation gaps so lanes do not
    /// flap, while snapping still text to 4:4:4 10-bit nearly 3x faster than 0.5 s.
    private static let refinementDelays: [Double] = [0.18, 0.45, 0.9]

    private func scheduleRefinement(step: Int) {
        guard step < Self.refinementDelays.count else { return }
        let generation = stateLock.withLock { motionGeneration }
        repeatQueue.asyncAfter(deadline: .now() + Self.refinementDelays[step]) { [weak self] in
            guard let self else { return }
            enum Next { case none, wait(Double), submit(Job) }
            let next: Next = self.stateLock.withLock {
                guard self.motionGeneration == generation else { return .none }
                // Still typing or moving the cursor: stay on the fast lane and
                // look again when that activity window has passed.
                let remaining = self.activityRemaining(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
                if remaining > 0, self.still != nil { return .wait(Double(remaining) / 1e9 + 0.02) }
                if self.still != nil, !self.stillActive { self.switchLane(toStill: true) }
                return self.takeJob().map { .submit($0) } ?? .none
            }
            let job: Job
            switch next {
            case .none: return // the screen changed again: that frame schedules its own
            case .wait(let delay):
                self.repeatQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.stateLock.withLock({ self.motionGeneration == generation }) else { return }
                    self.scheduleRefinement(step: step)
                }
                return
            case .submit(let ready): job = ready
            }
            self.schedule(job, presentationTime: CMClockGetTime(CMClockGetHostTimeClock()))
            self.scheduleRefinement(step: step + 1)
        }
    }

    func invalidate() {
        let first = invalidated.withLock { value -> Bool in defer { value = true }; return !value }
        guard first else { return }
        submitLock.lock()
        defer { submitLock.unlock() }
        motion.invalidate()
        still?.invalidate()
        stateLock.withLock {
            lastSource = nil
            waitingSubmit = nil
            heldForBacklog = nil
        }
        encodeHandoffLock.withLock {
            pendingEncode = nil
        }
    }
}

/// Per-lane encode latency (submit -> output), frame sizes, lane switches and
/// the dirty-share distribution, logged every 5 s (hybrid diagnostics).
private final class LaneStats: @unchecked Sendable {
    private let lock = NSLock()
    private var latencies: [String: [Double]] = [:]
    private var bytes: [String: Int] = [:]
    private var dirty: [Double] = []
    private var motionFrames = 0
    private var reasons: [String: Int] = [:]
    private var switches = 0
    private var windowStart = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    private var lastEncodedNanos: UInt64 = 0
    private var cachedSummary: (fps: Double, encodeP50Ms: Double) = (0, 0)

    func currentSummary() -> (fps: Double, encodeP50Ms: Double) {
        lock.withLock {
            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            if lastEncodedNanos == 0 || now &- lastEncodedNanos > 2_000_000_000 {
                return (0, cachedSummary.encodeP50Ms)
            }
            let all = latencies.values.flatMap { $0 }
            if all.count >= 5 {
                let elapsed = max(Double(now &- windowStart) / 1e9, 0.1)
                let sorted = all.sorted()
                return (Double(all.count) / elapsed, sorted[sorted.count / 2])
            }
            return cachedSummary
        }
    }

    func frame(dirty share: Double, motion: Bool, reason: String) {
        lock.withLock {
            dirty.append(share)
            reasons[reason, default: 0] += 1
            if motion { motionFrames += 1 }
        }
        flushIfDue()
    }

    private var conversions: [Double] = []
    func converted(nanos: UInt64) { lock.withLock { conversions.append(Double(nanos) / 1e6) } }

    func laneSwitch() { lock.withLock { switches += 1 } } // caller may hold stateLock; this lock is a leaf

    /// A waiting frame replaced by a newer one before it was encoded.
    private var replaced = 0
    func coalesced() { lock.withLock { replaced += 1 } } // leaf lock, like laneSwitch

    func encoded(label: String, nanos: UInt64, bytes count: Int) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lock.withLock {
            lastEncodedNanos = now
            latencies[label, default: []].append(Double(nanos) / 1e6)
            bytes[label, default: 0] += count
        }
    }

    private func flushIfDue() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let snapshot: (latencies: [String: [Double]], bytes: [String: Int], dirty: [Double],
                       conversions: [Double], motionFrames: Int, switches: Int,
                       reasons: [String: Int], replaced: Int, elapsedSec: Double)? = lock.withLock {
            let elapsedNanos = now &- windowStart
            guard elapsedNanos >= 5_000_000_000 else { return nil }
            let elapsedSec = max(Double(elapsedNanos) / 1e9, 0.1)
            windowStart = now
            let snap = (latencies, bytes, dirty, conversions, motionFrames, switches, reasons, replaced, elapsedSec)
            latencies = [:]; bytes = [:]; dirty = []; conversions = []
            motionFrames = 0; switches = 0; reasons = [:]; replaced = 0
            return snap
        }
        guard let s = snapshot else { return }
        let allLatencies = s.latencies.values.flatMap { $0 }.sorted()
        if !allLatencies.isEmpty {
            let fps = Double(allLatencies.count) / s.elapsedSec
            let p50 = allLatencies[allLatencies.count / 2]
            lock.withLock { cachedSummary = (fps, p50) }
        }
        var parts: [String] = []
        for (label, values) in s.latencies.sorted(by: { $0.key < $1.key }) where !values.isEmpty {
            let sorted = values.sorted()
            let p95 = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
            let p99 = sorted[min(sorted.count - 1, sorted.count * 99 / 100)]
            parts.append(String(format: "%@ %d frames, encode p50 %.1f p95 %.1f p99 %.1f max %.1f ms, avg %d KB", label,
                                sorted.count, sorted[sorted.count / 2], p95, p99, sorted.last!,
                                (s.bytes[label] ?? 0) / sorted.count / 1024))
        }
        let d = s.dirty.sorted()
        let dirtyText = d.isEmpty ? "-" : String(format: "dirty p50 %.4f p90 %.4f", d[d.count / 2], d[Int(Double(d.count) * 0.9)])
        if !s.conversions.isEmpty {
            let c = s.conversions.sorted()
            parts.append(String(format: "convert p50 %.2f p95 %.2f ms", c[c.count / 2], c[min(c.count - 1, c.count * 95 / 100)]))
        }
        let line = "lanes: \(parts.joined(separator: "; ")); motion frames \(s.motionFrames)/\(d.count) (\(s.reasons.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))), switches \(s.switches), replaced before encode \(s.replaced), \(dirtyText)"
        Log.info(line)
    }
}
