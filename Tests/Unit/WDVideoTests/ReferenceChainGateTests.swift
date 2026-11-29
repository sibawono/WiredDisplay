import XCTest
@testable import WDVideo

final class ReferenceChainGateTests: XCTestCase {
    func testPassesWhileNotCongested() {
        var gate = ReferenceChainGate()
        XCTAssertEqual(gate.admit(isKeyframe: true, congested: false), .pass)
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: false), .pass)
        XCTAssertFalse(gate.awaitingKeyframe)
    }

    func testDropBlocksDeltaFramesUntilKeyframe() {
        var gate = ReferenceChainGate()
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: true), .dropNeedKeyframe)
        // The link recovered, but this delta frame references the dropped one.
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: false), .dropNeedKeyframe)
        XCTAssertEqual(gate.admit(isKeyframe: true, congested: false), .pass)
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: false), .pass)
    }

    func testDroppedKeyframeKeepsWaiting() {
        var gate = ReferenceChainGate()
        XCTAssertEqual(gate.admit(isKeyframe: true, congested: true), .dropNeedKeyframe)
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: false), .dropNeedKeyframe)
        XCTAssertEqual(gate.admit(isKeyframe: true, congested: false), .pass)
    }

    func testResetClearsWaiting() {
        var gate = ReferenceChainGate()
        _ = gate.admit(isKeyframe: false, congested: true)
        gate.reset()
        XCTAssertEqual(gate.admit(isKeyframe: false, congested: false), .pass)
    }
}
