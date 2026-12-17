import XCTest
@testable import OfflineCore

final class LanguagePairTests: XCTestCase {
    func testDirectionNeverMutatesSelection() throws {
        var selection = LanguageSelection(twoWay: true)
        let pair = try XCTUnwrap(selection.pair)
        XCTAssertEqual(pair.other(than: .russian), .english)
        XCTAssertEqual(pair.other(than: .english), .russian)
        XCTAssertNil(pair.other(than: .french))
        XCTAssertTrue(pair.canDetectVoice)
        XCTAssertTrue(pair.hasTwoMicrophones)
        XCTAssertNil(LanguagePair(.russian, .russian))
        XCTAssertEqual(pair.detect("Where is the nearest train station?"), .english)
        XCTAssertEqual(pair.detect("Где находится ближайший вокзал?"), .russian)
        XCTAssertEqual(selection.sourceID, "ru")
        XCTAssertEqual(selection.targetID, "en")
        selection.automaticRequested = true
        XCTAssertNil(selection.pair)
        selection.automaticRequested = false
        selection.twoWay = false
        XCTAssertNil(selection.pair)
    }

    func testAmbiguityAndLanguagesOutsidePair() throws {
        let pair = try XCTUnwrap(LanguagePair(.english, .russian))
        for value in ["", "123", "https://example.com", "A1", "Привет hello", "Où est la gare la plus proche ?"] {
            XCTAssertNil(pair.detect(value), value)
        }
        let other = try XCTUnwrap(LanguagePair(.russian, .lang_vi))
        XCTAssertEqual(other.detect("Tôi muốn đi đến sân bay vào sáng mai."), .lang_vi)
        XCTAssertNil(other.detect("The train arrives in five minutes."))
    }

    func testOneDownloadPlanForBothDirections() throws {
        var setup = try JSONDecoder().decode(LanguageSetup.self, from: Data(
            #"{"primaryID":"ru","targetIDs":["en","fi","en"],"recognition":true,"speech":true}"#.utf8))
        XCTAssertEqual(setup.directions.count, 2)
        setup.twoWay = true
        XCTAssertEqual(setup.directions.map { $0.0.rawValue + "-" + $0.1.rawValue }, ["ru-en","en-ru","ru-fi","fi-ru"])
        XCTAssertEqual(setup.recognitionIDs, [ModelDescriptor.turbo.id])
        XCTAssertTrue(setup.voiceLanguages.contains(.english))
        XCTAssertTrue(setup.voiceLanguages.contains(.russian))
    }

    func testSpeechProbeOverridesTranslationSpeedAndRespectsMemory() {
        func fast(_ gb: UInt64, _ rate: Double, saving: Bool = false) -> Bool {
            SpeechProfile.prefersWhisper(memory: gb * 1_000_000_000, estimate: 20,
                                         memorySaving: saving, projectionGFLOPS: rate)
        }
        XCTAssertFalse(fast(16, 95))
        XCTAssertFalse(fast(16, 0))
        XCTAssertFalse(fast(4, 1900))
        XCTAssertFalse(fast(8, 1200, saving: true))
        XCTAssertTrue(fast(6, 630))
        XCTAssertTrue(fast(8, .nan)) // failed measurement preserves the last policy
        XCTAssertTrue(SpeechProfile.prefersWhisper(memory: 6_000_000_000, estimate: 2,
                                                    memorySaving: false, projectionGFLOPS: 1200))
    }

    func testWhisperThresholdsIndependentOfTranslation() {
        for (gb, speed, expected) in [(4, 20.0, false), (6, 5.9, false), (6, 6, true), (8, 1, true), (12, 0, true)] {
            let bytes = UInt64(gb) * 1_000_000_000
            XCTAssertEqual(SpeechProfile.prefersWhisper(memory: bytes, estimate: speed, memorySaving: false), expected)
            XCTAssertFalse(SpeechProfile.prefersWhisper(memory: bytes, estimate: speed, memorySaving: true))
        }
        XCTAssertFalse(SpeechProfile.prefersWhisper(memory: 6_000_000_000, estimate: nil, memorySaving: false))
        XCTAssertTrue(SpeechProfile.prefersWhisper(memory: 8_000_000_000, estimate: nil, memorySaving: false))
    }
}
