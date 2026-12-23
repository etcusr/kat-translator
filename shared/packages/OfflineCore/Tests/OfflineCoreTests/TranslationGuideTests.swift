import XCTest
@testable import OfflineCore

final class TranslationGuideTests: XCTestCase {
    func testStyleIsOptInForExplicitOnlineOnly() throws {
        let suite = "tone-test-" + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        XCTAssertEqual(TranslationTone.selected(for: .online, in: prefs), .natural)
        for tone in TranslationTone.allCases {
            prefs.set(tone.rawValue, forKey: TranslationTone.preferenceKey)
            XCTAssertEqual(TranslationTone.selected(for: .online, in: prefs), tone)
            XCTAssertEqual(TranslationTone.selected(for: .automatic, in: prefs), .natural)
            XCTAssertEqual(TranslationTone.selected(for: .offline, in: prefs), .natural)
        }
        prefs.set("other", forKey: TranslationTone.preferenceKey)
        XCTAssertEqual(TranslationTone.selected(for: .online, in: prefs), .natural)
    }

    func testToneChangesOnlyTheInstructions() throws {
        let input = "Можно не платить 200 до 18:35?"
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        for item: PlanInput in [.text(input), .transcript(input), .jpeg(Data([1, 2])), .pairedText(input, pair), .pairedJPEG(Data([3,4]), pair)] {
            let from: SpeechLanguage?
            switch item {
            case .pairedJPEG, .pairedText: from = nil
            default: from = .russian
            }
            func body(_ tone: TranslationTone) throws -> NSDictionary {
                let data = try PlanWire.request(item, source: from, target: .english, model: "test", tone: tone)
                return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            }
            let original = try body(.natural)
            var seen = Set<String>()
            for tone in TranslationTone.allCases {
                let result = try body(tone)
                let instructions = try XCTUnwrap(result["instructions"] as? String)
                XCTAssertEqual(instructions.contains("Translation style:"), tone != .natural)
                XCTAssertEqual(result["input"] as? NSArray, original["input"] as? NSArray)
                XCTAssertFalse(instructions.contains(input))
                seen.insert(instructions)
            }
            XCTAssertEqual(seen.count, 6)
        }
    }

    func testEnglishPronunciationUsesSoundsNotLetters() {
        let phrase = PronunciationGuide("Checking the voiceover of the translation.", language: .english)
        XCTAssertEqual(phrase.latin, "tʃɛkɪŋ ðə vɔɪsoʊvɚ ʌv ðə tɹænzleɪʃən.")
        XCTAssertEqual(phrase.cyrillic, "че́кинг зэ во́йсоувэр ав зэ трэнзлэ́йшэн.")
        XCTAssertFalse(phrase.hasUntranscribedWords)
        let irregular = PronunciationGuide("though through rough cough", language: .english)
        XCTAssertEqual(irregular.latin, "ðoʊ θɹu ɹʌf kɑf")
        XCTAssertEqual(irregular.cyrillic, "зоу тру раф каф")
        let unknown = PronunciationGuide("Don't stop; Café Qzxvnotaword 18:35!", language: .english)
        XCTAssertTrue(unknown.hasUntranscribedWords)
        XCTAssertEqual(unknown.latin, "doʊnt stɑp; Café Qzxvnotaword 18:35!")
        XCTAssertEqual(unknown.cyrillic, "доунт стап; Café Qzxvnotaword 18:35!")
        XCTAssertNil(PronunciationGuide("Qzxvnotaword", language: .english).cyrillic)
        XCTAssertNil(PronunciationGuide("18:35", language: .english).cyrillic)
    }

    func testPronunciationScriptsAndTones() {
        let vi = PronunciationGuide("Xin chào bạn", language: .lang_vi)
        XCTAssertEqual(vi.latin, "Xin chào bạn")
        XCTAssertEqual(vi.cyrillic, "син чао бан")
        let zh = PronunciationGuide("你好", language: .chinese)
        XCTAssertEqual(zh.latin, "nǐ hǎo")
        XCTAssertEqual(zh.cyrillic, "ни хао")
        let th = PronunciationGuide("สวัสดีค่ะ", language: .thai, thaiPhonemes: "sa˩wat˩diː→kʰa↘")
        XCTAssertTrue(th.hasThaiTones)
        XCTAssertEqual(th.latin, "sa˩ wat˩ di:→ kha↘")
        XCTAssertEqual(th.cyrillic, "са˩ уат˩ ди:→ кха↘")
        XCTAssertEqual(PronunciationGuide("ไหมคะ", language: .thai, thaiPhonemes: "maj↓kʰa↗").latin, "may↗ kha˥")
        XCTAssertFalse(PronunciationGuide("สวัสดี", language: .thai).hasThaiTones)
        XCTAssertNil(PronunciationGuide("Спасибо", language: .russian).cyrillic)
        XCTAssertTrue(PronunciationGuide("東京", language: .japanese).latin.lowercased().hasPrefix("t"))
        XCTAssertEqual(PronunciationGuide("18:35", language: .english).latin, "18:35")
    }
}
