import XCTest
@testable import OfflineCore

final class TranslationChunkBoundaryTests: XCTestCase {
    func testCompactChunksKeepNumbersIntactWithoutWordSpaces() throws {
        for (text, number, limit) in [
            ("订单总价123.45元含税请核实", "123.45", 7),
            ("预计到站07:45请提前进站", "07:45", 7),
            ("割引後の金額12,345円です", "12,345", 9),
            ("合計金額١٢٣٫٤٥円確認済み", "١٢٣٫٤٥", 8),
            ("12\u{202F}345 рублей", "12\u{202F}345", 6),
            ("日期2026-12-29请确认", "2026-12-29", 10),
            ("最低气温−12.5度明天", "−12.5", 6),
            ("去程票价€123.45请确认", "€123.45", 7),
            ("現金-1234円です", "-1234", 5),
            ("明天最高+23度", "+23", 5)
        ] {
            let pieces = try TranslationChunks.plan(text, limit: limit, count: { $0.count })
            XCTAssertEqual(pieces.joined(), text)
            XCTAssertTrue(pieces.allSatisfy { !$0.isEmpty && $0.count <= limit })
            XCTAssertTrue(pieces.contains { $0.contains(number) }, "\(pieces)")
            let halves = try TextSegments.bisect(text)
            XCTAssertTrue(halves.0.contains(number) || halves.1.contains(number), text)
        }
    }

    func testCompactChunksRecognizeCJKSentencesWithoutFollowingSpaces() throws {
        for first in ["北京駅です。", "第一句。」", "到了吗？", "请稍等！"] {
            let text = first + "次は上海駅です。"
            let pieces = try TranslationChunks.plan(text, limit: 9, count: { $0.count })
            XCTAssertEqual(pieces, [first, "次は上海駅です。"])
        }
    }

    func testUnavoidableDigitSplitsMatchStreamingAndPreserveHardBreaks() throws {
        let id = "123456789012345"
        var joiner = TranslationJoiner()
        for piece in try TranslationChunks.plan(id, limit: 4, count: { $0.count }) {
            XCTAssertLessThanOrEqual(piece.count, 4)
            XCTAssertEqual(joiner.separator(before: piece), "")
            joiner.append(piece, for: piece)
        }
        XCTAssertEqual(joiner.text, id)
        joiner.skip("\r\n\r\n")
        joiner.skip("\n\n")
        joiner.append("42", for: "\n42 ")
        joiner.append("17", for: "17")
        XCTAssertEqual(joiner.text, id + "\n\n\n\n\n42 17")
    }

    func testPreviewAndFinalUseTranslatedCharactersForSpacing() {
        for (left, right, expected) in [
            ("第一句。", "下一句。", "第一句。下一句。"),
            ("駅に", "着きました。", "駅に着きました。"),
            ("着いた。", "「本当？」", "着いた。「本当？」"),
            ("「行きます。」", "午後3時です。", "「行きます。」午後3時です。"),
            ("预约", "12点。", "预约12点。"),
            ("到着は12", "時です。", "到着は12時です。"),
            ("Hello", ", world!", "Hello, world!"),
            ("تسافر", "؟", "تسافر؟"),
            ("Он сказал «", "привет»", "Он сказал «привет»"),
            ("Встреча (завтра", ")", "Встреча (завтра)"),
            ("가격", "확인", "가격 확인"),
            ("I paid", "12 euros.", "I paid 12 euros."),
            ("12", "34", "12 34"),
            ("产品", "Model A", "产品 Model A")
        ] {
            var joiner = TranslationJoiner()
            joiner.append(left, for: "First. ")
            let preview = TranslationJoiner.preview(right, after: joiner.text, separator: joiner.separator(before: "Next."))
            joiner.append(right, for: "Next.")
            XCTAssertEqual(preview, expected)
            XCTAssertEqual(joiner.text, expected)
        }

        // Source punctuation is not a reliable signal for target word spacing.
        var joiner = TranslationJoiner()
        joiner.append("First.", for: "第一句。")
        joiner.append("Next.", for: "下一句。")
        XCTAssertEqual(joiner.text, "First. Next.")
    }

    func testOverflowRetryKeepsHardBreaksInPreviewAndFinal() throws {
        for separator in ["\n", "\n\n", "\r\n\r\n"] {
            var work = TranslationWork(pieces: ["第一句" + separator + "第二句。"])
            try work.splitCurrent()
            var joiner = TranslationJoiner()
            while let source = work.current {
                let output = source.trimmingCharacters(in: .whitespacesAndNewlines)
                let preview = TranslationJoiner.preview(output, after: joiner.text, separator: joiner.separator(before: source))
                joiner.append(output, for: source)
                XCTAssertEqual(preview, joiner.text)
                work.completeCurrent()
            }
            XCTAssertEqual(joiner.text, "第一句" + String(repeating: "\n", count: separator.count) + "第二句。")
        }
    }

    func testRetryBesideSpaceKeepsWordsAndRepeatedNumbersIntact() throws {
        for text in ["Price: 42", "Сумма: 42", "Prêté: 42", "123 123 123", "12\n12\n12"] {
            var joiner = TranslationJoiner()
            for piece in try TextSegments.split(text, fits: { $0.count <= 6 }) {
                let output = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                if output.isEmpty { joiner.skip(piece) } else { joiner.append(output, for: piece) }
            }
            XCTAssertEqual(joiner.text, text)
        }
    }

    func testIsolatedNumericSeparatorBetweenSingleDigitRetries() {
        for input in ["12/34", "١٢٫٣٤", "١٢٬٣٤٥"] {
            var joiner = TranslationJoiner()
            for glyph in input {
                let piece = String(glyph)
                let preview = TranslationJoiner.preview(piece, after: joiner.text, separator: joiner.separator(before: piece))
                joiner.append(piece, for: piece)
                XCTAssertEqual(preview, joiner.text)
            }
            XCTAssertEqual(joiner.text, input)
        }
    }

    func testShortNumericContextFallsBackToOuterEdges() throws {
        let input = "X123.45Y"
        let parts = try TextSegments.split(input) { $0.count <= 6 }
        XCTAssertEqual(parts.joined(), input)
        XCTAssertTrue(parts.contains("123.45"))
    }
}
