import AppKit
import AVFoundation
import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation
import VideoToolbox
import WDVideo

/// Receives H.264 Annex-B camera frames from the iPad, decodes them with
/// VideoToolbox to IOSurface-backed 1920x1080 BGRA pixel buffers, and pushes
/// them directly into WiredDisplay Camera's native CoreMediaIO sink stream.
final class CameraBridge: @unchecked Sendable {
    enum Availability: Equatable, Sendable {
        case ready(deviceName: String)
        case notInstalled
    }

    struct Status: Equatable, Sendable {
        var availability: Availability
        var active: Bool
        var fps: Int
        var lastError: String?
    }

    static let wiredDisplayDeviceUID = "57444341-4D45-5241-0000-000000000001"
    static let targetWidth = 1920
    static let targetHeight = 1080

    var onNeedKeyframe: (@Sendable () -> Void)?
    var onStatusChange: (@Sendable (Status) -> Void)?

    private let queue = DispatchQueue(label: "dev.wireddisplay.camera-bridge", qos: .userInteractive)
    private let stateLock = NSLock()
    private var cachedStatus = Status(availability: .notInstalled, active: false, fps: 0, lastError: nil)
    private var pendingFrames = 0
    /// After a frame is dropped before decoding, only a keyframe may be decoded next
    /// (CAM-AUDIT-004). Guarded by `stateLock`.
    private var gate = ReferenceChainGate()
    /// Caps the transfer pool so a consumer that holds buffers cannot grow it (CAM-AUDIT-007).
    static let maxPooledBuffers = 8
    /// Holds this bridge's identity on its own `queue`, so `stop()` can tell it is already there.
    /// Test only (`--test-camera-drop N`): treat every Nth delta frame as congested.
    nonisolated(unsafe) static var testDropEvery = 0
    private var testDeltaCount = 0
    private var testDropStart: TimeInterval?
    private var testGated = 0
    private static let queueKey = DispatchSpecificKey<ObjectIdentifier>()

    // Accessed only on `queue`.
    private var deviceID: CMIODeviceID = 0
    private var sinkStreamID: CMIOStreamID = 0
    private var sinkQueue: CMSimpleQueue?
    private var sinkStarted = false
    private var activeDeviceName = "WiredDisplay Camera"

    private var formatDescription: CMVideoFormatDescription?
    private var parameterSets: [[UInt8]] = []
    private var decoder: VTDecompressionSession?
    private var transferSession: VTPixelTransferSession?
    private var outputPool: CVPixelBufferPool?
    private var outputFormat: CMVideoFormatDescription?

    private var lastKeyframeRequestAt: TimeInterval = 0
    private var framesInWindow = 0
    private var windowStart: TimeInterval = 0
    private var currentFPS = 0
    private var enqueuedFrames: UInt64 = 0
    private var lastError: String?

    private var deviceListenerBlock: CMIOObjectPropertyListenerBlock?
    private var discoverySession: AVCaptureDevice.DiscoverySession?
    private var devicesObservation: NSKeyValueObservation?
    private var avConnectObserver: NSObjectProtocol?
    private var avDisconnectObserver: NSObjectProtocol?

    /// The CoreMediaIO probe runs on `queue`, never on the main thread (audit 2026-11-29 #10).
    init() {
        queue.setSpecific(key: Self.queueKey, value: ObjectIdentifier(self))
        installHotplugListeners()
        refreshAvailability()
    }

    deinit {
        removeHotplugListeners()
        stop()
    }

    /// Subscribes to CoreMediaIO & AVFoundation device-change notifications so activating,
    /// toggling, or upgrading WiredDisplay Camera in System Settings updates availability
    /// live without restarting WiredDisplayHost.
    private func installHotplugListeners() {
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.refreshAvailability()
        }
        if CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, queue, block) == noErr {
            deviceListenerBlock = block
        }
        // Holding an AVCaptureDevice.DiscoverySession keeps AVFoundation/CMIODALExtensionSession
        // subscribed to live CMIOExtension arrivals (the same mechanism FaceTime/Chrome/WhatsApp use)
        // without requesting camera capture permission.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let session = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.external],
                mediaType: .video,
                position: .unspecified
            )
            self.discoverySession = session
            self.devicesObservation = session.observe(\.devices, options: [.new]) { [weak self] _, _ in
                self?.refreshAvailability()
            }
        }
        avConnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refreshAvailability()
        }
        avDisconnectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refreshAvailability()
        }
    }

    private func removeHotplugListeners() {
        devicesObservation?.invalidate()
        devicesObservation = nil
        discoverySession = nil
        if let block = deviceListenerBlock {
            var addr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            _ = CMIOObjectRemovePropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &addr, queue, block)
            deviceListenerBlock = nil
        }
        if let obs = avConnectObserver {
            NotificationCenter.default.removeObserver(obs)
            avConnectObserver = nil
        }
        if let obs = avDisconnectObserver {
            NotificationCenter.default.removeObserver(obs)
            avDisconnectObserver = nil
        }
    }

    var status: Status {
        stateLock.withLock { cachedStatus }
    }

    func refreshAvailability(completion: (@Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else {
                completion?()
                return
            }
            let avail = Self.probeAvailability()
            var changed = false
            let snapshot: Status = self.stateLock.withLock {
                if self.cachedStatus.availability != avail {
                    self.cachedStatus.availability = avail
                    changed = true
                }
                return self.cachedStatus
            }
            if changed {
                if avail == .notInstalled {
                    CameraExtensionManager.shared.querySystemStatus()
                }
                self.onStatusChange?(snapshot)
            }
            completion?()
        }
    }

    /// Starts the CoreMediaIO sink stream so decoded frames can be enqueued.
    func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    /// Stops the sink stream and tears down the decoder.
    func stop() {
        // Run inline when already on `queue` so a call from a status callback cannot deadlock (CAM-AUDIT-002).
        if DispatchQueue.getSpecific(key: Self.queueKey) == ObjectIdentifier(self) {
            stopOnQueue(clearError: true)
        } else {
            queue.sync { stopOnQueue(clearError: true) }
        }
    }

    /// Feeds an H.264 Annex-B access unit from the iPad `.camera` stream.
    func decodeAndPush(payload: [UInt8], isKeyframe: Bool, timestampNanos: UInt64) {
        let decision: ReferenceChainGate.Decision? = stateLock.withLock {
            guard cachedStatus.active else { return nil }
            let limit = isKeyframe ? 6 : 2
            var injected = false
            if Self.testDropEvery > 0, !isKeyframe {
                testDeltaCount += 1
                injected = testDeltaCount % Self.testDropEvery == 0
            }
            let wasWaiting = gate.awaitingKeyframe
            let decision = gate.admit(isKeyframe: isKeyframe, congested: pendingFrames >= limit || injected)
            if decision == .pass { pendingFrames += 1 }
            if Self.testDropEvery > 0 {
                let now = ProcessInfo.processInfo.systemUptime
                if !wasWaiting && gate.awaitingKeyframe { testDropStart = now; testGated = 0 }
                if decision != .pass { testGated += 1 }
                if wasWaiting && decision == .pass, let start = testDropStart {
                    Log.info(String(format: "camera test: recovered with a keyframe %.0f ms after the drop (%d frames held back)",
                                    (now - start) * 1000, testGated))
                    testDropStart = nil
                }
            }
            return decision
        }
        guard let decision else { return }
        guard decision == .pass else {
            queue.async { [weak self] in self?.requestKeyframeThrottled() }
            return
        }
        let c5Nanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        queue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.withLock { self.pendingFrames = max(0, self.pendingFrames - 1) }
            }
            self.decodeOnQueue(payload: payload, isKeyframe: isKeyframe, timestampNanos: timestampNanos, c5Nanos: c5Nanos)
        }
    }

    // MARK: - CoreMediaIO discovery

    static func probeAvailability() -> Availability {
        if let found = findCameraSink() {
            return .ready(deviceName: found.name)
        }
        return .notInstalled
    }

    private static func findCameraSink() -> (device: CMIODeviceID, sink: CMIOStreamID, name: String)? {
        if let native = findSink(forUID: wiredDisplayDeviceUID) {
            return (native.device, native.sink, "WiredDisplay Camera")
        }
        return nil
    }

    private static func findSink(forUID targetUID: String) -> (device: CMIODeviceID, sink: CMIOStreamID)? {
        let sysObj = CMIOObjectID(kCMIOObjectSystemObject)
        let devSize = propertyDataSize(sysObj, CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        guard devSize > 0 else { return nil }
        let devCount = Int(devSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: devCount)
        var addr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(sysObj, &addr, 0, nil, devSize, &used, &devices) == noErr else {
            return nil
        }

        for dev in devices {
            let uid = stringProperty(dev, CMIOObjectPropertySelector(kCMIODevicePropertyDeviceUID))
            guard uid == targetUID else { continue }

            let streamSize = propertyDataSize(dev, CMIOObjectPropertySelector(kCMIODevicePropertyStreams))
            guard streamSize > 0 else { continue }
            let streamCount = Int(streamSize) / MemoryLayout<CMIOStreamID>.size
            var streams = [CMIOStreamID](repeating: 0, count: streamCount)
            var sAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyStreams),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
            )
            guard CMIOObjectGetPropertyData(dev, &sAddr, 0, nil, streamSize, &used, &streams) == noErr else {
                continue
            }
            for stream in streams {
                var dirAddr = CMIOObjectPropertyAddress(
                    mSelector: CMIOObjectPropertySelector(kCMIOStreamPropertyDirection),
                    mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                    mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
                )
                var dir: UInt32 = 99
                var dirUsed: UInt32 = 0
                if CMIOObjectGetPropertyData(stream, &dirAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &dirUsed, &dir) == noErr,
                   dir == 0 {
                    return (dev, stream)
                }
            }
        }
        return nil
    }

    private static func propertyDataSize(_ obj: CMIOObjectID, _ selector: CMIOObjectPropertySelector) -> UInt32 {
        var addr = CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var size: UInt32 = 0
        return CMIOObjectGetPropertyDataSize(obj, &addr, 0, nil, &size) == noErr ? size : 0
    }

    private static func stringProperty(_ obj: CMIOObjectID, _ selector: CMIOObjectPropertySelector) -> String? {
        var addr = CMIOObjectPropertyAddress(
            mSelector: selector,
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        let size = UInt32(MemoryLayout<CFString?>.size)
        var used: UInt32 = 0
        var cfStr: Unmanaged<CFString>?
        guard CMIOObjectGetPropertyData(obj, &addr, 0, nil, size, &used, &cfStr) == noErr,
              let value = cfStr?.takeRetainedValue() else {
            return nil
        }
        return value as String
    }

    // MARK: - Sink lifecycle (on `queue`)

    private func startOnQueue() {
        if sinkStarted { return }
        lastError = nil
        guard let found = Self.findCameraSink() else {
            lastError = "WiredDisplay Camera extension is not installed yet."
            publishStatus(availability: .notInstalled)
            return
        }

        var unmanagedQueue: Unmanaged<CMSimpleQueue>?
        let qStatus = CMIOStreamCopyBufferQueue(found.sink, { _, _, _ in }, nil, &unmanagedQueue)
        guard qStatus == noErr, let q = unmanagedQueue?.takeRetainedValue() else {
            lastError = "Could not open \(found.name) sink queue (\(qStatus))."
            Log.error("camera: CMIOStreamCopyBufferQueue failed (\(qStatus))")
            publishStatus(availability: .ready(deviceName: found.name))
            return
        }

        let startStatus = CMIODeviceStartStream(found.device, found.sink)
        guard startStatus == noErr else {
            lastError = "\(found.name) rejected sink stream (\(startStatus))."
            Log.error("camera: CMIODeviceStartStream failed (\(startStatus))")
            publishStatus(availability: .ready(deviceName: found.name))
            return
        }

        deviceID = found.device
        sinkStreamID = found.sink
        sinkQueue = q
        sinkStarted = true
        activeDeviceName = found.name
        framesInWindow = 0
        enqueuedFrames = 0
        windowStart = ProcessInfo.processInfo.systemUptime
        currentFPS = 0
        Log.info("camera: started \(found.name) sink (device=\(found.device), stream=\(found.sink))")
        publishStatus(availability: .ready(deviceName: found.name))
        lastKeyframeRequestAt = 0 // a fresh start always asks, whatever a drop asked just before
        requestKeyframeThrottled()
    }

    private func stopOnQueue(clearError: Bool) {
        if sinkStarted {
            let status = CMIODeviceStopStream(deviceID, sinkStreamID)
            if status != noErr {
                Log.info("camera: CMIODeviceStopStream returned \(status)")
            }
            Log.info("camera: stopped \(activeDeviceName) sink")
        }
        sinkStarted = false
        sinkQueue = nil
        deviceID = 0
        sinkStreamID = 0
        teardownDecoder()
        framesInWindow = 0
        currentFPS = 0
        if clearError { lastError = nil }
        publishStatus(availability: Self.probeAvailability())
        // After `active` is false, so a frame arriving during stop cannot re-arm the gate.
        stateLock.withLock { gate.reset() }
    }

    private func teardownDecoder() {
        if let decoder {
            VTDecompressionSessionInvalidate(decoder)
        }
        decoder = nil
        formatDescription = nil
        parameterSets = []
        if let transferSession {
            VTPixelTransferSessionInvalidate(transferSession)
        }
        transferSession = nil
        outputPool = nil
        outputFormat = nil
    }

    // MARK: - Decode & push (on `queue`)

    private func decodeOnQueue(payload: [UInt8], isKeyframe: Bool, timestampNanos: UInt64, c5Nanos: UInt64) {
        // Never auto-start from trailing in-flight frames after stop() (BUG-CAM-1).
        guard sinkStarted else { return }
        let c6Nanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)

        let parsed = SampleBuffers.scanAnnexB(payload, codec: .h264)
        if parsed.isKeyframe && !parsed.parameterSets.isEmpty {
            if parsed.parameterSets != parameterSets || decoder == nil {
                do {
                    let fmt = try SampleBuffers.formatDescription(codec: .h264, parameterSets: parsed.parameterSets)
                    try buildDecoder(format: fmt)
                    parameterSets = parsed.parameterSets
                    formatDescription = fmt
                } catch {
                    Log.error("camera: failed to create H.264 decoder: \(error)")
                    requestKeyframeThrottled()
                    return
                }
            }
        }

        guard let decoder, let formatDescription else {
            requestKeyframeThrottled()
            return
        }

        let pts = CMTime(value: Int64(bitPattern: timestampNanos), timescale: 1_000_000_000)
        let encodedSample: CMSampleBuffer
        do {
            encodedSample = try SampleBuffers.sampleBuffer(
                fromAnnexB: payload, parsed: parsed, format: formatDescription,
                presentationTime: pts, displayImmediately: true
            )
        } catch {
            if isKeyframe { requestKeyframeThrottled() }
            return
        }

        // Keep this decode synchronous (no `_EnableAsynchronousDecompression`): the handler
        // then runs before this returns, so `pushPixelBuffer` stays on `queue` (audit 2026-11-29 #7).
        let status = VTDecompressionSessionDecodeFrame(
            decoder,
            sampleBuffer: encodedSample,
            flags: [],
            infoFlagsOut: nil
        ) { [weak self] decodeStatus, _, imageBuffer, _, _ in
            guard let self else { return }
            guard decodeStatus == noErr, let pb = imageBuffer else {
                Log.error("camera: decode callback failed (\(decodeStatus))")
                self.requestKeyframeThrottled()
                return
            }
            let c7Nanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            self.pushPixelBuffer(pb, c5Nanos: c5Nanos, c6Nanos: c6Nanos, c7Nanos: c7Nanos)
        }
        if status != noErr {
            Log.error("camera: decode failed (\(status))")
            requestKeyframeThrottled()
        }
    }

    private func buildDecoder(format: CMVideoFormatDescription) throws {
        if let old = decoder {
            VTDecompressionSessionInvalidate(old)
            decoder = nil
        }
        outputFormat = nil
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: format,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        guard status == noErr, let session else {
            throw SampleBuffers.Error.coreMedia("VTDecompressionSessionCreate", status)
        }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        decoder = session
    }

    private func ensureTransferPipeline() -> Bool {
        if transferSession == nil {
            var session: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
                  let session else { return false }
            VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox)
            transferSession = session
        }
        if outputPool == nil {
            let poolAttrs: [CFString: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey: 4,
            ]
            let bufAttrs: [CFString: Any] = [
                kCVPixelBufferWidthKey: Self.targetWidth,
                kCVPixelBufferHeightKey: Self.targetHeight,
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
            ]
            var pool: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufAttrs as CFDictionary, &pool) == kCVReturnSuccess,
                  let pool else { return false }
            outputPool = pool
        }
        return true
    }

    private func pushPixelBuffer(_ source: CVPixelBuffer, c5Nanos: UInt64, c6Nanos: UInt64, c7Nanos: UInt64) {
        guard sinkStarted, let sinkQueue else { return }

        // Drop cleanly if the consumer queue is already full (avoids memory growth when idle).
        let capacity = CMSimpleQueueGetCapacity(sinkQueue)
        if capacity > 0 && CMSimpleQueueGetCount(sinkQueue) >= capacity {
            return
        }

        let target: CVPixelBuffer
        let w = CVPixelBufferGetWidth(source)
        let h = CVPixelBufferGetHeight(source)
        let pf = CVPixelBufferGetPixelFormatType(source)
        if w == Self.targetWidth && h == Self.targetHeight && pf == kCVPixelFormatType_32BGRA && CVPixelBufferGetIOSurface(source) != nil {
            target = source
        } else {
            guard ensureTransferPipeline(), let pool = outputPool, let transfer = transferSession else { return }
            var pooled: CVPixelBuffer?
            let aux = [kCVPixelBufferPoolAllocationThresholdKey: Self.maxPooledBuffers] as CFDictionary
            // kCVReturnWouldExceedAllocationThreshold: the consumer still holds every buffer; drop this frame.
            guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool, aux, &pooled) == kCVReturnSuccess,
                  let dst = pooled else { return }
            guard VTPixelTransferSessionTransferImage(transfer, from: source, to: dst) == noErr else { return }
            target = dst
        }

        if outputFormat == nil {
            var fmt: CMVideoFormatDescription?
            guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: target, formatDescriptionOut: &fmt) == noErr,
                  let fmt else { return }
            outputFormat = fmt
        }
        guard let fmt = outputFormat else { return }

        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: target,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        )
        guard sbStatus == noErr, let sample else { return }

        let retained = Unmanaged.passRetained(sample).toOpaque()
        let enqStatus = CMSimpleQueueEnqueue(sinkQueue, element: retained)
        if enqStatus != noErr {
            // Queue did not accept ownership; release our retained reference.
            Unmanaged<CMSampleBuffer>.fromOpaque(retained).release()
            return
        }

        let c9Nanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        enqueuedFrames &+= 1
        if enqueuedFrames == 1 || enqueuedFrames % 150 == 0 {
            let totalMs = Double(c9Nanos &- c5Nanos) / 1e6
            let queueMs = Double(c6Nanos &- c5Nanos) / 1e6
            let decodeMs = Double(c7Nanos &- c6Nanos) / 1e6
            let pubMs = Double(c9Nanos &- c7Nanos) / 1e6
            Log.info(String(format: "camera host C5->C9: %.2f ms (queue %.2f, decode %.2f, transfer+enq %.2f), %d fps (#%llu)",
                            totalMs, queueMs, decodeMs, pubMs, currentFPS, enqueuedFrames))
        }

        framesInWindow += 1
        let uptime = ProcessInfo.processInfo.systemUptime
        let elapsed = uptime - windowStart
        if elapsed >= 1.0 {
            let measured = Int((Double(framesInWindow) / elapsed).rounded())
            framesInWindow = 0
            windowStart = uptime
            if measured != currentFPS {
                currentFPS = measured
                publishStatus(availability: .ready(deviceName: activeDeviceName))
            }
        }
    }

    private func requestKeyframeThrottled() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastKeyframeRequestAt >= 1.0 else { return }
        lastKeyframeRequestAt = now
        onNeedKeyframe?()
    }

    private func publishStatus(availability: Availability) {
        let snapshot = Status(availability: availability, active: sinkStarted, fps: currentFPS, lastError: lastError)
        let changed: Bool = stateLock.withLock {
            if cachedStatus == snapshot { return false }
            cachedStatus = snapshot
            return true
        }
        if changed { onStatusChange?(snapshot) }
    }
}
