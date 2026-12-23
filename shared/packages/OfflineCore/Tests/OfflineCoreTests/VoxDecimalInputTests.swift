import XCTest
@testable import OfflineCore

final class VoxDecimalInputTests: XCTestCase {
    func testOnlyCompleteRussianEnglishExplicitSingleAmount() {
        let cases = [
            ("В баке 2 345,678 л.", "В баке 2345,678 л."),
            ("Масса станка 1 205,005 кг.", "Масса станка 1205,005 кг."),
            ("Расстояние 4\u{00A0}012,345 м.", "Расстояние 4012,345 м."),
            ("Стоимость 1\u{202F}234\u{202F}567,890 EUR.", "Стоимость 1234567,890 EUR."),
            ("От отметки -2 001,234 м.", "От отметки -2001,234 м.")
        ]
        for (original, prepared) in cases {
            XCTAssertEqual(VoxDecimalInput.prepare(original, source: .russian, target: .english), prepared)
            XCTAssertEqual(VoxDecimalInput.prepare(prepared, source: .russian, target: .english), prepared)
            XCTAssertEqual(VoxDecimalInput.prepare(original, source: .russian, target: .lang_vi), original)
            XCTAssertEqual(VoxDecimalInput.prepare(original, source: .english, target: .russian), original)
            XCTAssertEqual(VoxDecimalInput.prepare(original, source: .russian, target: .english, completeInput: false), original)
        }
        for original in ["1 234,567", "1 234,56 кг", "1 234.567 кг", "01 234,567 кг",
                         "12 34 567,890 кг", "12  345,678 кг", "3 1 234,567 кг",
                         "2\n345,678 кг", "2\t345,678 кг", "A1 234,567 кг",
                         "№ 1 234,567 кг", "Код: 1 234,567 кг", "1 234,567 кг/с",
                         "1 234,567 мс", "1 234,567 м²", "Две цифры 1 234,567 кг и 7 кг",
                         "Вес 1 234,567 кг и 2 345,678 кг", "Номер 934,123"] {
            XCTAssertEqual(VoxDecimalInput.prepare(original, source: .russian, target: .english), original)
        }
    }
}
