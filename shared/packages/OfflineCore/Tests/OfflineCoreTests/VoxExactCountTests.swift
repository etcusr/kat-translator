import XCTest
@testable import OfflineCore

final class VoxExactCountTests: XCTestCase {
    func testObservedCorrectionsAndIdempotence() {
        let cases = [
            ("На складе тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse.", "There are 1,023 boxes in the warehouse."),
            ("Команда получила две тысячи пятнадцать баллов.", "The team received 2,150 points.", "The team received 2,015 points."),
            ("На складе тысяча тридцать семь коробок.", "There are 1,370 boxes in the warehouse.", "There are 1,037 boxes in the warehouse."),
            ("В отгрузке одна тысяча пятьдесят две коробки.", "There are 1,520 boxes in the shipment.", "There are 1,052 boxes in the shipment."),
            ("На складе две тысячи сорок две коробки.", "There are 2,42 boxes in the warehouse.", "There are 2,042 boxes in the warehouse."),
            ("В реестре тысяча сорок восемь заявок.", "There are 1,48 applications in the registry.", "There are 1,048 applications in the registry."),
            ("У участника тысяча тридцать четыре балла.", "The participant has 1,340 points.", "The participant has 1,034 points."),
            ("Команда набрала две тысячи двадцать семь баллов.", "The team scored 2,270 points.", "The team scored 2,027 points.")
        ]
        for (original, answer, expected) in cases {
            XCTAssertEqual(VoxExactCount.restore(answer, original: original, source: .russian, target: .english), expected)
            XCTAssertEqual(VoxExactCount.restore(expected, original: original, source: .russian, target: .english), expected)
            XCTAssertEqual(VoxExactCount.mismatch(original, translation: expected, source: .russian, target: .english), false)
            XCTAssertEqual(VoxExactCount.mismatch(original, translation: answer, source: .russian, target: .english), true)
            XCTAssertEqual(VoxExactCount.restore(answer, original: original, source: .russian, target: .english, completeInput: false), answer)
            XCTAssertEqual(VoxExactCount.restore(answer, original: original, source: .russian, target: .lang_vi), answer)
        }
    }
    func testUnsupportedAndCorrectUnchanged() {
        let cases = [
            ("На складе тысяча двадцать три коробки.", "There are 1,023 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробки.", "There are 1,240 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробки.", "There are 1,230 points in the warehouse."),
            ("На складе тысяча двадцать три коробки.", "There are 1,230 boxes and 5 crates."),
            ("На складе тысяча двадцать три коробки.", "There are about 1,230 boxes."),
            ("На складе тысяча двадцать три коробки.", "There are one thousand two hundred thirty boxes."),
            ("На складе тысяча двадцать три коробки.", "In one day 1,230 boxes arrived."),
            ("На складе около тысячи двадцати трёх коробок.", "There are 1,230 boxes in the warehouse."),
            ("На складе не тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse."),
            ("В 2026 году было тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробки и пять ящиков.", "There are 1,230 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробок.", "There are 1,230 boxes in the warehouse."),
            ("На складе тысяча двести тридцать четыре коробки.", "There are 1,324 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробки.\n", "There are 1,230 boxes in the warehouse."),
            ("На складе тысяча двадцать три коробки.", "There are 12,30.5 boxes in the warehouse.")
        ]
        for (original, answer) in cases {
            XCTAssertEqual(VoxExactCount.restore(answer, original: original, source: .russian, target: .english), answer)
        }
    }
}
