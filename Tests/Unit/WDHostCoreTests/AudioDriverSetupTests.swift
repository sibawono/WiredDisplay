import WDHostCore
import XCTest

final class AudioDriverSetupTests: XCTestCase {
    func testNotInstalledWinsEvenWhileStillLoaded() {
        // Removed from disk, coreaudiod not restarted yet.
        XCTAssertEqual(AudioDriverSetup(installed: false, loaded: true, matchesBundled: nil).status, .notInstalled)
        XCTAssertEqual(AudioDriverSetup(installed: false, loaded: false, matchesBundled: false).status, .notInstalled)
    }

    func testOutdatedBeforeNotLoaded() {
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: false, matchesBundled: false).status, .outdated)
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: true, matchesBundled: false).status, .outdated)
    }

    func testNotLoaded() {
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: false, matchesBundled: true).status, .notLoaded)
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: false, matchesBundled: nil).status, .notLoaded)
    }

    func testInstalledWhenUnknownBundledCopy() {
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: true, matchesBundled: true).status, .installed)
        // A development build carries no bundled driver to compare with.
        XCTAssertEqual(AudioDriverSetup(installed: true, loaded: true, matchesBundled: nil).status, .installed)
    }
}
