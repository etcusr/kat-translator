import XCTest
@testable import OfflineCore

final class OpusModelTests: XCTestCase {
    func testFourLanguagesAndSixDirectDirections() throws {
        XCTAssertEqual(Set(TranslationLanguage.supported(by: .opusBig).map(\.id)), ["en", "ru", "uk", "be"])
        for id in ["ru", "uk", "be"] {
            let language = try XCTUnwrap(SpeechLanguage(rawValue: id))
            XCTAssertTrue(TranslationModel.opusBig.supports(source: .english, target: language))
            XCTAssertTrue(TranslationModel.opusBig.supports(source: language, target: .english))
        }
        XCTAssertFalse(TranslationModel.opusBig.supports(source: .russian, target: try XCTUnwrap(SpeechLanguage(rawValue: "uk"))))
        XCTAssertFalse(TranslationModel.opusBig.supports(source: .english, target: .chinese))
        XCTAssertFalse(LanguageSelection(sourceID: "ru", targetID: "be").connected(to: .opusBig))
    }
    func testSelectionRestoresWithoutChangingDefault() {
        XCTAssertEqual(TranslationModel.restoredSelection(TranslationModel.opusBig.rawValue), .opusBig)
        XCTAssertEqual(TranslationModel.restoredSelection(nil), .index9B)
        XCTAssertTrue(TranslationModel.selectable.contains(.opusBig))
        XCTAssertFalse(TranslationModel.opusBig.requiresGemmaTerms)
    }
    func testSentenceAndBudgetSplittingPreservesAllSourceText() throws {
        let text = "First sentence. Second sentence!\n\nНова сторінка. Інше речення.\n\nБеларускі тэкст. Яшчэ сказ."
        let parts = try OpusTextSegments.split(text) { $0.count <= 20 }
        XCTAssertEqual(parts.joined(), text)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 20 })
        XCTAssertTrue(parts.contains { $0.hasPrefix("\n\n") })
    }
    func testLargeUnbrokenTextIsNeverTruncated() throws {
        let text = String(repeating: "世界", count: 1_000)
        let parts = try OpusTextSegments.split(text) { $0.count <= 100 }
        XCTAssertEqual(parts.joined(), text)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 100 })
    }
    func testReadyBatchRetriesOnlyLimitedPieceAndPreservesOrder() throws {
        let texts = ["Retry words. Kept sentence.\n\nLast paragraph.", "Other block."]
        var calls: [[String]] = [], updates: [Int: [TranslationProgress]] = [:], finished: [Int] = []
        let result = try OpusTextSegments.translateReady(texts: texts, batchLimit: 8, count: { $0.utf8.count + 1 },
            run: { inputs in
                calls.append(inputs)
                return inputs.map { $0 == "Retry words." ? .limit : .translated($0.uppercased()) }
            }, checkCancellation: {}, progress: { updates[$0, default: []].append($1) },
            completed: { index, _ in finished.append(index) })
        XCTAssertEqual(result.map(\.text), texts.map { $0.uppercased() })
        XCTAssertEqual(result.map(\.fragments), [4, 1])
        XCTAssertEqual(finished, [0, 1])
        XCTAssertEqual(calls.flatMap { $0 }.filter { $0 == "Kept sentence." }.count, 1)
        XCTAssertEqual(calls.flatMap { $0 }.filter { $0 == "Last paragraph." }.count, 1)
        XCTAssertEqual(calls.flatMap { $0 }.filter { $0 == "Other block." }.count, 1)
        XCTAssertTrue(calls.allSatisfy { $0.count <= 8 && $0.reduce(0) { $0 + $1.utf8.count + 1 } <= 960 })
        for (index, text) in texts.enumerated() {
            let progress = try XCTUnwrap(updates[index])
            XCTAssertTrue(progress.allSatisfy { $0.totalCharacters == text.count })
            XCTAssertTrue(zip(progress, progress.dropFirst()).allSatisfy { pair in pair.0.completedCharacters <= pair.1.completedCharacters && pair.0.revision <= pair.1.revision })
            XCTAssertEqual(progress.last?.fraction, 1)
        }
    }

    func testReadyBatchHonorsTokenBudgetAndCancellation() throws {
        let texts = ["Alpha.", "Bravo.", "Charlie.", "Delta.", "Echo."]
        var groups: [Int] = []
        let result = try OpusTextSegments.translateReady(texts: texts, batchLimit: 8, count: { _ in 400 },
            run: { inputs in groups.append(inputs.count); return inputs.map { .translated($0) } },
            checkCancellation: {}, progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(groups, [2, 2, 1], "The aggregate token budget applies even below the item-count limit")
        XCTAssertEqual(result.map(\.text), texts)
        var cancelled = false, committed = 0, progress: [TranslationProgress] = []
        XCTAssertThrowsError(try OpusTextSegments.translateReady(texts: texts, batchLimit: 8, count: { _ in 1 },
            run: { inputs in cancelled = true; return inputs.map { _ in .translated("discard this batch") } },
            checkCancellation: { if cancelled { throw CancellationError() } },
            progress: { _, value in progress.append(value) }, completed: { _, _ in committed += 1 })) { error in
                XCTAssertTrue(error is CancellationError)
            }
        XCTAssertEqual(committed, 0)
        XCTAssertTrue(progress.allSatisfy { $0.completedCharacters == 0 })
    }

}
