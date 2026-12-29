import XCTest
@testable import OfflineCore
final class TextSegmentsTests: XCTestCase {
    func testLongUnicodeInputIsCoveredExactlyOnceWithinBudget() throws {
        let input = "Первое.\n" + String(repeating: "длинное е\u{301} 👩🏽‍💻 ", count: 300) + "<end_of_turn> конец"
        let parts = try TextSegments.split(input) { $0.utf8.count <= 140 }
        XCTAssertGreaterThan(parts.count, 10)
        XCTAssertEqual(parts.joined(), input)
        XCTAssertTrue(parts.allSatisfy { !$0.isEmpty && $0.utf8.count <= 140 })
    }
    func testBudgetDoesNotCutDecimalOrGroupedNumber() throws {
        for (text, number) in [
            ("please leave exactly 123.45 EUR before the visit", "123.45"),
            ("сохранить значение 98.76 мм без округления", "98.76"),
            ("甲乙丙丁戊123.45己庚辛壬癸", "123.45"),
            ("甲乙丙丁戊12,345己庚辛壬癸", "12,345"),
            ("الرقم المحدد ١٢٣.٤٥ وحدة", "١٢٣.٤٥")
        ] {
            let halves = try TextSegments.bisect(text)
            XCTAssertEqual(halves.0 + halves.1, text)
            XCTAssertTrue(halves.0.contains(number) || halves.1.contains(number), text)
            let parts = try TextSegments.split(text) { $0.count <= 30 }
            XCTAssertEqual(parts.joined(), text)
            XCTAssertTrue(parts.contains { $0.contains(number) }, text)
        }
        let clause = try TextSegments.bisect("Please ask them for a refund of 123.45 EUR; then confirm the other details")
        XCTAssertTrue(clause.0.hasSuffix("123.45 EUR;"))
        let ordinary = try TextSegments.bisect("This is step 12. Next comes the review")
        XCTAssertTrue(ordinary.0.hasSuffix("12."))
        let cjk = try TextSegments.bisect("第一段落。下一段落还有一些内容")
        XCTAssertTrue(cjk.0.hasSuffix("。"))
        let dense = try TextSegments.split("12345678901234567890") { $0.count <= 4 }
        XCTAssertEqual(dense.joined(), "12345678901234567890")
        XCTAssertTrue(dense.allSatisfy { $0.count <= 4 })
    }
    func testBudgetProtectsAddressesAndNumberSeparators() throws {
        for (text, token) in [
            ("Visit https://example.com/latest before you buy tickets", "https://example.com/latest"),
            ("Send a copy to first.last@example.org for confirmation", "first.last@example.org"),
            ("Call the agency at 17:30 before the meeting", "17:30"),
            ("See https://example.org/a?user=42 today", "https://example.org/a?user=42"),
            ("Сумма к оплате 1 200,50 евро до пятницы", "1 200,50"),
            ("到站时间定在17:30请准时到达", "17:30"),
            ("התשלום ١٢٣٫٤٥ موعده اليوم", "١٢٣٫٤٥"),
            ("合計金額は١٢٣٫٤٥円となります", "١٢٣٫٤٥"),
            ("集合集合2026-07-14集合体", "2026-07-14"),
            ("The total comes to 1 200 before taxes", "1 200")
        ] {
            let (left, right) = try TextSegments.bisect(text)
            XCTAssertEqual(left + right, text)
            XCTAssertTrue(left.contains(token) || right.contains(token), text)
        }
    }
    func testRetryCanUseOuterEdgesForCompactAmounts() throws {
        for token in ["123.45", "−12.5", "€123.45", "+23", "12 345", "12’345", "2026‑07‑14", "١٢٣٫٤٥"] {
            for input in ["X" + token + "Y", "价" + token + "元", token + "点", "到" + token] {
                let parts = try TextSegments.split(input) { $0.count <= token.count }
                XCTAssertEqual(parts.joined(), input)
                XCTAssertTrue(parts.contains(token), "\(input) → \(parts)")
            }
        }
    }

    func testImpossibleBudgetThrowsInsteadOfLosingText() {
        XCTAssertThrowsError(try TextSegments.split("Я") { $0.utf8.count <= 1 })
    }
    func testDefaultSilenceTimeoutAndSpeechResetsTimer() {
        var monitor = SilenceMonitor()
        XCTAssertFalse(monitor.observe(speech: false, seconds: SilenceMonitor.defaultTimeout - 0.1))
        XCTAssertFalse(monitor.observe(speech: true, seconds: 0.1))
        XCTAssertFalse(monitor.observe(speech: false, seconds: SilenceMonitor.defaultTimeout - 0.1))
        XCTAssertTrue(monitor.observe(speech: false, seconds: 0.1))
        XCTAssertFalse(monitor.observe(speech: false, seconds: 1))
        XCTAssertTrue(monitor.heardSpeech)
        var empty = SilenceMonitor()
        XCTAssertTrue(empty.observe(speech: false, seconds: SilenceMonitor.defaultTimeout))
        XCTAssertFalse(empty.heardSpeech)
    }
    func testCustomSilenceDurationAndInvalidSettings() {
        var long = SilenceMonitor(timeout: 12)
        XCTAssertFalse(long.observe(speech: false, seconds: 5))
        XCTAssertFalse(long.observe(speech: false, seconds: 6.9))
        XCTAssertTrue(long.observe(speech: false, seconds: 0.1))
        var short = SilenceMonitor(timeout: 2)
        XCTAssertFalse(short.observe(speech: false, seconds: 1.9))
        XCTAssertTrue(short.observe(speech: false, seconds: 0.1))
        var invalid = SilenceMonitor(timeout: .nan)
        XCTAssertFalse(invalid.observe(speech: false, seconds: SilenceMonitor.defaultTimeout - 0.1))
        XCTAssertTrue(invalid.observe(speech: false, seconds: 0.1))
        var zero = SilenceMonitor(timeout: 0)
        XCTAssertFalse(zero.observe(speech: false, seconds: 0.9))
        XCTAssertTrue(zero.observe(speech: false, seconds: 0.1))
    }
}
