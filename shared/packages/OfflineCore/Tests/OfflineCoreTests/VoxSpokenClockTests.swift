import XCTest
@testable import OfflineCore

final class VoxSpokenClockTests: XCTestCase {
    func testRussianHalfHourPreparationIsStrictAndDirectionLimited() {
        let cases = [
            ("Я буду занят до половины третьего.", "Я буду занят до 2:30."),
            ("Мне надо быть дома не позднее половины третьего.", "Мне надо быть дома не позднее 2:30."),
            ("Приходите не раньше половины пятого.", "Приходите не раньше 4:30."),
            ("Не позже полпервого.", "Не позже 12:30."),
            ("Том приехал около половины третьего.", "Том приехал около 2:30."),
            ("Том приехал полтретьего.", "Том приехал в 2:30."),
            ("Встречаемся в половине второго.", "Встречаемся в 1:30."),
            ("Приходите к половине двенадцатого.", "Приходите к 11:30."),
            ("Вернусь в половине первого.", "Вернусь в 12:30."),
            ("Встречаемся около половины восьмого.", "Встречаемся около 7:30."),
            ("Том приехал полчетвёртого.", "Том приехал в 3:30."),
            ("Я буду ждать до половины третьего утра.", "Я буду ждать до 2:30."),
            ("Он приехал полтретьего дня.", "Он приехал в 14:30."),
            ("Не приходите раньше половины пятого вечера.", "Не приходите раньше 16:30.")
        ]
        for (original, normalized) in cases {
            XCTAssertEqual(VoxSpokenClock.prepare(original, source: .russian, target: .english), normalized)
            XCTAssertEqual(VoxSpokenClock.prepare(original, source: .russian, target: .lang_vi), original)
        }
        for text in ["Я съел половину третьего яблока.", "Дошли до половины третьего этажа.",
                     "Я прочитал до половины третьего тома.", "Прочитай не позже половины третьего тома.", "Половина третьего класса ушла.",
                     "Буду занят ещё два с половиной часа.", "Около половины третьего дня путешествия.",
                     "Около половины первого вечера.", "До половины девятого ночи."] {
            XCTAssertEqual(VoxSpokenClock.prepare(text, source: .russian, target: .english), text)
        }
    }

    func testTranslationChunkEndIsNotNecessarilyAClockBoundary() {
        let fragment = "Дошли до половины третьего"
        XCTAssertEqual(VoxSpokenClock.prepare(fragment, source: .russian, target: .english, allowUnpunctuatedEnd: false), fragment)
        XCTAssertEqual(VoxSpokenClock.prepare("До половины третьего.", source: .russian, target: .english, allowUnpunctuatedEnd: false), "До 2:30.")
        XCTAssertEqual(VoxSpokenClock.prepare("до половины третьего", source: .russian, target: .english), "до 2:30")
    }

    func testAdvisoryMatchesHourWordsAndDetectsOneHourError() {
        let ru = "Я буду занят до половины третьего."
        XCTAssertFalse(VoxReview.check(ru, translation: "I'll be busy until 2:30.", source: .russian, target: .english).contains(.figures))
        XCTAssertFalse(VoxReview.check(ru, translation: "I'll be busy until half past two.", source: .russian, target: .english).contains(.figures))
        XCTAssertTrue(VoxReview.check(ru, translation: "I'll be busy until half past three.", source: .russian, target: .english).contains(.figures))
        XCTAssertFalse(VoxReview.check("Meet at 2:30.", translation: "Встречаемся в половине третьего.", source: .english, target: .russian).contains(.figures))
        XCTAssertFalse(VoxReview.check("В 14:30.", translation: "At half past two p.m.", source: .russian, target: .english).contains(.figures))
        XCTAssertTrue(VoxReview.check("В 14:30.", translation: "At half past two a.m.", source: .russian, target: .english).contains(.figures))
    }
    func testExplicitHalfHourDaypartBothDirections() {
        let en="Do not arrive before half past four in the afternoon."
        let ru="Не приходите раньше половины пятого вечера."
        XCTAssertEqual(VoxSpokenClock.prepare(en,source:.english,target:.russian),"Do not arrive before 16:30.")
        XCTAssertEqual(VoxSpokenClock.prepare(ru,source:.russian,target:.english),"Не приходите раньше 16:30.")
        XCTAssertFalse(VoxReview.check(en,translation:ru,source:.english,target:.russian).contains(.figures))
        XCTAssertTrue(VoxReview.check(en,translation:"Не приходите раньше половины четвёртого дня.",source:.english,target:.russian).contains(.figures))
        for text in ["Meet at half past four.","Half past four in the afternoon of the trip.","Meet at half past twelve in the evening."] {
            XCTAssertEqual(VoxSpokenClock.prepare(text,source:.english,target:.russian),text)
        }
        let cut="Meet at half past four in the afternoon"
        XCTAssertEqual(VoxSpokenClock.prepare(cut,source:.english,target:.russian,allowUnpunctuatedEnd:false),cut)
        XCTAssertEqual(VoxSpokenClock.prepare(en,source:.english,target:.lang_vi),en)
    }

}
