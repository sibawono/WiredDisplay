import XCTest
import WDHostCore

final class AcousticStageTests: XCTestCase {
    func testLowPassPassesBassAndAttenuatesTreble() {
        var bassFilter = BiquadLowPass(cutoffHz: 380, sampleRate: 48_000)
        var trebleFilter = BiquadLowPass(cutoffHz: 380, sampleRate: 48_000)
        var bassPeak: Float = 0
        var treblePeak: Float = 0
        for i in 0..<2400 {
            let t = Double(i) / 48_000.0
            let b = abs(bassFilter.process(Float(sin(2.0 * .pi * 100.0 * t))))
            let h = abs(trebleFilter.process(Float(sin(2.0 * .pi * 4000.0 * t))))
            if i >= 480 { // after transient settle
                bassPeak = max(bassPeak, b)
                treblePeak = max(treblePeak, h)
            }
        }
        XCTAssertGreaterThan(bassPeak, 0.95, "100 Hz bass should pass through nearly unattenuated")
        XCTAssertLessThan(treblePeak, 0.02, "4 kHz treble should be attenuated by >34 dB to prevent comb filtering")
    }

    func testStandardPlacementIsBitExactNoOp() {
        let samples: [Int16] = [12345, -23456, Int16.max, Int16.min]
        XCTAssertEqual(AcousticStageDSP.processIPadSamples(samples, channels: 2, placement: .standard), samples)
    }

    func testLeftRightPlacementSeparatesChannelsWithoutClipping() {
        // Pure Left impulse + full-scale extreme pair
        let samples: [Int16] = [20_000, 0, Int16.max, Int16.min]
        let leftMode = AcousticStageDSP.processIPadSamples(samples, channels: 2, placement: .leftOfMac)
        let rightMode = AcousticStageDSP.processIPadSamples(samples, channels: 2, placement: .rightOfMac)
        let leftAvg = (Int(leftMode[0]) + Int(leftMode[1])) / 2
        let rightAvg = (Int(rightMode[0]) + Int(rightMode[1])) / 2
        XCTAssertGreaterThan(leftAvg, rightAvg * 3, "Pure-left audio should be much stronger on iPad when iPad is on the left")
    }

    func testMacMirrorAboveMacBandPassesWarmBodyAndSuppressesSubBassAndTreble() {
        var dspSub = AcousticStageDSP()
        var dspWarm = AcousticStageDSP()
        var dspTreble = AcousticStageDSP()
        let frames = 4096
        var subL = (0..<frames).map { Float(sin(2.0 * .pi * 40.0 * Double($0) / 48_000.0)) }
        var subR = subL
        var warmL = (0..<frames).map { Float(sin(2.0 * .pi * 320.0 * Double($0) / 48_000.0)) }
        var warmR = warmL
        var highL = (0..<frames).map { Float(sin(2.0 * .pi * 5000.0 * Double($0) / 48_000.0)) }
        var highR = highL

        subL.withUnsafeMutableBufferPointer { lp in subR.withUnsafeMutableBufferPointer { rp in
            dspSub.processMacMirror(left: lp.baseAddress, right: rp.baseAddress, frames: frames, placement: .aboveMac)
        } }
        warmL.withUnsafeMutableBufferPointer { lp in warmR.withUnsafeMutableBufferPointer { rp in
            dspWarm.processMacMirror(left: lp.baseAddress, right: rp.baseAddress, frames: frames, placement: .aboveMac)
        } }
        highL.withUnsafeMutableBufferPointer { lp in highR.withUnsafeMutableBufferPointer { rp in
            dspTreble.processMacMirror(left: lp.baseAddress, right: rp.baseAddress, frames: frames, placement: .aboveMac)
        } }

        let subPeak = subL[1500...].map(abs).max() ?? 0
        let warmPeak = warmL[1500...].map(abs).max() ?? 0
        let highPeak = highL[1500...].map(abs).max() ?? 0
        XCTAssertLessThan(subPeak, 0.22, "40 Hz sub-bass should be rolled off to prevent Mac mini driver excursion")
        XCTAssertGreaterThan(warmPeak, 0.80, "320 Hz midrange should remain transparent and natural")
        XCTAssertLessThan(highPeak, warmPeak * 0.82, "5 kHz treble should be gently shelved (-3.5 dB) without muffling mids")

        // Center-panned (mono) bass/vocals on iPad stay strong (~0.96x) and hot peaks never hard-clip
        let monoSamples: [Int16] = [10_000, 10_000, -12_000, -12_000]
        let aboveMono = AcousticStageDSP.processIPadSamples(monoSamples, channels: 2, placement: .aboveMac)
        XCTAssertEqual(aboveMono[0], 9_600)
        XCTAssertEqual(aboveMono[1], 9_600)
        let hotStereo: [Int16] = [Int16.max, -Int16.max]
        let aboveHot = AcousticStageDSP.processIPadSamples(hotStereo, channels: 2, placement: .aboveMac)
        XCTAssertLessThan(abs(Int(aboveHot[0])), Int(Int16.max), "Soft limiter must prevent hard-clipping on hot stereo peaks")
    }

    func testSpeakerProfileAutoClassificationAndLowEndPreservation() {
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.macmini-m6", isBuiltInSpeaker: true), .macMiniBuiltIn)
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.macstudio-m4", isBuiltInSpeaker: true), .macStudioBuiltIn)
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.macpro-m2", isBuiltInSpeaker: true), .macProBuiltIn)
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.macbookpro-16-m4", isBuiltInSpeaker: true), .multiSpeakerBuiltIn)
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.imac-24-m4", isBuiltInSpeaker: true), .multiSpeakerBuiltIn)
        XCTAssertEqual(MacSpeakerProfile.classify(modelIdentifier: "com.apple.macmini-m6", isBuiltInSpeaker: false), .fullRangeExternal)

        XCTAssertEqual(MacSpeakerProfile.currentMacSFSymbol(modelIdentifier: "com.apple.macmini-m6"), "macmini.fill")
        XCTAssertEqual(MacSpeakerProfile.currentMacSFSymbol(modelIdentifier: "com.apple.macbookpro-14"), "laptopcomputer")
        XCTAssertEqual(MacSpeakerProfile.currentMacSFSymbol(modelIdentifier: "com.apple.imac-24"), "desktopcomputer")

        // Verify MacBook/iMac profile preserves 80 Hz deep bass cleanly without over-cutting
        var mbpDSP = AcousticStageDSP(speakerProfile: .multiSpeakerBuiltIn)
        let frames = 4096
        var bassL = (0..<frames).map { Float(0.7 * sin(2.0 * .pi * 80.0 * Double($0) / 48_000.0)) }
        var bassR = bassL
        bassL.withUnsafeMutableBufferPointer { lp in bassR.withUnsafeMutableBufferPointer { rp in
            mbpDSP.processMacMirror(left: lp.baseAddress, right: rp.baseAddress, frames: frames, placement: .aboveMac)
        } }
        let peak80Hz = bassL[1500...].map(abs).max() ?? 0
        XCTAssertGreaterThan(peak80Hz, 0.50, "MacBook/iMac multi-speaker profile should preserve 80 Hz deep bass")
    }

    func testStereoTestChunksAndRecommendedDelayPresets() {
        XCTAssertEqual(AcousticStageDSP.recommendedSyncDelayMs(isWiFi: false), 45)
        XCTAssertEqual(AcousticStageDSP.recommendedSyncDelayMs(isWiFi: true), 65)

        let chunks = AcousticStageDSP.generateStereoTestChunks()
        XCTAssertGreaterThan(chunks.count, 100)
        // First active chime is pure Left (non-zero L, zero R)
        let leftChime = chunks[10]
        var maxL = 0, maxR = 0
        for i in stride(from: 0, to: leftChime.count, by: 2) {
            maxL = max(maxL, abs(Int(leftChime[i])))
            maxR = max(maxR, abs(Int(leftChime[i + 1])))
        }
        XCTAssertGreaterThan(maxL, 1000)
        XCTAssertEqual(maxR, 0)
    }
}
