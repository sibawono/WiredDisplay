import Foundation

/// What the Security tab says about iPad Touch ID / Face ID for the Mac, from what is on disk.
public struct TouchIDSetup: Sendable, Equatable {
    public enum Part: String, Sendable, CaseIterable {
        case sudoModule = "sudo module"
        case sudoConfig = "sudo_local entry"
        case lockScreenPlugin = "Lock Screen plugin"
        case screensaverRule = "Lock Screen rule"
        case key = "this iPad's key"
    }

    public enum Status: Sendable, Equatable {
        case notInstalled
        /// Some parts are on disk, others are missing (or were reset by a macOS update).
        case partial(missing: [Part])
        /// Installed for another key: the iPad was re-enrolled since Install Extras ran.
        case keyChanged
        case installed
    }

    public let sudoModule: Bool
    public let lockScreenPlugin: Bool
    /// True when `/etc/pam.d/sudo_local` contains an active `pam_wireddisplay.so` line.
    public let sudoConfigActive: Bool
    /// True when `authorizationdb` (`system.login.screensaver`) still references `dev.wireddisplay.auth.unlock`.
    public let screensaverRuleActive: Bool
    /// The base64 key installed for this user (`pam_keys/<user>.pub`), if any.
    public let installedKey: String?
    /// The connected iPad's current key, base64, if it sent one.
    public let iPadKey: String?

    public init(
        sudoModule: Bool,
        lockScreenPlugin: Bool,
        installedKey: String?,
        iPadKey: String?,
        sudoConfigActive: Bool = true,
        screensaverRuleActive: Bool = true
    ) {
        self.sudoModule = sudoModule
        self.lockScreenPlugin = lockScreenPlugin
        self.sudoConfigActive = sudoConfigActive
        self.screensaverRuleActive = screensaverRuleActive
        self.installedKey = installedKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iPadKey = iPadKey?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var status: Status {
        let hasKey = !(installedKey ?? "").isEmpty
        if !sudoModule && !lockScreenPlugin && !hasKey {
            return .notInstalled
        }
        var missing: [Part] = []
        if !sudoModule {
            missing.append(.sudoModule)
        } else if !sudoConfigActive {
            missing.append(.sudoConfig)
        }
        if !lockScreenPlugin {
            missing.append(.lockScreenPlugin)
        } else if !screensaverRuleActive {
            missing.append(.screensaverRule)
        }
        if !hasKey { missing.append(.key) }
        if !missing.isEmpty { return .partial(missing: missing) }
        if let iPadKey, !iPadKey.isEmpty, iPadKey != installedKey { return .keyChanged }
        return .installed
    }

    /// True when the contents of `/etc/pam.d/sudo_local` include an active (uncommented) `pam_wireddisplay.so` auth rule.
    public static func hasActiveSudoEntry(in pamFileContents: String?) -> Bool {
        guard let pamFileContents else { return false }
        for rawLine in pamFileContents.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let fields = trimmed.split(whereSeparator: \.isWhitespace)
            if fields.count >= 3,
               fields[0] == "auth",
               fields[2].hasSuffix("pam_wireddisplay.so") {
                return true
            }
        }
        return false
    }

    /// True when the plist output of `security authorizationdb read system.login.screensaver`
    /// still includes `dev.wireddisplay.auth.unlock`.
    public static func hasScreensaverRule(in authDBPlist: String?) -> Bool {
        guard let authDBPlist else { return false }
        return authDBPlist.contains("<string>dev.wireddisplay.auth.unlock</string>")
    }
}
