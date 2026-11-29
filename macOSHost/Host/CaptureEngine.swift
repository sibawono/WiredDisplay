import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Captures one display with ScreenCaptureKit and hands complete frames to
/// `onFrame` on a private serial queue. Requires the Screen Recording
/// permission for this app.
///
/// Concurrency: `stream`/`output` are touched only by start/stop, which the
/// session calls from its run-loop thread; frames arrive on `sampleQueue`.
final class CaptureEngine: @unchecked Sendable {
    enum Error: Swift.Error, CustomStringConvertible {
        case displayNotShareable(CGDirectDisplayID)
        case screenCapture(String)
        /// Screen Recording is not granted to this build of the app.
        case permissionDenied

        var description: String {
            switch self {
            case .displayNotShareable(let id):
                return "display \(id) not offered by ScreenCaptureKit (Screen Recording permission missing?)"
            case .screenCapture(let reason): return "ScreenCaptureKit: \(reason)"
            case .permissionDenied: return "ScreenCaptureKit: Screen Recording not granted"
            }
        }
    }

    private let sampleQueue = DispatchQueue(label: "wireddisplay.host.capture", qos: .userInteractive)
    private var stream: SCStream?
    private var output: Output?

    func start(displayID: CGDirectDisplayID, pixelWidth: Int, pixelHeight: Int, fps: Int, displayP3: Bool, bgra: Bool = false,
               showsCursor: Bool = true,
               onFrame: @escaping @Sendable (CVPixelBuffer, CMTime, Double, CMTime) -> Void,
               onStop: @escaping @Sendable (String) -> Void) throws {
        let display = try findDisplay(displayID, timeout: 3)

        let configuration = SCStreamConfiguration()
        configuration.width = pixelWidth
        configuration.height = pixelHeight
        // ~5% headroom over target fps so frames arriving a hair early are not discarded,
        // without admitting 2x fps bursts that waste GPU/encoder work.
        configuration.minimumFrameInterval = CMTime(value: 1000, timescale: CMTimeScale(max(fps, 1) * 1050))
        configuration.pixelFormat = bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        // Display P3 primaries + BT.709 YCbCr matrix, matching the encoder tags
        // (step 4; was sRGB, which clipped wide-gamut colour).
        configuration.colorSpaceName = displayP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.queueDepth = 6
        // Off with the local cursor (D-038): the iPad draws it.
        configuration.showsCursor = showsCursor
        // The display's framebuffer can be larger than the panel ("more space"
        // modes): scale it to the panel size (same aspect ratio).
        configuration.scalesToFit = true

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let output = Output(displayID: displayID, onFrame: onFrame, onStop: onStop)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: sampleQueue)
        } catch {
            throw Error.screenCapture("addStreamOutput: \(error.localizedDescription)")
        }
        do {
            try wait { done in stream.startCapture { done($0) } }
        } catch {
            // It may still start after a timeout: make sure it does not linger.
            try? wait { done in stream.stopCapture { done($0) } }
            throw error
        }
        self.stream = stream
        self.output = output
        Log.info("capture started on display \(displayID) at \(pixelWidth)x\(pixelHeight), \(fps) fps max")
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        output = nil
        try? wait { done in stream.stopCapture { done($0) } }
        Log.info("capture stopped")
    }

    private func findDisplay(_ id: CGDirectDisplayID, timeout: TimeInterval) throws -> SCDisplay {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            final class Box: @unchecked Sendable { var displays: [SCDisplay] = []; var error: Swift.Error? }
            let box = Box()
            let done = DispatchSemaphore(value: 0)
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
                box.displays = content?.displays ?? []
                box.error = error
                done.signal()
            }
            // Bounded (audit AUD-03): this runs on the video queue, which the
            // session teardown waits for; a query that never answers must not
            // wedge the controller.
            guard done.wait(timeout: .now() + 5) == .success else {
                throw Error.screenCapture("shareable content did not answer within 5 s")
            }
            if let display = box.displays.first(where: { $0.displayID == id }) { return display }
            if let error = box.error, Self.isPermissionDenied(error) { throw Error.permissionDenied }
            if Date() >= deadline {
                if let error = box.error { throw Error.screenCapture(error.localizedDescription) }
                throw Error.displayNotShareable(id)
            }
            // A just-created display takes a moment to appear in shareable content.
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    private func wait(_ start: (@escaping @Sendable (Swift.Error?) -> Void) -> Void) throws {
        final class Box: @unchecked Sendable { var error: Swift.Error? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        start { error in
            box.error = error
            done.signal()
        }
        guard done.wait(timeout: .now() + 5) == .success else { throw Error.screenCapture("timed out") }
        if let error = box.error {
            throw Self.isPermissionDenied(error) ? Error.permissionDenied : Error.screenCapture(error.localizedDescription)
        }
    }

    static func isPermissionDenied(_ error: Swift.Error) -> Bool {
        if case Error.permissionDenied = error { return true }
        let ns = error as NSError
        return ns.domain == SCStreamErrorDomain && ns.code == SCStreamError.Code.userDeclined.rawValue
    }

    private final class Output: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
        let displayID: CGDirectDisplayID
        let onFrame: @Sendable (CVPixelBuffer, CMTime, Double, CMTime) -> Void
        let onStop: @Sendable (String) -> Void
        private var callbackTimes: [Double] = []
        private var reportStart = ProcessInfo.processInfo.systemUptime
        private var mismatchSince: TimeInterval?
        private var boundsCheckCounter = 0
        private var cachedExpectedBounds: CGRect = .zero

        init(displayID: CGDirectDisplayID,
             onFrame: @escaping @Sendable (CVPixelBuffer, CMTime, Double, CMTime) -> Void,
             onStop: @escaping @Sendable (String) -> Void) {
            self.displayID = displayID
            self.onFrame = onFrame
            self.onStop = onStop
        }

        func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            let deliveredAt = CMClockGetTime(CMClockGetHostTimeClock())
            guard type == .screen, sampleBuffer.isValid, let pixelBuffer = sampleBuffer.imageBuffer else { return }
            let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first
            // Only complete frames carry new pixels; idle/blank/suspended do not.
            if let rawStatus = info?[.status] as? Int, SCFrameStatus(rawValue: rawStatus) != .complete {
                return
            }
            // Guard against ScreenCaptureKit silently binding to the wrong display after wake/reconfig.
            // Throttle CGDisplayBounds IPC to every 15 frames (~0.25 s) since mismatch timeout is 1.5 s.
            if let rectDict = info?[.screenRect] as? NSDictionary,
               let capturedRect = CGRect(dictionaryRepresentation: rectDict) {
                if boundsCheckCounter % 15 == 0 || cachedExpectedBounds.isEmpty {
                    cachedExpectedBounds = CGDisplayBounds(displayID)
                }
                boundsCheckCounter += 1
                let expected = cachedExpectedBounds
                if capturedRect.isEmpty || expected.isEmpty {
                    mismatchSince = nil
                } else {
                    let matches =
                        abs(capturedRect.origin.x - expected.origin.x) <= 2 &&
                        abs(capturedRect.origin.y - expected.origin.y) <= 2 &&
                        abs(capturedRect.width - expected.width) <= 2 &&
                        abs(capturedRect.height - expected.height) <= 2
                    if matches {
                        mismatchSince = nil
                    } else {
                        let now = ProcessInfo.processInfo.systemUptime
                        if let since = mismatchSince {
                            if now - since >= 1.5 {
                                mismatchSince = nil
                                onStop("capture screenRect \(capturedRect) != display \(expected)")
                                return
                            }
                        } else {
                            mismatchSince = now
                        }
                    }
                }
            }
            // Share of the frame that changed (dirty rects are in pixels of the
            // output buffer); 1 when unknown, which counts as motion.
            var dirty = 1.0
            if let rects = info?[.dirtyRects] as? [NSDictionary] {
                let total = Double(CVPixelBufferGetWidth(pixelBuffer) * CVPixelBufferGetHeight(pixelBuffer))
                var changed = 0.0
                for dict in rects {
                    if let rect = CGRect(dictionaryRepresentation: dict) {
                        changed += Double(rect.width * rect.height)
                    }
                }
                dirty = total > 0 ? min(changed / total, 1) : 1
            }
            let started = ProcessInfo.processInfo.systemUptime
            onFrame(pixelBuffer, sampleBuffer.presentationTimeStamp, dirty, deliveredAt)
            let ended = ProcessInfo.processInfo.systemUptime
            callbackTimes.append((ended - started) * 1000)
            if ended - reportStart >= 5 {
                let sorted = callbackTimes.sorted()
                Log.info(String(format: "capture callback: p50 %.2f p95 %.2f max %.2f ms; %d/%d over 16.67 ms",
                                sorted[sorted.count / 2], sorted[min(sorted.count - 1, sorted.count * 95 / 100)],
                                sorted.last ?? 0, sorted.filter { $0 > 16.67 }.count, sorted.count))
                callbackTimes.removeAll(keepingCapacity: true)
                reportStart = ended
            }
        }

        func stream(_ stream: SCStream, didStopWithError error: Swift.Error) {
            onStop(error.localizedDescription)
        }
    }
}
