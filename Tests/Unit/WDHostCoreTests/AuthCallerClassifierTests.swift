import WDHostCore
import WDSession
import XCTest

final class AuthCallerClassifierTests: XCTestCase {
    func testClassifiesAIAgentsAndTerminalsAccurately() {
        let agent = AuthCallerClassifier.classify(ancestorPaths: [
            "/usr/bin/sudo",
            "/bin/zsh",
            "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
        ])
        XCTAssertEqual(agent, .aiAgent(name: "Antigravity", leaf: "sudo"))
        XCTAssertEqual(agent.auditLabel, "sudo via Antigravity [AI Agent]")

        let term = AuthCallerClassifier.classify(ancestorPaths: [
            "/usr/bin/ssh",
            "/bin/zsh",
            "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
        ])
        XCTAssertEqual(term, .terminal(name: "Terminal", leaf: "ssh"))
        XCTAssertEqual(term.auditLabel, "ssh via Terminal")

        let app = AuthCallerClassifier.classify(ancestorPaths: ["/usr/bin/git"])
        XCTAssertEqual(app, .app(name: "git"))

        XCTAssertEqual(AuthCallerClassifier.classify(ancestorPaths: []), .unknown)
    }

    func testFormatReasonIsBounded() {
        let reason = AuthCallerClassifier.formatReason(
            service: "SSH",
            username: "alice",
            caller: .aiAgent(name: "Antigravity", leaf: "git"),
            maxLength: 40
        )
        XCTAssertLessThanOrEqual(reason.count, 40)
        XCTAssertTrue(reason.hasSuffix("…"))
    }

    func testNewControlMessagesRoundTripAndKeepCodecCapabilities() throws {
        let messages: [ControlMessage] = [
            .clipboardText("hello from Mac"),
            .macLockState(true),
            .macLockState(false),
            .requestUnlock,
        ]
        for msg in messages {
            let encoded = SessionCodec.encode(msg)
            let decoded = try SessionCodec.decodeControl(encoded)
            XCTAssertEqual(decoded, msg)
        }

        let hello = Hello(
            role: .client,
            deviceName: "iPad",
            pixelWidth: 2732,
            pixelHeight: 2048,
            scale: 2,
            maxRefreshHz: 60,
            codecs: [.h264, .hevc, .clipboardSync, .remoteUnlock]
        )
        let encodedHello = SessionCodec.encode(.hello(hello))
        let decodedHello = try SessionCodec.decodeControl(encodedHello)
        if case .hello(let parsed) = decodedHello {
            XCTAssertTrue(parsed.codecs.contains(.clipboardSync))
            XCTAssertTrue(parsed.codecs.contains(.remoteUnlock))
        } else {
            XCTFail("Expected .hello")
        }
    }
}
