import Foundation

/// Constants and safe filename/path utilities for Quick File Send (iPad <-> Mac).
public enum FileTransferSupport {
    /// Fits comfortably inside `StreamType.control` (64 KiB) after AES-GCM tag and header overhead.
    public static let chunkSize = 48 * 1024
    /// Maximum file size accepted per transfer (100 MiB).
    public static let maxFileBytes: UInt64 = 100 * 1024 * 1024
    public static let maxFilenameBytes = 180

    /// Sanitizes an untrusted filename from the peer so it can never escape the
    /// destination folder or contain control characters.
    public static func sanitizeFilename(_ raw: String) -> String {
        let lastComponent = raw
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""
        var cleaned = lastComponent.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && scalar != ":"
        }.map(String.init).joined()
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "WiredDisplay-File"
        }
        if cleaned.utf8.count > maxFilenameBytes {
            let ext = (cleaned as NSString).pathExtension
            let useExt = !ext.isEmpty && ext.utf8.count <= 32
            let base = useExt ? (cleaned as NSString).deletingPathExtension : cleaned
            let suffix = useExt ? ".\(ext)" : ""
            let budget = max(1, maxFilenameBytes - suffix.utf8.count)
            var truncated = ""
            for ch in base {
                if (truncated + String(ch)).utf8.count > budget { break }
                truncated.append(ch)
            }
            cleaned = (truncated.isEmpty ? "file" : truncated) + suffix
        }
        return cleaned
    }

    /// Returns a non-colliding file URL inside `directory`, appending ` (2)`, ` (3)`, etc. if needed.
    public static func uniqueDestination(in directory: URL, filename: String, fileManager: FileManager = .default) -> URL {
        let safe = sanitizeFilename(filename)
        let first = directory.appendingPathComponent(safe, isDirectory: false)
        if !fileManager.fileExists(atPath: first.path) { return first }
        let ext = (safe as NSString).pathExtension
        let stem = (safe as NSString).deletingPathExtension
        for index in 2...9999 {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName, isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) { return candidate }
        }
        return directory.appendingPathComponent("\(UUID().uuidString)-\(safe)", isDirectory: false)
    }

    /// Atomically creates a non-colliding file inside `directory` with `O_CREAT | O_EXCL` (0o600),
    /// eliminating TOCTOU races between concurrent transfers.
    public static func createUniqueFile(in directory: URL, filename: String) throws -> (url: URL, handle: FileHandle) {
        let safe = sanitizeFilename(filename)
        let ext = (safe as NSString).pathExtension
        let stem = (safe as NSString).deletingPathExtension
        var candidates: [String] = [safe]
        for index in 2...999 {
            candidates.append(ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)")
        }
        candidates.append("\(UUID().uuidString)-\(safe)")
        var lastErrno: Int32 = EEXIST
        for name in candidates {
            let url = directory.appendingPathComponent(name, isDirectory: false)
            let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
            if fd >= 0 {
                return (url, FileHandle(fileDescriptor: fd, closeOnDealloc: true))
            }
            lastErrno = errno
            if lastErrno != EEXIST { break }
        }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(lastErrno))
    }
}
