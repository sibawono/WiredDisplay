import CoreGraphics
import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation
import os.log

private let log = OSLog(subsystem: "app.wireddisplay.host.camera", category: "CMIOExtension")

private enum CameraIDs {
    static let deviceUUID = UUID(uuidString: "57444341-4D45-5241-0000-000000000001")!
    static let sourceStreamUUID = UUID(uuidString: "57444341-4D45-5241-0000-000000000002")!
    static let sinkStreamUUID = UUID(uuidString: "57444341-4D45-5241-0000-000000000003")!
    static let width = 1920
    static let height = 1080
    static let frameRate: Int32 = 30
}

// MARK: - Provider Source

final class WiredDisplayCameraProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: WiredDisplayCameraDeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = WiredDisplayCameraDeviceSource(localizedName: "WiredDisplay Camera")
        do {
            try provider.addDevice(deviceSource.device)
            os_log(.info, log: log, "WiredDisplay Camera device registered")
        } catch {
            fatalError("Failed to register WiredDisplay Camera device: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.providerManufacturer]
    }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let props = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) {
            props.manufacturer = "WiredDisplay"
        }
        return props
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}

    func connect(to client: CMIOExtensionClient) throws {
        os_log(.debug, log: log, "Client connected: %{public}@", client.signingID ?? "unknown")
    }

    func disconnect(from client: CMIOExtensionClient) {
        deviceSource.handleClientDisconnect(client)
    }
}

// MARK: - Device Source

final class WiredDisplayCameraDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var sourceStreamSource: WiredDisplaySourceStreamSource!
    private var sinkStreamSource: WiredDisplaySinkStreamSource!

    private let streamQueue = DispatchQueue(label: "app.wireddisplay.host.camera.stream", qos: .userInteractive)
    private let videoFormatDescription: CMFormatDescription
    private let streamFormat: CMIOExtensionStreamFormat

    private var placeholderTimer: DispatchSourceTimer?
    private var placeholderBuffer: CVPixelBuffer?
    private var sourceClientCount = 0
    private var sinkClient: CMIOExtensionClient?
    private var sinkConsuming = false
    private var lastLiveFrameNanos: UInt64 = 0

    init(localizedName: String) {
        var fmtDesc: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCVPixelFormatType_32BGRA,
            width: Int32(CameraIDs.width),
            height: Int32(CameraIDs.height),
            extensions: nil,
            formatDescriptionOut: &fmtDesc
        )
        guard status == noErr, let desc = fmtDesc else {
            fatalError("Failed to create CMVideoFormatDescription: \(status)")
        }
        self.videoFormatDescription = desc
        self.streamFormat = CMIOExtensionStreamFormat(
            formatDescription: desc,
            maxFrameDuration: CMTime(value: 1, timescale: CameraIDs.frameRate),
            minFrameDuration: CMTime(value: 1, timescale: CameraIDs.frameRate),
            validFrameDurations: nil
        )

        super.init()

        device = CMIOExtensionDevice(
            localizedName: localizedName,
            deviceID: CameraIDs.deviceUUID,
            legacyDeviceID: CameraIDs.deviceUUID.uuidString,
            source: self
        )

        sourceStreamSource = WiredDisplaySourceStreamSource(
            localizedName: "WiredDisplay Camera Output",
            streamID: CameraIDs.sourceStreamUUID,
            streamFormat: streamFormat,
            device: self
        )
        sinkStreamSource = WiredDisplaySinkStreamSource(
            localizedName: "WiredDisplay Camera Input",
            streamID: CameraIDs.sinkStreamUUID,
            streamFormat: streamFormat,
            device: self
        )

        do {
            try device.addStream(sourceStreamSource.stream)
            try device.addStream(sinkStreamSource.stream)
        } catch {
            fatalError("Failed to add camera streams: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let props = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            props.transportType = Int(0x76697274) // kIOAudioDeviceTransportTypeVirtual ('virt')
        }
        if properties.contains(.deviceModel) {
            props.model = "WiredDisplay Virtual Camera"
        }
        return props
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    // MARK: Source lifecycle

    func startSourceStreaming() {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.sourceClientCount += 1
            if self.sourceClientCount == 1 {
                self.startPlaceholderTimerLocked()
            }
        }
    }

    func stopSourceStreaming() {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.sourceClientCount = max(0, self.sourceClientCount - 1)
            if self.sourceClientCount == 0 {
                self.stopPlaceholderTimerLocked()
            }
        }
    }

    // MARK: Sink lifecycle

    func startSinkStreaming(client: CMIOExtensionClient) {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.sinkClient = client
            if !self.sinkConsuming {
                self.sinkConsuming = true
                self.consumeNextSinkBufferLocked()
            }
        }
    }

    func stopSinkStreaming() {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.sinkClient = nil
            self.sinkConsuming = false
            self.lastLiveFrameNanos = 0
        }
    }

    func handleClientDisconnect(_ client: CMIOExtensionClient) {
        streamQueue.async { [weak self] in
            guard let self else { return }
            if self.sinkClient == client {
                self.sinkClient = nil
                self.sinkConsuming = false
                self.lastLiveFrameNanos = 0
            }
        }
    }

    private func consumeNextSinkBufferLocked() {
        guard sinkConsuming, let client = sinkClient else { return }
        sinkStreamSource.stream.consumeSampleBuffer(from: client) { [weak self] sampleBuffer, _, _, _, error in
            guard let self else { return }
            self.streamQueue.async {
                if let error {
                    os_log(.debug, log: log, "Sink consume ended: %{public}@", error.localizedDescription)
                    // Retry briefly if still active; stop if client disconnected.
                    if self.sinkConsuming, self.sinkClient != nil {
                        self.streamQueue.asyncAfter(deadline: .now() + 0.05) { [weak weakSelf = self] in
                            weakSelf?.consumeNextSinkBufferLocked()
                        }
                    }
                    return
                }
                if let sb = sampleBuffer {
                    let nowNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
                    self.lastLiveFrameNanos = nowNanos
                    self.sourceStreamSource.stream.send(
                        sb,
                        discontinuity: [],
                        hostTimeInNanoseconds: nowNanos
                    )
                }
                if self.sinkConsuming, self.sinkClient != nil {
                    self.consumeNextSinkBufferLocked()
                }
            }
        }
    }

    // MARK: Idle placeholder (keeps video-call apps responsive before iPad camera starts)

    private func startPlaceholderTimerLocked() {
        guard placeholderTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: streamQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(500), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in
            self?.emitPlaceholderIfIdleLocked()
        }
        placeholderTimer = timer
        timer.resume()
    }

    private func stopPlaceholderTimerLocked() {
        placeholderTimer?.cancel()
        placeholderTimer = nil
    }

    private func emitPlaceholderIfIdleLocked() {
        let nowNanos = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        // Yield immediately while live iPad frames are arriving.
        if lastLiveFrameNanos > 0, nowNanos - lastLiveFrameNanos < 1_000_000_000 {
            return
        }
        guard let pb = makePlaceholderBufferLocked() else { return }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 2),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sb: CMSampleBuffer?
        let status = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pb,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: videoFormatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sb
        )
        if status == noErr, let sb {
            sourceStreamSource.stream.send(sb, discontinuity: [], hostTimeInNanoseconds: nowNanos)
        }
    }

    private func makePlaceholderBufferLocked() -> CVPixelBuffer? {
        if let existing = placeholderBuffer { return existing }
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            CameraIDs.width,
            CameraIDs.height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pb
        ) == kCVReturnSuccess, let buffer = pb else {
            return nil
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
            if let ctx = CGContext(
                data: base,
                width: CameraIDs.width,
                height: CameraIDs.height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) {
                ctx.setFillColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
                ctx.fill(CGRect(x: 0, y: 0, width: CameraIDs.width, height: CameraIDs.height))
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        placeholderBuffer = buffer
        return buffer
    }
}

// MARK: - Source Stream (to Zoom, Meet, FaceTime, etc.)

final class WiredDisplaySourceStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    let formats: [CMIOExtensionStreamFormat]
    private unowned let device: WiredDisplayCameraDeviceSource
    private var activeFormatIndex = 0

    init(localizedName: String, streamID: UUID, streamFormat: CMIOExtensionStreamFormat, device: WiredDisplayCameraDeviceSource) {
        self.formats = [streamFormat]
        self.device = device
        super.init()
        stream = CMIOExtensionStream(
            localizedName: localizedName,
            streamID: streamID,
            direction: .source,
            clockType: .hostTime,
            source: self
        )
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            props.activeFormatIndex = activeFormatIndex
        }
        if properties.contains(.streamFrameDuration) {
            props.frameDuration = CMTime(value: 1, timescale: CameraIDs.frameRate)
        }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let idx = streamProperties.activeFormatIndex, idx >= 0, idx < formats.count {
            activeFormatIndex = idx
        }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }

    func startStream() throws {
        device.startSourceStreaming()
    }

    func stopStream() throws {
        device.stopSourceStreaming()
    }
}

// MARK: - Sink Stream (from WiredDisplayHost CameraBridge)

final class WiredDisplaySinkStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    let formats: [CMIOExtensionStreamFormat]
    private unowned let device: WiredDisplayCameraDeviceSource
    private var activeFormatIndex = 0
    private var authorizedClient: CMIOExtensionClient?

    init(localizedName: String, streamID: UUID, streamFormat: CMIOExtensionStreamFormat, device: WiredDisplayCameraDeviceSource) {
        self.formats = [streamFormat]
        self.device = device
        super.init()
        stream = CMIOExtensionStream(
            localizedName: localizedName,
            streamID: streamID,
            direction: .sink,
            clockType: .hostTime,
            source: self
        )
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup, .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let props = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            props.activeFormatIndex = activeFormatIndex
        }
        if properties.contains(.streamFrameDuration) {
            props.frameDuration = CMTime(value: 1, timescale: CameraIDs.frameRate)
        }
        if properties.contains(.streamSinkBufferQueueSize) {
            props.sinkBufferQueueSize = 3
        }
        if properties.contains(.streamSinkBuffersRequiredForStartup) {
            props.sinkBuffersRequiredForStartup = 1
        }
        return props
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let idx = streamProperties.activeFormatIndex, idx >= 0, idx < formats.count {
            activeFormatIndex = idx
        }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        // Note: CMIOExtension runs sandboxed as `_cmiodalassistants` (UID 262), where
        // `client.signingID` is nil for our host and cross-UID `SecCodeCopyGuestWithAttributes`
        // fails with EPERM (100001). Accept the sink client so WiredDisplayHost can stream frames.
        authorizedClient = client
        return true
    }

    func startStream() throws {
        guard let client = authorizedClient else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kCMIOHardwareNotRunningError))
        }
        device.startSinkStreaming(client: client)
    }

    func stopStream() throws {
        device.stopSinkStreaming()
    }
}

// MARK: - Entrypoint

let providerSource = WiredDisplayCameraProviderSource(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
