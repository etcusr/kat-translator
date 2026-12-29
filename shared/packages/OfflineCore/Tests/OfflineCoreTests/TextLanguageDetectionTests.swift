import XCTest
@testable import OfflineCore

final class TextLanguageDetectionTests: XCTestCase {
    func testShortEnglishGreetingFromPhone() {
        for text in ["Hello", "hello", "Hello!", "HELLO", "  Hello...  ", "Good morning"] {
            XCTAssertEqual(TextLanguageDetection.detect(text), .english, text)
        }
        for text in ["gift", "chat", "no", "OK"] {
            XCTAssertNil(TextLanguageDetection.detect(text), "Ambiguous word must not be forced to English: " + text)
        }
        XCTAssertEqual(TextLanguageDetection.detect("Привет"), .russian)
        XCTAssertEqual(TextLanguageDetection.detect("Bonjour"), .french)
        XCTAssertEqual(TextLanguageDetection.detect("Hola"), .spanish)
    }
    func testShortGreetingsWithPhraseSeparators() {
        for sample in ["Привет, мир!", "Привет,мир", "привет, мир", "Привет， мир!"] {
            XCTAssertEqual(TextLanguageDetection.detect(sample), .russian, sample)
        }
        XCTAssertEqual(TextLanguageDetection.detect("Привіт, світ!"), .lang_uk)
        XCTAssertEqual(TextLanguageDetection.detect("Прывітанне, свет!"), .lang_be)
        XCTAssertEqual(TextLanguageDetection.detect("Hola, mundo!"), .spanish)
        for word in ["gift!", "chat,", "OK..."] {
            XCTAssertNil(TextLanguageDetection.detect(word), word)
        }
    }
    func testLinksAndEmailAddressesDoNotDetermineLanguage() {
        let link = "https://www.example.com/best-places-to-visit-and-travel"
        XCTAssertEqual(TextLanguageDetection.detect("Привет! " + link), .russian)
        XCTAssertEqual(TextLanguageDetection.detect("Bonjour https://example.com/another/time"), .french)
        XCTAssertEqual(TextLanguageDetection.detect("first.last@example.com Спасибо!"), .russian)
        XCTAssertEqual(TextLanguageDetection.detect("Привіт! https://example.com/hello-user"), .lang_uk)
        let pair = LanguagePair(.russian, .english)
        XCTAssertEqual(pair?.detect("Привет! " + link), .russian)
        XCTAssertNil(pair?.detect("Bonjour " + link))
        for address in [link, "www.example.com", "(WWW.example.com)", "user@example.com"] {
            XCTAssertNil(TextLanguageDetection.detect(address), address)
            XCTAssertNil(pair?.detect(address), address)
        }
        XCTAssertEqual(TextLanguageDetection.sample("  Hello   world!\n" + link), "Hello world!")
    }
    func testChatAndSubtitleTimecodesDoNotDecideLanguage() {
        for prefix in ["[20:14, 29.12.2026] ", "2026-12-29T12:05:01Z ", "00:12:34,567 --> 00:12:39,950\n"] {
            XCTAssertEqual(TextLanguageDetection.sample(prefix + "Доброе утро!"), "Доброе утро!")
            XCTAssertEqual(TextLanguageDetection.detect(prefix + "Hola"), .spanish)
            XCTAssertEqual(LanguagePair(.russian, .english)?.detect(prefix + "Привет!"), .russian)
            XCTAssertNil(TextLanguageDetection.detect(prefix))
        }
        let mixed = "Версия 2.5 за $12.30, 2FA и 12:50UTC"
        XCTAssertEqual(TextLanguageDetection.sample(mixed), mixed)
        XCTAssertNil(LanguagePair(.russian, .english)?.detect("OK 12345"))
    }
    func testLabelsSurviveAdjacentURLsAndSubtitleNumbers() {
        let link = "https://example.com/how-to-book-a-ticket"
        XCTAssertEqual(TextLanguageDetection.sample("[Привет](" + link + ")"), "Привет")
        XCTAssertEqual(TextLanguageDetection.sample("Смотри:" + link), "Смотри")
        XCTAssertEqual(TextLanguageDetection.sample("你好，请看" + link), "你好，请看")
        XCTAssertEqual(TextLanguageDetection.sample(link + String(repeating: "a", count: 4200) + " Bonjour"), "Bonjour")
        XCTAssertEqual(TextLanguageDetection.sample("7\r\n00:00:01,000 --> 00:00:03,000\r\nДа"), "Да")
        XCTAssertEqual(TextLanguageDetection.sample("7\nЗаказ"), "7 Заказ")
        XCTAssertTrue(TextLanguageDetection.sample(String(repeating: "a", count: 8_100)).count <= 4_000)
    }

    func testDetectsLanguagesBeyondRussianAndEnglish() {
        let examples: [(String, SpeechLanguage)] = [
            ("Доброго ранку! Підкажіть, будь ласка, де знаходиться найближча залізнична станція? Я хочу придбати квиток до Києва.", .lang_uk),
            ("Bonjour, pourriez-vous me dire où se trouve la gare la plus proche ? Je voudrais acheter un billet pour demain.", .french),
            ("Merhaba, en yakın tren istasyonunun nerede olduğunu söyleyebilir misiniz? Yarın için bir bilet almak istiyorum.", .turkish),
            ("God morgen! Kan du fortelle meg hvor nærmeste togstasjon ligger? Jeg vil gjerne kjøpe en billett til Oslo.", .lang_no),
            ("请告诉我最近的火车站在哪里。我想买一张明天去北京的车票。", .chinese),
            ("請告訴我最近的火車站在哪裡。我想買一張明天去臺北的車票。", .chinese)
        ]
        for (text, expected) in examples { XCTAssertEqual(TextLanguageDetection.detect(text), expected, text) }
    }
    func testBelarusianOrthographyIsNotMisidentifiedAsKazakh() {
        XCTAssertEqual(TextLanguageDetection.detect("Добрай раніцы! Падкажыце, калі ласка, дзе знаходзіцца найбліжэйшы чыгуначны вакзал? Я хачу набыць квіток да Мінска."), .lang_be)
        XCTAssertEqual(TextLanguageDetection.detect("Қазақстанның астанасы — Астана. Қазақ тілі — Қазақстан Республикасының мемлекеттік тілі."), .lang_kk)
    }
    func testEmptyAndNonLinguisticInputNeedsManualLanguage() {
        for text in ["", "  \n ", "12345 67890", "😀🎉", "--- …"] {
            XCTAssertNil(TextLanguageDetection.detect(text), text)
        }
    }
}
