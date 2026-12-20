import XCTest
@testable import OfflineCore
final class SpeechSilenceLimiterTests: XCTestCase {
    @MainActor func testSupertonicOpeningKeepsTextAndAvoidsShortAndUnevenFragments() async throws {
        for text in ["Please do not cancel my order. I will pick it up tomorrow.",
                     "Пожалуйста, не отменяйте мой заказ. Я заберу его завтра.",
                     "Der Zug fährt morgen um zehn ab. Wir sehen uns dann."] {
            let pieces = try XCTUnwrap(SpeechPreparation.openingSentences(text))
            XCTAssertEqual(pieces.count, 2)
            XCTAssertEqual(pieces.joined(), text)
            XCTAssertTrue(pieces[0].trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("."))
        }
        for text in ["", "Thanks.", "Yes. This sentence is much longer than the first one.",
                     "This is short. The following sentence would take much longer to prepare.",
                     "The last train leaves at 10.30 tomorrow morning.", "Please contact Dr. Smith today.",
                     "The last train leaves tomorrow at ten.", String(repeating: "A", count: 100) + ". Another one."] {
            XCTAssertNil(SpeechPreparation.openingSentences(text), text)
        }
    }

    func testLongPauseBecomesOneSecondWithoutLosingSpeech() {
        let source = [Float](repeating: 0.4, count: 1000) + [Float](repeating: 0, count: 3000) + [Float](repeating: -0.4, count: 1000)
        let result = SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000))
        XCTAssertEqual(result.samples.count, 3000)
        XCTAssertEqual(Array(result.samples.prefix(1000)), [Float](repeating: 0.4, count: 1000))
        XCTAssertEqual(Array(result.samples.suffix(1000)), [Float](repeating: -0.4, count: 1000))
    }
    func testNaturalPauseAndQuietButAudibleSpeechArePreserved() {
        let source = [Float](repeating: 0.004, count: 2000) + [Float](repeating: 0, count: 600) + [Float](repeating: 0.1, count: 1000)
        XCTAssertEqual(SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000)).samples, source)
    }
    func testEdgePaddingIsBoundedForConsecutiveFragments() {
        let source = [Float](repeating: 0, count: 2000) + [Float](repeating: 0.2, count: 1000) + [Float](repeating: 0, count: 2000)
        XCTAssertEqual(SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000)).samples.count, 1160)
    }
}
