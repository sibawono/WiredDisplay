import Foundation

/// Decisions for "a newer WiredDisplay is out": comparing release versions and
/// when to ask GitHub again. The host reads GitHub's latest release
/// (`/repos/<owner>/<repo>/releases/latest`, which leaves out drafts and
/// pre-releases); nothing else is sent.
public enum UpdateCheck {
    /// Ask GitHub at most this often on its own (Check Now ignores it).
    public static let interval: TimeInterval = 24 * 60 * 60

    /// "v0.5.10" or "0.5.10" -> [0, 5, 10]; nil for anything that is not a plain
    /// dotted version (a development build says "dev").
    public static func components(_ version: String) -> [Int]? {
        var text = version.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        return numbers
    }

    /// True when `candidate` is a later version than `installed`. Missing parts
    /// count as 0, so 0.6 == 0.6.0. Unreadable versions are never newer.
    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard let a = components(candidate), let b = components(installed) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Whether the panel and a notification should offer `latest`.
    /// `skipped` is the version the person chose to skip.
    public static func shouldOffer(latest: String, installed: String, skipped: String?) -> Bool {
        guard isNewer(latest, than: installed) else { return false }
        if let skipped, isSame(skipped, latest) { return false }
        return true
    }

    /// Whether to ask GitHub now on a timer tick.
    public static func isDue(enabled: Bool, installed: String, lastCheck: Date?, now: Date) -> Bool {
        guard enabled, components(installed) != nil else { return false }
        guard let lastCheck else { return true }
        // A clock set back gives a negative age: check rather than wait for it.
        let age = now.timeIntervalSince(lastCheck)
        return age < 0 || age >= interval
    }

    /// Notify once per version, not at every check.
    public static func shouldNotify(latest: String, lastNotified: String?) -> Bool {
        guard let lastNotified else { return true }
        return !isSame(lastNotified, latest)
    }

    /// Same version, with missing parts counted as 0 (0.6 == 0.6.0).
    public static func isSame(_ a: String, _ b: String) -> Bool {
        components(a) != nil && components(b) != nil && !isNewer(a, than: b) && !isNewer(b, than: a)
    }

    /// True only for HTTPS release asset URLs belonging to `repository` on GitHub.
    public static func isAllowedDownloadURL(_ url: URL, repository: String) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        if host == "github.com" {
            return url.path.hasPrefix("/\(repository)/releases/download/")
        }
        return host == "objects.githubusercontent.com" || host == "release-assets.githubusercontent.com"
    }

    /// Extracts `TeamIdentifier=<id>` from `codesign -dvv` stderr output.
    /// Returns nil for ad-hoc builds (`not set`) or missing lines.
    public static func parseTeamIdentifier(fromCodesignOutput output: String) -> String? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("TeamIdentifier=") else { continue }
            let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value.lowercased() != "not set" else { return nil }
            return value
        }
        return nil
    }
}
