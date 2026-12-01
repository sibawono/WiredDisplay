import CryptoKit
import Security
import WDHostCore
import WDSession
import XCTest

final class LocalAuthPolicyTests: XCTestCase {
    func testRootKeySelectionFailsClosedWhenUntrusted() {
        let rootKey = [UInt8](repeating: 0x04, count: 65)
        let liveKey = [UInt8](repeating: 0x05, count: 65)

        // Root key present and valid -> always prefer root key.
        XCTAssertEqual(LocalAuthPolicy.selectVerificationKey(rootKey: .loaded(rootKey), liveKey: liveKey), rootKey)
        // Root key absent (ENOENT) -> safe fallback to paired iPad's live key.
        XCTAssertEqual(LocalAuthPolicy.selectVerificationKey(rootKey: .absent, liveKey: liveKey), liveKey)
        XCTAssertNil(LocalAuthPolicy.selectVerificationKey(rootKey: .absent, liveKey: nil))
        // Root key exists but untrusted/corrupted -> MUST fail closed (never downgrade to liveKey).
        XCTAssertNil(LocalAuthPolicy.selectVerificationKey(rootKey: .untrusted, liveKey: liveKey))
    }

    func testStatusEvaluationCoversAllStates() {
        XCTAssertEqual(
            LocalAuthAutofillStatus.evaluate(enabled: false, accessibilityGranted: true, hasStoredPassword: true, passwordExpired: false),
            .disabled
        )
        XCTAssertEqual(
            LocalAuthAutofillStatus.evaluate(enabled: true, accessibilityGranted: false, hasStoredPassword: true, passwordExpired: false),
            .needsAccessibility
        )
        XCTAssertEqual(
            LocalAuthAutofillStatus.evaluate(enabled: true, accessibilityGranted: true, hasStoredPassword: false, passwordExpired: false),
            .needsPassword
        )
        XCTAssertEqual(
            LocalAuthAutofillStatus.evaluate(enabled: true, accessibilityGranted: true, hasStoredPassword: true, passwordExpired: true),
            .passwordExpired
        )
        XCTAssertEqual(
            LocalAuthAutofillStatus.evaluate(enabled: true, accessibilityGranted: true, hasStoredPassword: true, passwordExpired: false),
            .ready
        )
    }

    func testSanitizePromptReasonStripsControlCharsAndTruncates() {
        XCTAssertEqual(
            LocalAuthPolicy.sanitizePromptReason(nil, username: "alice"),
            "Approve macOS System Prompt (alice)"
        )
        XCTAssertEqual(
            LocalAuthPolicy.sanitizePromptReason("  \n\t  ", username: "alice"),
            "Approve macOS System Prompt (alice)"
        )
        XCTAssertEqual(
            LocalAuthPolicy.sanitizePromptReason("System Settings\nis trying to\u{0007}modify\tPrivacy.", username: "alice"),
            "System Settings is trying to modify Privacy."
        )
        let longText = String(repeating: "A", count: 150)
        let truncated = LocalAuthPolicy.sanitizePromptReason(longText, username: "alice", maxLength: 32)
        XCTAssertEqual(truncated.count, 32)
        XCTAssertTrue(truncated.hasSuffix("…"))
    }

    func testBiometricCanonicalP256SignAndVerifyRoundTrip() throws {
        let priv = P256.Signing.PrivateKey()
        let x963Pub = [UInt8](priv.publicKey.x963Representation)
        XCTAssertEqual(x963Pub.count, BiometricAuthMessage.p256PublicKeyLength)
        XCTAssertEqual(x963Pub.first, 0x04)

        let nonce = (0..<BiometricAuthMessage.nonceLength).map { UInt8($0) }
        let msg = BiometricAuthMessage.canonical(service: "localauth", username: "alice", nonce: nonce)
        let derSig = try priv.signature(for: Data(msg)).derRepresentation

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 256,
        ]
        let secKey = try XCTUnwrap(SecKeyCreateWithData(Data(x963Pub) as CFData, attrs as CFDictionary, nil))

        // Valid signature passes.
        XCTAssertTrue(SecKeyVerifySignature(secKey, .ecdsaSignatureMessageX962SHA256, Data(msg) as CFData, derSig as CFData, nil))

        // Tampered service, username, or nonce must fail.
        let wrongService = BiometricAuthMessage.canonical(service: "sudo", username: "alice", nonce: nonce)
        XCTAssertFalse(SecKeyVerifySignature(secKey, .ecdsaSignatureMessageX962SHA256, Data(wrongService) as CFData, derSig as CFData, nil))

        var wrongNonce = nonce
        wrongNonce[0] ^= 0xFF
        let tamperedNonce = BiometricAuthMessage.canonical(service: "localauth", username: "alice", nonce: wrongNonce)
        XCTAssertFalse(SecKeyVerifySignature(secKey, .ecdsaSignatureMessageX962SHA256, Data(tamperedNonce) as CFData, derSig as CFData, nil))
    }
}
