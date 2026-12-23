import XCTest
@testable import OfflineCore

final class VoxVietnameseStreetTests: XCTestCase {
    func testRestoresClearlyIdentifiedSpellingWithoutChangingAddresses() {
        let cases = [
            ("Идите по адресу: улица Hoàng Diệu, дом 45.", "Hãy đến địa chỉ: 45, đường Hoàng Diowe.", "Hãy đến địa chỉ: 45, đường Hoàng Diệu."),
            ("Аптека находится на улице Hoàng Diệu.", "Nhà thuốc này nằm trên đường Hoàng Diowe.", "Nhà thuốc này nằm trên đường Hoàng Diệu."),
            ("Идите по адресу: улица Trần Hưng Đạo, дом 29.", "Hãy đến địa chỉ: đường Trần Hưng Dao, số 29.", "Hãy đến địa chỉ: đường Trần Hưng Đạo, số 29."),
            ("Аптека на ул. Võ Văn Kiệt.", "Nhà thuốc nằm trên đường Võ Văn Kiet.", "Nhà thuốc nằm trên đường Võ Văn Kiệt."),
            ("Идите на улицу Lý Thường Kiệt, дом 37.", "Đường Lý Thường Kiet, số 12.", "Đường Lý Thường Kiệt, số 12."),
            ("Идите на улицу Nguyễn Huệ.", "Đi đến đường Nguyễn Huệ.", "Đi đến đường Nguyễn Huệ.")
        ]
        for (original, answer, expected) in cases {
            XCTAssertEqual(VoxVietnameseStreet.restore(answer, original: original, source: .russian, target: .lang_vi), expected)
        }
    }

    func testAmbiguityAndOtherLanguagesAreNeverRewritten() {
        let cases = [
            ("Аптека на улице Hoang Dieu.", "Nhà thuốc nằm trên đường Hoang Diowe."),
            ("Аптека на улице Хоанг Зьеу.", "Nhà thuốc nằm trên đường Hoàng Diowe."),
            ("Идите на улицу Hoàng Diệu и улицу Lê Lợi.", "Đường Hoàng Diowe."),
            ("Аптека на улице Hoàng Diệu, рядом с Hotel.", "Đường Hoàng Diowe."),
            ("Аптека на улице Hoàng Diệu.", "Đường Hoàng Diowe và đường Lê Lợi."),
            ("Аптека на улице Hoàng Diệu.", "Đường Nguyễn Huệ."),
            ("Аптека на улице Hoàng Diệu.", "Đường Hoàng Văn Diowe."),
            ("Аптека на улице Hoàng Diệu.", "Hoàng Diowe."),
            ("Аптека на улице Hoàng Diệu.", "Đường Hoàng Lợi."),
            ("Аптека на улице Hoàng Diệu.", "Đường Hoàng Diowe ở gần đây."),
            ("Слова Hoàng Diệu.", "Đường Hoàng Diowe."),
            ("Аптека на улице Hoàng Diệu, а не Lê Lợi.", "Đường Hoàng Diowe.")
        ]
        for (original, answer) in cases {
            XCTAssertEqual(VoxVietnameseStreet.restore(answer, original: original, source: .russian, target: .lang_vi), answer)
        }
        let original = "Аптека на улице Hoàng Diệu."
        let answer = "Đường Hoàng Diowe."
        XCTAssertEqual(VoxVietnameseStreet.restore(answer, original: original, source: .russian, target: .english), answer)
        XCTAssertEqual(VoxVietnameseStreet.restore(answer, original: original, source: .english, target: .lang_vi), answer)
        XCTAssertEqual(VoxVietnameseStreet.restore(answer, original: original, source: .russian, target: .lang_vi, completeInput: false), answer)
    }
}
