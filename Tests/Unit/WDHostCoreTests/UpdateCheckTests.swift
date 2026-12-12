import Foundation
import WDHostCore
import XCTest

final class UpdateCheckTests: XCTestCase {
    func testComponents() {
        XCTAssertEqual(UpdateCheck.components("v0.5.10"), [0, 5, 10])
        XCTAssertEqual(UpdateCheck.components("0.6"), [0, 6])
        XCTAssertNil(UpdateCheck.components("dev"))
        XCTAssertNil(UpdateCheck.components("0.5.10-beta"))
        XCTAssertNil(UpdateCheck.components("0..1"))
        XCTAssertNil(UpdateCheck.components(""))
    }

    func testNumericNotTextualOrder() {
        XCTAssertTrue(UpdateCheck.isNewer("v0.5.10", than: "0.5.9"))
        XCTAssertFalse(UpdateCheck.isNewer("0.5.9", than: "0.5.10"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0", than: "0.9.99"))
    }

    func testEqualAndMissingParts() {
        XCTAssertFalse(UpdateCheck.isNewer("v0.6", than: "0.6.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.5.10", than: "0.5.10"))
        XCTAssertTrue(UpdateCheck.isNewer("0.6.0.1", than: "0.6"))
    }

    func testUnreadableIsNeverNewer() {
        XCTAssertFalse(UpdateCheck.isNewer("nightly", than: "0.5.10"))
        XCTAssertFalse(UpdateCheck.isNewer("0.6", than: "dev"))
    }

    func testSkippedVersionIsNotOffered() {
        XCTAssertFalse(UpdateCheck.shouldOffer(latest: "v0.6.0", installed: "0.5.10", skipped: "0.6"))
        XCTAssertTrue(UpdateCheck.shouldOffer(latest: "v0.6.1", installed: "0.5.10", skipped: "0.6"))
        XCTAssertTrue(UpdateCheck.shouldOffer(latest: "v0.6.0", installed: "0.5.10", skipped: nil))
        XCTAssertFalse(UpdateCheck.shouldOffer(latest: "v0.5.10", installed: "0.5.10", skipped: nil))
    }

    func testDue() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(UpdateCheck.isDue(enabled: true, installed: "0.5.10", lastCheck: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(enabled: true, installed: "0.5.10", lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(UpdateCheck.isDue(enabled: true, installed: "0.5.10", lastCheck: now.addingTimeInterval(-UpdateCheck.interval), now: now))
        XCTAssertTrue(UpdateCheck.isDue(enabled: true, installed: "0.5.10", lastCheck: now.addingTimeInterval(3600), now: now))
        XCTAssertFalse(UpdateCheck.isDue(enabled: false, installed: "0.5.10", lastCheck: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(enabled: true, installed: "dev", lastCheck: nil, now: now))
    }

    func testNotifyOncePerVersion() {
        XCTAssertTrue(UpdateCheck.shouldNotify(latest: "0.6", lastNotified: nil))
        XCTAssertFalse(UpdateCheck.shouldNotify(latest: "v0.6", lastNotified: "0.6"))
        XCTAssertTrue(UpdateCheck.shouldNotify(latest: "0.6.1", lastNotified: "0.6"))
    }

    func testAllowedDownloadURL() {
        let repo = "sibawono/WiredDisplay"
        XCTAssertTrue(UpdateCheck.isAllowedDownloadURL(
            URL(string: "https://github.com/sibawono/WiredDisplay/releases/download/v0.5.17/WiredDisplay-0.5.17.dmg")!,
            repository: repo))
        XCTAssertTrue(UpdateCheck.isAllowedDownloadURL(
            URL(string: "https://objects.githubusercontent.com/github-production-release-asset-123/test.dmg")!,
            repository: repo))
        XCTAssertFalse(UpdateCheck.isAllowedDownloadURL(
            URL(string: "http://github.com/sibawono/WiredDisplay/releases/download/v0.5.17/WiredDisplay-0.5.17.dmg")!,
            repository: repo))
        XCTAssertFalse(UpdateCheck.isAllowedDownloadURL(
            URL(string: "https://github.com/evil/WiredDisplay/releases/download/v0.5.17/WiredDisplay-0.5.17.dmg")!,
            repository: repo))
        XCTAssertFalse(UpdateCheck.isAllowedDownloadURL(
            URL(string: "https://example.com/WiredDisplay.dmg")!,
            repository: repo))
    }

    func testParseTeamIdentifier() {
        let signed = """
        Executable=/Applications/WiredDisplayHost.app/Contents/MacOS/WiredDisplayHost
        Identifier=app.wireddisplay.host
        TeamIdentifier=ABCDE12345
        """
        XCTAssertEqual(UpdateCheck.parseTeamIdentifier(fromCodesignOutput: signed), "ABCDE12345")

        let adhoc = """
        Identifier=app.wireddisplay.host
        TeamIdentifier=not set
        """
        XCTAssertNil(UpdateCheck.parseTeamIdentifier(fromCodesignOutput: adhoc))
        XCTAssertNil(UpdateCheck.parseTeamIdentifier(fromCodesignOutput: ""))
    }
}
