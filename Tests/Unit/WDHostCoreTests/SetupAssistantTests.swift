import WDHostCore
import XCTest

final class SetupAssistantTests: XCTestCase {
    private func readiness(screen: Bool = true, access: Bool = true, mic: Bool = true,
                           audio: AudioDriverSetup.Status = .installed,
                           touchID: TouchIDSetup.Status = .installed, key: Bool = true,
                           camera: SetupReadiness.Camera = .ready) -> SetupReadiness {
        SetupReadiness(screenRecording: screen, accessibility: access, microphone: mic,
                       audioDriver: audio, touchID: touchID, touchIDKeyEnrolled: key, camera: camera)
    }

    func testStepOrderAndSkippable() {
        XCTAssertEqual(SetupStep.allCases, [.welcome, .connection, .permissions, .audioDriver, .touchID, .camera, .done])
        XCTAssertNil(SetupStep.welcome.previous)
        XCTAssertNil(SetupStep.done.next)
        XCTAssertEqual(SetupStep.welcome.next, .connection)
        XCTAssertEqual(SetupStep.connection.next, .permissions)
        XCTAssertTrue(readiness(screen: false).isReady(.connection))
        XCTAssertEqual(SetupStep.allCases.filter(\.isSkippable), [.audioDriver, .touchID, .camera])
    }

    func testEachPermissionCounts() {
        XCTAssertTrue(readiness().permissionsReady)
        XCTAssertFalse(readiness(screen: false).permissionsReady)
        XCTAssertFalse(readiness(access: false).permissionsReady)
        XCTAssertFalse(readiness(mic: false).permissionsReady)
    }

    func testOnlyFullyInstalledCountsAsReady() {
        XCTAssertFalse(readiness(audio: .outdated).isReady(.audioDriver))
        XCTAssertFalse(readiness(audio: .notLoaded).isReady(.audioDriver))
        XCTAssertFalse(readiness(touchID: .keyChanged).isReady(.touchID))
        XCTAssertFalse(readiness(touchID: .partial(missing: [.key])).isReady(.touchID))
        XCTAssertFalse(readiness(camera: .obsInstalled).isReady(.camera))
        XCTAssertTrue(readiness().everythingReady)
    }

    func testShowsAtLaunchOnlyUntilSeenAndWhileSomethingIsMissing() {
        let missing = readiness(audio: .notInstalled)
        XCTAssertTrue(SetupAssistantLaunch.shouldShow(seenVersion: 0, readiness: missing))
        XCTAssertFalse(SetupAssistantLaunch.shouldShow(seenVersion: SetupAssistantLaunch.currentVersion, readiness: missing))
        XCTAssertFalse(SetupAssistantLaunch.shouldShow(seenVersion: 0, readiness: readiness()))
    }

    func testTouchIDInstallNeedsTheIPadKey() {
        XCTAssertFalse(readiness(touchID: .notInstalled, key: false).canInstallTouchID)
        XCTAssertTrue(readiness(touchID: .notInstalled, key: true).canInstallTouchID)
    }
}
