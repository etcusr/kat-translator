import XCTest
import Observation
@testable import OfflineCore

final class VoiceReadingScrollStateTests: XCTestCase {
    func testReadingDownHidesAndReadingUpRestoresControl() {
        var state = VoiceReadingScrollState()
        state.update(offset: 230, userScrolling: false) // auto-scroll to the translation
        XCTAssertFalse(state.isHidden)
        state.update(offset: 242, userScrolling: true)
        XCTAssertFalse(state.isHidden) // small incidental movement
        state.update(offset: 260, userScrolling: true)
        XCTAssertTrue(state.isHidden)
        state.update(offset: 255, userScrolling: true)
        XCTAssertTrue(state.isHidden) // no flicker on a tiny reverse movement
        state.update(offset: 230, userScrolling: true)
        XCTAssertFalse(state.isHidden)
    }

    func testLayoutChangesDoNotToggleAndTopRestoresControl() {
        var state = VoiceReadingScrollState()
        state.update(offset: 0, userScrolling: false)
        state.update(offset: 100, userScrolling: true)
        XCTAssertTrue(state.isHidden)
        state.update(offset: 45, userScrolling: false) // viewport or text changes
        XCTAssertTrue(state.isHidden)
        state.update(offset: 0, userScrolling: true)
        XCTAssertFalse(state.isHidden)
    }
}

final class VoiceReadingScrollPresentationTests: XCTestCase {
    private final class ChangeCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); defer { lock.unlock() }; value += 1 }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    func testScrollSamplesNotifyOnlyWhenControlVisibilityChanges() {
        let presentation = VoiceReadingScrollPresentation()
        let count = ChangeCount()
        withObservationTracking { _ = presentation.isHidden } onChange: { count.increment() }
        presentation.update(offset: 230, hasResults: true)
        presentation.setInteracting(true)
        for offset in 231...247 { presentation.update(offset: Double(offset), hasResults: true) }
        XCTAssertEqual(count.count, 0)
        presentation.update(offset: 248, hasResults: true)
        XCTAssertTrue(presentation.isHidden)
        XCTAssertEqual(count.count, 1)
        withObservationTracking { _ = presentation.isHidden } onChange: { count.increment() }
        for offset in 249...500 { presentation.update(offset: Double(offset), hasResults: true) }
        XCTAssertEqual(count.count, 1, "no invalidation on same-direction scrolling")
        for offset in stride(from: 499, through: 473, by: -1) {
            presentation.update(offset: Double(offset), hasResults: true)
        }
        XCTAssertTrue(presentation.isHidden)
        XCTAssertEqual(count.count, 1)
        presentation.update(offset: 472, hasResults: true)
        XCTAssertFalse(presentation.isHidden)
        XCTAssertEqual(count.count, 2)
        withObservationTracking { _ = presentation.isHidden } onChange: { count.increment() }
        presentation.setInteracting(false)
        presentation.update(offset: 100, hasResults: true)
        presentation.reset()
        XCTAssertEqual(count.count, 2, "layout and redundant reset do not invalidate")
    }

    func testSlowHighRefreshScrollStillHidesAndRestoresControl() {
        let presentation = VoiceReadingScrollPresentation()
        presentation.update(offset: 100, hasResults: true)
        presentation.setInteracting(true)
        for step in 1...100 { presentation.update(offset: 100 + Double(step) * 0.2, hasResults: true) }
        XCTAssertTrue(presentation.isHidden, "Subpixel samples must accumulate deliberate travel")
        for step in 1...150 { presentation.update(offset: 120 - Double(step) * 0.2, hasResults: true) }
        XCTAssertFalse(presentation.isHidden)
    }

    func testNewResultResetDoesNotInheritAnOldDeceleration() {
        let presentation = VoiceReadingScrollPresentation()
        presentation.setInteracting(true)
        presentation.update(offset: 0, hasResults: true)
        presentation.update(offset: 100, hasResults: true)
        XCTAssertTrue(presentation.isHidden)
        presentation.reset()
        presentation.update(offset: 10, hasResults: true)
        presentation.update(offset: 150, hasResults: true)
        XCTAssertFalse(presentation.isHidden, "Programmatic reveal after reset must not inherit stale user scrolling")
        presentation.setInteracting(true)
        presentation.update(offset: 190, hasResults: true)
        XCTAssertTrue(presentation.isHidden)
    }

    func testResetAndPassiveScrollPreserveExistingPolicy() {
        let presentation = VoiceReadingScrollPresentation()
        presentation.update(offset: 0, hasResults: true)
        presentation.setInteracting(true)
        presentation.update(offset: 100, hasResults: false)
        XCTAssertFalse(presentation.isHidden)
        presentation.update(offset: 130, hasResults: true)
        XCTAssertTrue(presentation.isHidden)
        presentation.setInteracting(false)
        presentation.update(offset: 0, hasResults: true)
        XCTAssertTrue(presentation.isHidden)
        presentation.reset()
        XCTAssertFalse(presentation.isHidden)
    }
}
