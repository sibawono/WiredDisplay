import CryptoKit
import WDHostCore
import XCTest

final class SSHAgentProtocolTests: XCTestCase {
    func testEd25519KeyBlobAndAuthorizedKeyLine() {
        let priv = Curve25519.Signing.PrivateKey()
        let rawPub = priv.publicKey.rawRepresentation
        let blob = SSHAgentProtocol.ed25519PublicKeyBlob(rawPublicKey: rawPub)

        var offset = 0
        let typeData = SSHAgentProtocol.readSSHString(from: blob, offset: &offset)
        let keyData = SSHAgentProtocol.readSSHString(from: blob, offset: &offset)
        XCTAssertEqual(typeData, Data("ssh-ed25519".utf8))
        XCTAssertEqual(keyData, rawPub)
        XCTAssertEqual(offset, blob.count)

        let line = SSHAgentProtocol.authorizedKeyLine(rawPublicKey: rawPub, comment: "wireddisplay@mac")
        XCTAssertTrue(line.hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(line.hasSuffix(" wireddisplay@mac"))
    }

    func testIdentitiesAnswerAndSignRequestRoundTrip() throws {
        let priv = Curve25519.Signing.PrivateKey()
        let blob = SSHAgentProtocol.ed25519PublicKeyBlob(rawPublicKey: priv.publicKey.rawRepresentation)

        let answer = SSHAgentProtocol.identitiesAnswerFrame(identities: [(blob, "WiredDisplay Touch ID")])
        var offset = 0
        let frameLen = try XCTUnwrap(SSHAgentProtocol.readUInt32(from: answer, offset: &offset))
        XCTAssertEqual(Int(frameLen), answer.count - 4)
        XCTAssertEqual(answer[4], SSHAgentProtocol.identitiesAnswer)

        // Build a synthetic SSH_AGENTC_SIGN_REQUEST body.
        var body = Data()
        let payload = Data("hello-ssh-challenge".utf8)
        SSHAgentProtocol.appendSSHString(blob, to: &body)
        SSHAgentProtocol.appendSSHString(payload, to: &body)
        SSHAgentProtocol.appendUInt32(0, to: &body)

        let parsed = try XCTUnwrap(SSHAgentProtocol.parseSignRequest(body: body))
        XCTAssertEqual(parsed.keyBlob, blob)
        XCTAssertEqual(parsed.dataToSign, payload)
        XCTAssertEqual(parsed.flags, 0)

        // Sign and verify with CryptoKit Ed25519.
        let sig = try priv.signature(for: parsed.dataToSign)
        XCTAssertTrue(priv.publicKey.isValidSignature(sig, for: parsed.dataToSign))

        let sigBlob = SSHAgentProtocol.ed25519SignatureBlob(rawSignature: sig)
        let response = SSHAgentProtocol.signResponseFrame(signatureBlob: sigBlob)
        XCTAssertEqual(response[4], SSHAgentProtocol.signResponse)
    }

    func testTruncatedSignRequestReturnsNil() {
        XCTAssertNil(SSHAgentProtocol.parseSignRequest(body: Data()))
        XCTAssertNil(SSHAgentProtocol.parseSignRequest(body: Data([0, 0, 0, 10, 1, 2])))
    }

    func testTouchIDHealthCheckParsersDetectMacOSUpdateReset() {
        let validSudo = """
        # WiredDisplay iPad Touch ID / Face ID authentication
        auth       sufficient     /usr/local/lib/pam/pam_wireddisplay.so
        """
        XCTAssertTrue(TouchIDSetup.hasActiveSudoEntry(in: validSudo))
        XCTAssertFalse(TouchIDSetup.hasActiveSudoEntry(in: "# auth sufficient /usr/local/lib/pam/pam_wireddisplay.so\n"))
        XCTAssertFalse(TouchIDSetup.hasActiveSudoEntry(in: nil))

        let validAuthDB = "<array><string>dev.wireddisplay.auth.unlock</string><string>use-login-window-ui</string></array>"
        XCTAssertTrue(TouchIDSetup.hasScreensaverRule(in: validAuthDB))
        XCTAssertFalse(TouchIDSetup.hasScreensaverRule(in: "<array><string>use-login-window-ui</string></array>"))

        // Modules on disk, but macOS update wiped sudo_local and screensaver rule -> .partial!
        let setup = TouchIDSetup(
            sudoModule: true,
            lockScreenPlugin: true,
            installedKey: "KEY",
            iPadKey: "KEY",
            sudoConfigActive: false,
            screensaverRuleActive: false
        )
        XCTAssertEqual(setup.status, .partial(missing: [.sudoConfig, .screensaverRule]))
    }
}
