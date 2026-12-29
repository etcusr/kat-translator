import XCTest
@testable import OfflineCore

final class ImageTextLayoutTests: XCTestCase {
    private func line(_ text: String, _ y: Double, x: Double = 0.02, width: Double = 0.9, height: Double = 0.18) -> ImageTextBlock {
        ImageTextBlock(text: text, box: ImageTextBox(x: x, y: y, width: width, height: height))
    }
    func testUppercaseCaptionAmongLabelsDetectsLanguageWithoutChangingText() throws {
        let lines = [line("Diario local 12h", 0.01), line("EL PUEBLO DEL NORTE", 0.25),
                     line("LOS VIAJEROS QUE VIVEN EN LA CAPITAL", 0.50), line("25.4K", 0.80)]
        XCTAssertEqual(ImageTextLayout.language(in: lines, pair: nil), .spanish)
        XCTAssertEqual(ImageTextLayout.language(in: lines, pair: try XCTUnwrap(LanguagePair(.russian, .spanish))), .spanish)
        XCTAssertNil(ImageTextLayout.language(in: lines, pair: try XCTUnwrap(LanguagePair(.russian, .english))))
        XCTAssertNil(ImageTextLayout.language(in: [line("125.5K", 0.1)], pair: nil))
        XCTAssertEqual(lines[1].text, "EL PUEBLO DEL NORTE")
    }

    func testOnlyCloseCentredCaptionLinesAreJoined() throws {
        let a = line("LOS VIAJEROS QUE VIVEN", 0.52, x: 0.21, width: 0.58, height: 0.045)
        let b = line("EN LA CAPITAL", 0.57, x: 0.255, width: 0.49, height: 0.045)
        let result = ImageTextLayout.paragraphs([b, a])
        XCTAssertEqual(result.map(\.text), ["LOS VIAJEROS QUE VIVEN EN LA CAPITAL"])
        XCTAssertEqual(try XCTUnwrap(result.first).box.height, 0.095, accuracy: 0.001)
        for other in [line("EN LA CAPITAL", 0.61, x: 0.255, width: 0.49, height: 0.045),
                      line("En la capital", 0.57, x: 0.255, width: 0.49, height: 0.045),
                      line("EN LA CAPITAL", 0.57, x: 0.36, width: 0.49, height: 0.045),
                      line("EN LA CAPITAL", 0.57, x: 0.255, width: 0.49, height: 0.026)] {
            XCTAssertEqual(ImageTextLayout.paragraphs([a, other]).count, 2)
        }
    }

    func testOverlayPreservesRegionsAndOnlyAppliesUnambiguousEdits() throws {
        let blocks = [
            TranslatedImageBlock(original: "A", translation: "первый", box: line("A", 0.1).box),
            TranslatedImageBlock(original: "B", translation: "  ", box: line("B", 0.4).box),
            TranslatedImageBlock(original: "C", translation: "второй", box: line("C", 0.7).box)
        ]
        let edits = try XCTUnwrap(ImageTextLayout.applyingEdits("Один\r\n\r\nДва", to: blocks))
        XCTAssertEqual(edits.map(\.box), blocks.map(\.box))
        XCTAssertEqual(edits.map(\.original), blocks.map(\.original))
        XCTAssertEqual(ImageTextLayout.plainText(edits), "Один\n\nДва")
        XCTAssertEqual(ImageTextLayout.applyingEdits(nil, to: blocks)?.map(\.translation), blocks.map(\.translation))
        XCTAssertNil(ImageTextLayout.applyingEdits("joined", to: blocks))
        XCTAssertNil(ImageTextLayout.applyingEdits("1\n\n2\n\n3", to: blocks))
        XCTAssertNil(ImageTextLayout.applyingEdits("1\n\n ", to: blocks))
        XCTAssertEqual(ImageTextLayout.plainText(blocks), "первый\n\nвторой")
    }
    func testNarrowBannerKeepsEntireWrappedSentence() {
        let rows = [line("A museum opened in 2022", 0.30), line("and brings together art,", 0.50), line("science and technology.", 0.70, width: 0.6)]
        let result = ImageTextLayout.paragraphs(rows)
        XCTAssertEqual(result.map(\.text), ["A museum opened in 2022 and brings together art, science and technology."])
        XCTAssertEqual(result.first?.box.height ?? 0, 0.58, accuracy: 0.001)
    }
    func testHeadingAndParagraphGapStaySeparate() {
        let rows = [line("Museum notes", 0.02, width: 0.3, height: 0.08), line("The museum has two floors.", 0.2, height: 0.08), line("Tickets are sold upstairs.", 0.3, height: 0.08), line("Opening hours are seasonal.", 0.6, height: 0.08)]
        XCTAssertEqual(ImageTextLayout.paragraphs(rows).map(\.text), ["Museum notes", "The museum has two floors. Tickets are sold upstairs.", "Opening hours are seasonal."])
    }
    func testColumnsDoNotMerge() {
        let rows = [line("Left column", 0.1, width: 0.4, height: 0.05), line("Right column", 0.1, x: 0.55, width: 0.4, height: 0.05), line("Left next row", 0.17, width: 0.4, height: 0.05), line("Right next row", 0.17, x: 0.55, width: 0.4, height: 0.05)]
        let result = ImageTextLayout.paragraphs(rows)
        XCTAssertFalse(result.contains { $0.text.contains("Left") && $0.text.contains("Right") })
    }
    func testListItemsRemainSeparate() {
        for marker in ["•", "-", "1.", "2)"] {
            let result = ImageTextLayout.paragraphs([line(marker + " First item", 0.2), line(marker + " Second item", 0.4)])
            XCTAssertEqual(result.count, 2)
        }
    }
    func testListMarkersSurviveOCRWithoutSpaces() {
        for (first, second) in [("•Кофе", "•Чай"), ("А) Кофе", "Б) Чай"), ("1)Coffee", "2)Tea"), ("– Кофе", "– Чай")] {
            let result = ImageTextLayout.paragraphs([line(first, 0.2), line(second, 0.4)])
            XCTAssertEqual(result.map(\.text), [first, second])
        }
        for amount in ["−2.50 °C", "-3.5 °C", "1.25 EUR"] {
            let result = ImageTextLayout.paragraphs([line("Value:", 0.2), line(amount, 0.4)])
            XCTAssertEqual(result.map(\.text), ["Value: " + amount])
        }
    }

    func testFontSizeChangeDoesNotAbsorbHeading() {
        XCTAssertEqual(ImageTextLayout.paragraphs([line("A heading", 0.1, height: 0.15), line("Body text", 0.27, height: 0.07)]).count, 2)
    }
    func testLongParagraphIsNotSplitAtArbitraryCharacterLimit() {
        let a = String(repeating: "word ", count: 60).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(ImageTextLayout.paragraphs([line(a, 0.2), line(a, 0.4)]).map(\.text), [a + " " + a])
    }
    func testDisplayRemovesOCRAndModelWhitespaceInsideEachParagraph() {
        let box = ImageTextBox(x: 0, y: 0, width: 1, height: 1)
        let blocks = [TranslatedImageBlock(original: "", translation: "  Heading \n", box: box), TranslatedImageBlock(original: "", translation: "  A sentence\n\n    continues\t here.  ", box: box)]
        XCTAssertEqual(ImageTextLayout.plainText(blocks), "Heading\n\nA sentence continues here.")
    }
    func testInsetQuoteDoesNotJoinTheArticle() {
        let result = ImageTextLayout.paragraphs([line("Quoted source...", 0.1, x: 0.044, height: 0.02), line("The article begins here.", 0.124, x: 0.022, height: 0.02)])
        XCTAssertEqual(result.map(\.text), ["Quoted source...", "The article begins here."])
    }
    func testGlyphHeightVariationDoesNotOrphanWrappedLines() {
        let result = ImageTextLayout.paragraphs([line("The report describes", 0.10, height: 0.02), line("changes across the", 0.124, height: 0.014), line("country.", 0.144, width: 0.3, height: 0.023)])
        XCTAssertEqual(result.map(\.text), ["The report describes changes across the country."])
    }
    func testShortFinalWordWithOnlyLowercaseGlyphsStaysInParagraph() {
        // OCR measures ink bounds: ascenders/descenders can make the preceding
        // line almost twice as tall as a short word made of lowercase glyphs.
        for smallHeight in [0.013, 0.014, 0.016] {
            let result = ImageTextLayout.paragraphs([
                line("Visitors must remain at a", 0.1, height: 0.025),
                line("distance.", 0.127, width: 0.17, height: smallHeight),
                line("21:00", 0.129, x: 0.8, width: 0.1, height: 0.017),
                line("A separate article starts here.", 0.2, height: 0.022)
            ])
            XCTAssertEqual(result.map(\.text), ["Visitors must remain at a distance.", "21:00", "A separate article starts here."])
        }
    }
    func testSeparateArticlesAndFooterStaySeparate() {
        let result = ImageTextLayout.paragraphs([line("First article continues", 0.1, height: 0.02), line("on another line.", 0.125, width: 0.5, height: 0.02), line("20:41", 0.126, x: 0.8, width: 0.1, height: 0.015), line("Second article begins", 0.22, height: 0.02), line("with a different subject.", 0.245, height: 0.02)])
        XCTAssertEqual(result.map(\.text), ["First article continues on another line.", "20:41", "Second article begins with a different subject."])
    }
    func testCJKWrappedTextDoesNotAcquireSpaces() {
        XCTAssertEqual(ImageTextLayout.paragraphs([line("博物館は", 0.2), line("毎日開いています。", 0.4)]).map(\.text), ["博物館は毎日開いています。"])
    }

    private struct Observations: Decodable {
        struct Raw: Decodable {
            let text: String
            let x, y, w, h: Double
            var block: ImageTextBlock { ImageTextBlock(text: text, box: ImageTextBox(x: x, y: y, width: w, height: h)) }
        }
        let id: String
        let mode: ImageReadingOrderValue
        let raw: [Raw]
        let expected: [String]?
    }
    private enum ImageReadingOrderValue: String, Decodable {
        case standard, table, columns
        var order: ImageReadingOrder { ImageReadingOrder(rawValue: rawValue)! }
    }

    func testStructuredVisionObservationsAndPermutations() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "structured-ocr-observations", withExtension: "json"))
        let cases = try JSONDecoder().decode([Observations].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 12)
        for fixture in cases {
            let blocks = fixture.raw.map(\.block)
            XCTAssertNil(ImageTextLayout.structuredBlocks(blocks, order: .standard), fixture.id)
            // Deterministic permutations of the exact native Vision observations.
            for shift in blocks.indices {
                let rotated = Array(blocks.dropFirst(shift)) + Array(blocks.prefix(shift))
                for input in [rotated, Array(rotated.reversed())] {
                    let result = ImageTextLayout.structuredBlocks(input, order: fixture.mode.order)
                    if let expected = fixture.expected {
                        let found = try XCTUnwrap(result, fixture.id)
                        XCTAssertEqual(found.map(\.text), expected, fixture.id)
                        XCTAssertEqual(found.count, input.count, fixture.id)
                        var unmatched = input
                        for block in found {
                            let index = try XCTUnwrap(unmatched.firstIndex(of: block), fixture.id)
                            unmatched.remove(at: index)
                        }
                        XCTAssertTrue(unmatched.isEmpty)
                    } else { XCTAssertNil(result, fixture.id) }
                }
            }
        }
    }

    func testTwoCellShortGridPreservesAllBoxesAndOrder() throws {
        let grid = [
            line("Coffee", 0.10, x: 0.09, width: 0.19, height: 0.055),
            line("Tea", 0.11, x: 0.60, width: 0.10, height: 0.045),
            line("Rice", 0.47, x: 0.09, width: 0.11, height: 0.045),
            line("Coffee", 0.46, x: 0.60, width: 0.19, height: 0.055),
            line("Tea", 0.81, x: 0.09, width: 0.10, height: 0.045),
            line("Bread", 0.80, x: 0.60, width: 0.15, height: 0.055)
        ]
        for input in [grid, Array(grid.reversed()), [grid[3],grid[0],grid[5],grid[1],grid[4],grid[2]]] {
            XCTAssertEqual(ImageTextLayout.shortGridRows(input), grid)
            XCTAssertEqual(ImageTextLayout.structuredBlocks(input, order: .table), grid)
            XCTAssertEqual(ImageTextLayout.structuredBlocks(input, order: .columns), [grid[0],grid[2],grid[4],grid[1],grid[3],grid[5]])
        }
        for replacement in ["Two words", "你好", "שלום", "العربية", String(repeating: "A", count: 33)] {
            var ambiguous = grid
            ambiguous[0] = ImageTextBlock(text: replacement, box: grid[0].box)
            XCTAssertNil(ImageTextLayout.shortGridRows(ambiguous), replacement)
        }
        XCTAssertNil(ImageTextLayout.shortGridRows(grid.dropLast().map { $0 }))
        XCTAssertNil(ImageTextLayout.shortGridRows(grid.map { ImageTextBlock(text: "12", box: $0.box) }))
        var misaligned = grid
        misaligned[3] = line("Coffee", 0.46, x: 0.74, width: 0.19, height: 0.055)
        XCTAssertNil(ImageTextLayout.shortGridRows(misaligned))
        misaligned[3] = line("Coffee", 0.40, x: 0.60, width: 0.19, height: 0.055)
        XCTAssertNil(ImageTextLayout.shortGridRows(misaligned))
    }

    func testExplicitTableRetainsMultiwordNamesWithRightAlignedPrices() {
        let grid = [
            line("Напиток", 0.10, x: 0.06, width: 0.22, height: 0.05),
            line("Цена", 0.09, x: 0.74, width: 0.16, height: 0.05),
            line("Кофе с молоком", 0.31, x: 0.06, width: 0.43, height: 0.05),
            line("1 200 ₽", 0.30, x: 0.62, width: 0.28, height: 0.05),
            line("Зелёный чай", 0.51, x: 0.06, width: 0.37, height: 0.05),
            line("90 ₽", 0.50, x: 0.72, width: 0.18, height: 0.05)
        ]
        for input in [grid, Array(grid.reversed()), [grid[3],grid[1],grid[0],grid[5],grid[4],grid[2]]] {
            XCTAssertEqual(ImageTextLayout.structuredBlocks(input, order: .table), grid)
            XCTAssertNil(ImageTextLayout.structuredBlocks(input, order: .standard))
            XCTAssertNil(ImageTextLayout.shortGridRows(input))
        }
        var invalid = grid
        invalid[5] = line("A second article", 0.50, x: 0.72, width: 0.18, height: 0.05)
        XCTAssertNil(ImageTextLayout.structuredBlocks(invalid, order: .table))
        invalid[5] = line("90 ₽", 0.50, x: 0.55, width: 0.18, height: 0.05)
        XCTAssertNil(ImageTextLayout.structuredBlocks(invalid, order: .table))
        invalid[5] = line("90 ₽", 0.50, x: 0.35, width: 0.55, height: 0.05)
        XCTAssertNil(ImageTextLayout.structuredBlocks(invalid, order: .table))
    }

    func testStructuredLayoutRejectsAmbiguousGeometry() {
        let prose = (0..<6).map { line("Line \($0)", 0.1 + Double($0)*0.1, x: 0.03, width: 0.8, height: 0.04) }
        XCTAssertNil(ImageTextLayout.structuredBlocks(prose, order: .table))
        XCTAssertNil(ImageTextLayout.structuredBlocks(prose, order: .columns))
        let columns = [0.03, 0.55].flatMap { x in
            (0..<4).map { i in line("Text \(x) \(i)", 0.12 + Double(i)*0.1, x: x, width: 0.32, height: 0.04) }
        }
        XCTAssertNotNil(ImageTextLayout.structuredBlocks(columns, order: .columns))
        XCTAssertNil(ImageTextLayout.structuredBlocks(columns, order: .table))
        XCTAssertNil(ImageTextLayout.structuredBlocks(columns + [line("Spanning title", 0.01, width: 0.92, height: 0.04)], order: .columns))
        let rtl = columns.enumerated().map { index, block in index == 0 ? ImageTextBlock(text: "\u{05E9}\u{05DC}\u{05D5}\u{05DD}", box: block.box) : block }
        XCTAssertNil(ImageTextLayout.structuredBlocks(rtl, order: .columns))
        let table = (0..<4).flatMap { i in
            [0.03, 0.34, 0.65].map { x in line("Cell \(i) \(x)", 0.1 + Double(i)*0.12, x: x, width: 0.13, height: 0.04) }
        }
        XCTAssertNotNil(ImageTextLayout.structuredBlocks(table, order: .table))
        var missing = table; missing.remove(at: 4)
        XCTAssertNil(ImageTextLayout.structuredBlocks(missing, order: .table))
        var overlap = table
        overlap[1] = line("Overlapping cell", 0.1, x: 0.08, width: 0.3, height: 0.04)
        XCTAssertNil(ImageTextLayout.structuredBlocks(overlap, order: .table))
        XCTAssertNil(ImageTextLayout.structuredBlocks(table + [table[0]], order: .table))
        XCTAssertNil(ImageTextLayout.structuredBlocks(Array(repeating: table[0], count: 257), order: .table))
    }
}
