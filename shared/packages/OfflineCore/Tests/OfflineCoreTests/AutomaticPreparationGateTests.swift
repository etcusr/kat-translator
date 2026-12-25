import XCTest
@testable import OfflineCore

final class AutomaticPreparationGateTests: XCTestCase {
    func testSkipReadyCoalesceAndReloadAfterSuccess() {
        var gate = AutomaticPreparationGate()
        XCTAssertFalse(gate.begin(needed: false))
        XCTAssertTrue(gate.begin(needed: true))
        XCTAssertFalse(gate.begin(needed: true))
        gate.newOpportunity()
        XCTAssertFalse(gate.begin(needed: true), "A tab/foreground change must not duplicate native work")
        gate.finish(ready: true)
        XCTAssertFalse(gate.begin(needed: false))
        XCTAssertTrue(gate.begin(needed: true), "A later unload requires new preparation")
        gate.finish(ready: true)
    }

    func testFailureAndCancellationWaitForRealOpportunity() {
        var gate = AutomaticPreparationGate()
        XCTAssertTrue(gate.begin(needed: true))
        gate.finish(ready: false)
        XCTAssertFalse(gate.begin(needed: true))
        gate.newOpportunity()
        XCTAssertTrue(gate.begin(needed: true))
        gate.suppress()
        gate.finish(ready: false)
        XCTAssertFalse(gate.begin(needed: true))
        gate.newOpportunity()
        XCTAssertTrue(gate.begin(needed: true))
    }

    func testInterruptedStartupRecoveryIsBoundedPerModel() {
        XCTAssertEqual(AutomaticPreparationRecovery.decision(model: "A", unfinished: nil, retriedWithLessMemory: nil), .normal)
        XCTAssertEqual(AutomaticPreparationRecovery.decision(model: "A", unfinished: "B", retriedWithLessMemory: "B"), .normal)
        XCTAssertEqual(AutomaticPreparationRecovery.decision(model: "A", unfinished: "A", retriedWithLessMemory: nil), .reducedMemory)
        XCTAssertEqual(AutomaticPreparationRecovery.decision(model: "A", unfinished: "A", retriedWithLessMemory: "A"), .deferUntilUserAction)
    }

    func testReleaseDuringLazyPreparationCannotStartMicrophone() {
        var recording = RecordingStartGate()
        let request = recording.begin()!
        // Hold released while model prepares. Keep the abandoned async
        // attempt in flight until it settles; never start capture on release.
        recording.cancel()
        XCTAssertFalse(recording.isCurrent(request))
        XCTAssertNil(recording.begin())
        XCTAssertFalse(recording.settle(request, succeeded: false))
        XCTAssertNotNil(recording.begin())
    }
}
