import Foundation

/// Pure, unit-tested security decisions for opt-in macOS LocalAuthentication (`coreautha`) autofill.
public enum LocalAuthAutofillStatus: Equatable, Sendable {
    case disabled
    case needsAccessibility
    case needsPassword
    case passwordExpired
    case ready

    public static func evaluate(
        enabled: Bool,
        accessibilityGranted: Bool,
        hasStoredPassword: Bool,
        passwordExpired: Bool
    ) -> Self {
        guard enabled else { return .disabled }
        guard accessibilityGranted else { return .needsAccessibility }
        guard hasStoredPassword else { return .needsPassword }
        if passwordExpired { return .passwordExpired }
        return .ready
    }
}

public enum RootKeyLoadResult: Equatable, Sendable {
    case loaded([UInt8])
    /// The root-owned key file does not exist (`ENOENT`); safe to verify against the paired iPad's live key.
    case absent
    /// The root-owned key file exists (or its parent path is invalid/untrusted) and failed security checks.
    /// Must always fail closed and never downgrade to another key.
    case untrusted
}

public enum LocalAuthPolicy {
    /// Fail-closed verification key selection:
    /// - `.loaded(key)` -> use the root-pinned key.
    /// - `.absent` -> allow fallback to the paired iPad's live Secure Enclave public key over `SecureChannel`.
    /// - `.untrusted` -> ALWAYS refuse (`nil`), never downgrade to `liveKey`.
    public static func selectVerificationKey(rootKey: RootKeyLoadResult, liveKey: [UInt8]?) -> [UInt8]? {
        switch rootKey {
        case .loaded(let key):
            return key
        case .absent:
            return liveKey
        case .untrusted:
            return nil
        }
    }

    /// Sanitizes text scraped from `coreautha` `AXStaticText` elements for display on the iPad Touch ID / Face ID sheet.
    /// Strips control characters and collapses whitespace; falls back to a clear default if empty.
    public static func sanitizePromptReason(_ raw: String?, username: String, maxLength: Int = 110) -> String {
        let fallback = "Approve macOS System Prompt (\(username))"
        guard let raw else { return fallback }
        let scalars = raw.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                return " "
            }
            return Character(scalar)
        }
        let collapsed = String(scalars)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return fallback }
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(max(1, maxLength - 1))) + "…"
    }
}
