import Foundation
import WDHostCore
import WDMacAudio

/// Reads the audio driver's state for the Audio tab. The panel refreshes every
/// second, so the answer is kept for a moment instead of re-reading the disk
/// and Core Audio each time.
@MainActor
enum AudioDriverProbe {
    static let installedPath = "/Library/Audio/Plug-Ins/HAL/WiredDisplayAudio.driver"
    private static let binary = "Contents/MacOS/WiredDisplayAudio"
    private static var cached: (at: TimeInterval, value: AudioDriverSetup)?

    static func current() -> AudioDriverSetup {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached, now - cached.at < 2 { return cached.value }
        let value = read()
        cached = (now, value)
        return value
    }

    /// Forget the kept answer, so the next panel refresh reads it again.
    static func invalidate() { cached = nil }

    private static func read() -> AudioDriverSetup {
        let installed = FileManager.default.fileExists(atPath: installedPath)
        let loaded = WiredAudioDevice.allCases.contains { (try? AudioDevices.find($0)) != nil }
        var matches: Bool?
        if installed,
           let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Audio/WiredDisplayAudio.driver/\(binary)"),
           let bundled = try? Data(contentsOf: bundledURL),
           let onDisk = try? Data(contentsOf: URL(fileURLWithPath: "\(installedPath)/\(binary)")) {
            // The linker's UUID names the code, whoever signed it: a copy signed
            // with another identity is not an update.
            if let a = machOUUID(bundled), let b = machOUUID(onDisk) {
                matches = a == b
            } else {
                matches = bundled == onDisk
            }
        }
        return AudioDriverSetup(installed: installed, loaded: loaded, matchesBundled: matches)
    }

    /// LC_UUID of a thin 64-bit Mach-O, or nil for anything else.
    static func machOUUID(_ data: Data) -> Data? {
        func u32(_ at: Int) -> UInt32? {
            guard at >= 0, at + 4 <= data.count else { return nil }
            return data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) }
        }
        guard u32(0) == 0xFEEDFACF, let count = u32(16) else { return nil } // MH_MAGIC_64, ncmds
        var offset = 32 // sizeof(mach_header_64)
        for _ in 0..<min(count, 512) {
            guard let cmd = u32(offset), let size = u32(offset + 4), size >= 8 else { return nil }
            if cmd == 0x1B, offset + 24 <= data.count { // LC_UUID
                return data.subdata(in: (offset + 8)..<(offset + 24))
            }
            offset += Int(size)
        }
        return nil
    }
}
