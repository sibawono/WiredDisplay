// Isolated encoder test for the Ultra lane (HEVC 4:4:4 10-bit, 2732x2048): the same scrolling frames with a
// different ExpectedFrameRate. Prints bytes per frame, encode latency and PSNR (P1-122, P1-129).
// Build: swiftc -O scripts/bench/efr-444.swift -o /tmp/efr
// Run:   /tmp/efr <expectedFPS> <Mbps> <frames>
import Foundation
import VideoToolbox
// Same frames, same 60 fps timestamps, same bitrate cap as production. Only ExpectedFrameRate differs.
// usage: efr <expectedFPS> <mbps> <frames>
let efr = Int(CommandLine.arguments[1])!, mbps = Int(CommandLine.arguments[2])!, N = Int(CommandLine.arguments[3])!
let W = 2732, H = 2048, bps = mbps * 1_000_000
var so: VTCompressionSession?
guard VTCompressionSessionCreate(allocator: nil, width: Int32(W), height: Int32(H), codecType: kCMVideoCodecType_HEVC,
  encoderSpecification: [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary,
  imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &so) == noErr, let s = so else { print("create failed"); exit(1) }
let props: [(CFString, CFTypeRef)] = [(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue), (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse),
  (kVTCompressionPropertyKey_AverageBitRate, bps as CFNumber), (kVTCompressionPropertyKey_DataRateLimits, [bps / 8 * 3 / 2, 1] as CFArray),
  (kVTCompressionPropertyKey_ExpectedFrameRate, efr as CFNumber), (kVTCompressionPropertyKey_MaximizePowerEfficiency, kCFBooleanFalse),
  (kVTCompressionPropertyKey_MaxKeyFrameInterval, 216000 as CFNumber), (kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue)]
for (k, v) in props { let r = VTSessionSetProperty(s, key: k, value: v); if r != noErr { print("rejected", k, r) } }
let pf = kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
// 16 pre-rendered frames of textured, text-like content that scrolls.
var bufs: [CVPixelBuffer] = []
for f in 0..<16 {
  var o: CVPixelBuffer?; CVPixelBufferCreate(nil, W, H, pf, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &o)
  let p = o!; CVPixelBufferLockBaseAddress(p, [])
  for pl in 0..<2 {
    let b = CVPixelBufferGetBaseAddressOfPlane(p, pl)!.assumingMemoryBound(to: UInt16.self), st = CVPixelBufferGetBytesPerRowOfPlane(p, pl) / 2, n = pl == 0 ? W : W * 2
    for y in 0..<H { let r = b + y * st; let sy = UInt32(y + f * 24)
      for x in 0..<n { var h = (UInt32(x) / 3 &* 73856093) ^ (sy / 3 &* 19349663); h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15
        r[x] = UInt16((sy / 20) % 2 == 0 ? (h % 5 == 0 ? 200 : 800) : 700) << 6 } }
  }
  CVPixelBufferUnlockBaseAddress(p, []); bufs.append(p)
}
let lock = NSLock(); var bytes: [Int] = [], lat: [Double] = [], samples: [(Int, CMSampleBuffer)] = []; var next = DispatchTime.now().uptimeNanoseconds
for i in 0..<N {
  let t0 = DispatchTime.now().uptimeNanoseconds, pts = CMTime(value: Int64(i), timescale: 60)
  VTCompressionSessionEncodeFrame(s, imageBuffer: bufs[i % 16], presentationTimeStamp: pts, duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { st, _, sb in
    if st == noErr, let sb { let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6; lock.lock(); bytes.append(CMSampleBufferGetTotalSampleSize(sb)); lat.append(ms); samples.append((i, sb)); lock.unlock() } }
  VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: pts)
  next += 16_666_667; let now = DispatchTime.now().uptimeNanoseconds; if next > now { usleep(UInt32((next - now) / 1000)) } else { next = now }
}
VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
let b = bytes.dropFirst(60), l = lat.dropFirst(60).sorted()
let avg = b.reduce(0, +) / max(1, b.count)
print(String(format: "EFR %3d cap %3d Mbps: frames %d, avg %4d KB/frame (= %.0f Mbps at 60 fps), encode p50 %.1f p95 %.1f ms", efr, mbps, bytes.count, avg / 1024, Double(avg) * 8 * 60 / 1e6, l[l.count / 2], l[l.count * 95 / 100]))

// Decode everything in order; luma and chroma PSNR against the source, after a 60-frame warm-up.
var ds: VTDecompressionSession?
VTDecompressionSessionCreate(allocator: nil, formatDescription: CMSampleBufferGetFormatDescription(samples[0].1)!, decoderSpecification: nil,
  imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: pf] as CFDictionary, outputCallback: nil, decompressionSessionOut: &ds)
var se = [0.0, 0.0], cnt = [0.0, 0.0], used = 0, bad = 0
for (i, sb) in samples {
  VTDecompressionSessionDecodeFrame(ds!, sampleBuffer: sb, flags: [], infoFlagsOut: nil) { st, _, img, _, _ in
    guard st == noErr, let d = img else { bad += 1; return }
    guard i >= 60, i % 10 == 0 else { return }
    used += 1; let src = bufs[i % 16]
    CVPixelBufferLockBaseAddress(d, .readOnly); CVPixelBufferLockBaseAddress(src, .readOnly)
    for pl in 0..<2 {
      let a = CVPixelBufferGetBaseAddressOfPlane(src, pl)!.assumingMemoryBound(to: UInt16.self), b = CVPixelBufferGetBaseAddressOfPlane(d, pl)!.assumingMemoryBound(to: UInt16.self)
      let sa = CVPixelBufferGetBytesPerRowOfPlane(src, pl) / 2, sd = CVPixelBufferGetBytesPerRowOfPlane(d, pl) / 2, n = pl == 0 ? W : W * 2
      var y = 0; while y < H { var x = 0; while x < n { let e = Double(Int(a[y * sa + x] >> 6) - Int(b[y * sd + x] >> 6)); se[pl] += e * e; cnt[pl] += 1; x += 3 }; y += 3 }
    }
    CVPixelBufferUnlockBaseAddress(src, .readOnly); CVPixelBufferUnlockBaseAddress(d, .readOnly)
  }
}
func psnr(_ p: Int) -> Double { 10 * log10(1023.0 * 1023.0 / max(se[p] / cnt[p], 1e-9)) }
print(String(format: "   PSNR luma %.2f dB, chroma %.2f dB over %d frames, decode errors %d", psnr(0), psnr(1), used, bad))
