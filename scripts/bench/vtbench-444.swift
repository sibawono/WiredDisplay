// Isolated VideoToolbox benchmark for the Ultra lane (HEVC 4:4:4 10-bit, 2732x2048).
// Build: swiftc -O scripts/bench/vtbench-444.swift -o /tmp/vtbench
// Run:   /tmp/vtbench <intervalMs> <completeFrames 0|1> <frames> [speedPriority 0|1]
// Prints submit->callback latency p50/p95/p99 after 30 warm-up frames (BENCH-M0-02).

import Foundation
import VideoToolbox
import CoreVideo

// Usage: vtbench <intervalMs> <completeFrames 0|1> <frames> [speed 0|1]
let args = CommandLine.arguments
let intervalMs = Double(args[1])!
let complete = args[2] == "1"
let frames = Int(args[3])!
let speed = args.count > 4 ? args[4] == "1" : true
let W = 2732, H = 2048
let pf = kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange

var session: VTCompressionSession?
let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
var st = VTCompressionSessionCreate(allocator: nil, width: Int32(W), height: Int32(H), codecType: kCMVideoCodecType_HEVC,
    encoderSpecification: spec, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &session)
guard st == noErr, let s = session else { print("create failed \(st)"); exit(1) }
let props: [CFString: Any] = [
    kVTCompressionPropertyKey_RealTime: true,
    kVTCompressionPropertyKey_AllowFrameReordering: false,
    kVTCompressionPropertyKey_AverageBitRate: 150_000_000,
    kVTCompressionPropertyKey_ExpectedFrameRate: 60,
    kVTCompressionPropertyKey_MaximizePowerEfficiency: false,
    kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 3600,
]
for (k, v) in props { VTSessionSetProperty(s, key: k, value: v as CFTypeRef) }
if speed { VTSessionSetProperty(s, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue) }
VTCompressionSessionPrepareToEncodeFrames(s)

var pool: CVPixelBufferPool?
CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferWidthKey: W, kCVPixelBufferHeightKey: H, kCVPixelBufferPixelFormatTypeKey: pf,
    kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &pool)

var lat: [Double] = []
let lock = NSLock()
for i in 0..<frames {
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &pb)
    guard let pb else { continue }
    CVPixelBufferLockBaseAddress(pb, [])
    // Small change per frame (a moving 200x40 "typing" block) over a flat background.
    for plane in 0..<2 {
        let base = CVPixelBufferGetBaseAddressOfPlane(pb, plane)!.assumingMemoryBound(to: UInt16.self)
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, plane) / 2
        let ph = CVPixelBufferGetHeightOfPlane(pb, plane)
        let pw = CVPixelBufferGetWidthOfPlane(pb, plane) * (plane == 0 ? 1 : 2)
        for y in 0..<ph { let row = base + y * bpr; for x in 0..<pw { row[x] = 512 << 6 } }
        let bx = (i * 13) % (W - 200)
        for y in 900..<940 { let row = base + y * bpr; for x in bx..<(bx + 200 * (plane == 0 ? 1 : 2)) where x < pw { row[x] = UInt16((x * 37 + i * 101) % 1024) << 6 } }
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
    let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let pts = CMTime(value: Int64(i), timescale: 60)
    VTCompressionSessionEncodeFrame(s, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { status, _, sample in
        let ms = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6
        if status == noErr, sample != nil { lock.lock(); lat.append(ms); lock.unlock() }
    }
    if complete { VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: pts) }
    let spent = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) &- t0) / 1e6
    if intervalMs > spent { usleep(useconds_t((intervalMs - spent) * 1000)) }
}
VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
let sorted = lat.dropFirst(30).sorted()
func p(_ q: Double) -> Double { sorted.isEmpty ? .nan : sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] }
print(String(format: "interval %.1f ms complete=%d speed=%d n=%d  p50 %.1f  p95 %.1f  p99 %.1f", intervalMs, complete ? 1 : 0, speed ? 1 : 0, sorted.count, p(0.5), p(0.95), p(0.99)))
