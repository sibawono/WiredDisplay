import XCTest
import WDHostCore

final class WiFiConnectionPriorityTests: XCTestCase {
    private let routerOnly = WiFiConnectionPriority.Candidate(id: "first-by-name", hasDirectLink: false)
    private let direct = WiFiConnectionPriority.Candidate(id: "second-by-name", hasDirectLink: true)

    func testRouterPeerDiscoveredLongAfterBrowserStartupStillGetsDirectGrace() {
        let peerDiscoveredAt = 120.0
        XCTAssertTrue(WiFiConnectionPriority.shouldWaitForDirect([routerOnly], elapsed: 120.1 - peerDiscoveredAt))
        XCTAssertFalse(WiFiConnectionPriority.shouldWaitForDirect([routerOnly], elapsed: 123.0 - peerDiscoveredAt))
    }

    func testReconnectGetsItsOwnDiscoveryGrace() {
        XCTAssertFalse(WiFiConnectionPriority.shouldWaitForDirect([routerOnly], elapsed: 8))
        XCTAssertTrue(WiFiConnectionPriority.shouldWaitForDirect([routerOnly], elapsed: 0))
    }

    func testOneDirectPeerIsEnoughToStartWithoutWaitingForRouterPeers() {
        XCTAssertFalse(WiFiConnectionPriority.shouldWaitForDirect([routerOnly, direct], elapsed: 0.1))
        XCTAssertFalse(WiFiConnectionPriority.shouldWaitForDirect([], elapsed: 0))
    }

    func testEveryDirectAttemptPrecedesAnyRouterFallback() {
        let anotherDirect = WiFiConnectionPriority.Candidate(id: "third-by-name", hasDirectLink: true)
        let attempts = WiFiConnectionPriority.attempts(for: [routerOnly, direct, anotherDirect])
        XCTAssertEqual(attempts.map(\.peerID), [direct.id, anotherDirect.id, routerOnly.id, direct.id, anotherDirect.id])
        XCTAssertEqual(attempts.map(\.direct), [true, true, false, false, false])
    }

    func testRouterFallbackRemainsAvailableWhenDirectIsAbsentOrFails() {
        let routerAttempts = WiFiConnectionPriority.attempts(for: [routerOnly])
        XCTAssertEqual(routerAttempts.map(\.peerID), [routerOnly.id])
        XCTAssertEqual(routerAttempts.map(\.direct), [false])

        let directAttempts = WiFiConnectionPriority.attempts(for: [direct])
        XCTAssertEqual(directAttempts.map(\.peerID), [direct.id, direct.id])
        XCTAssertEqual(directAttempts.map(\.direct), [true, false])
    }
}
