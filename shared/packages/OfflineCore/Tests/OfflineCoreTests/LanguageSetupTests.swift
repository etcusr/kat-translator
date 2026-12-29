import XCTest
@testable import OfflineCore

final class LanguageSetupTests: XCTestCase {
    func testInitialSetupUsesSupportedDeviceLanguageAndScript() {
        for (locale, id) in [("ru-RU", "ru"), ("en_US", "en"), ("th-TH", "th"), ("es-MX", "es"),
                             ("sr-Latn-RS", "sr-Latn"), ("uz-Cyrl-UZ", "uz-Cyrl"), ("zh-Hant-TW", "zh"),
                             ("nb-NO", "no"), ("fil-PH", "tl")] {
            let setup = LanguageSetup.initial(preferredLanguages: [locale])
            XCTAssertEqual(setup.primaryID, id, locale)
            XCTAssertTrue(setup.isValid)
        }
        XCTAssertEqual(LanguageSetup.initial(preferredLanguages: ["xx-XX", "uk-UA", "fr-CA"]).primaryID, "uk")
        XCTAssertTrue(LanguageSetup.initial(preferredLanguages: []).isValid)
    }

    func testExplicitPrimarySwapKeepsTargetsAndDownloadOptions() throws {
        var setup = LanguageSetup(primaryID: "en", targetIDs: ["ru"], recognition: false, speech: false)
        setup.selectPrimary("ru")
        XCTAssertEqual(setup.primaryID, "ru")
        XCTAssertEqual(setup.targetIDs, ["en"])
        setup.targetIDs += ["es", "de"]
        setup.selectPrimary("es")
        XCTAssertEqual(setup.targetIDs, ["en", "ru", "de"])
        setup.selectPrimary("fr")
        setup.selectPrimary("auto")
        setup.selectPrimary("xx")
        XCTAssertEqual(setup.primaryID, "fr")
        XCTAssertEqual(setup.targetIDs, ["en", "ru", "de"])
        XCTAssertTrue(setup.isValid)
        XCTAssertFalse(setup.recognition)
        XCTAssertFalse(setup.speech)
        XCTAssertEqual(try JSONDecoder().decode(LanguageSetup.self, from: JSONEncoder().encode(setup)), setup)
    }

    func testAutoReusesOnlyCompleteInstalledProfilesAcrossTheWholeSetup() {
        var plan = LanguageSetup(primaryID: "en", targetIDs: ["de", "es", "de"])
        plan.twoWay = true
        let compact: Set<String> = [TinyASRPack.latin.id, TinyASRPack.west.id]
        let whisper = ModelDescriptor.turbo.id
        plan.reuseInstalledRecognition([TinyASRPack.latin.id], requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .automatic)
        plan.reuseInstalledRecognition(compact, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .tinyASR)
        XCTAssertEqual(plan.recognitionIDs(installed: compact), compact)
        let both = compact.union([whisper])
        plan.reuseInstalledRecognition(both, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .tinyASR)
        plan.reuseInstalledRecognition([whisper, TinyASRPack.japanese.id], requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .automatic)
        plan.reuseInstalledRecognition(both, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .automatic)
        for choice in RecognitionPreference.allCases where choice != .automatic {
            plan.recognitionRoute = choice
            plan.reuseInstalledRecognition(choice == .tinyASR ? [whisper] : compact, requested: choice)
            XCTAssertEqual(plan.recognitionRoute, choice)
        }
        plan.recognitionRoute = .automatic
        plan.recognition = false
        plan.reuseInstalledRecognition(compact, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .automatic)
        XCTAssertTrue(plan.recognitionIDs.isEmpty)
    }

    func testAutoPreservesCompactOnlyLanguagesAndTwoMicrophones() {
        let classic: Set<String> = [ModelDescriptor.turbo.id, LanguageSetup.omnilingualID]
        var plan = LanguageSetup(primaryID: "ru", targetIDs: ["ky"])
        plan.recognitionRoute = .tinyASR
        plan.twoWay = true
        plan.reuseInstalledRecognition(classic, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .tinyASR)
        plan.twoWay = false
        plan.targetIDs = ["sr-Latn"]
        plan.reuseInstalledRecognition(classic, requested: .automatic)
        XCTAssertEqual(plan.recognitionRoute, .tinyASR)
    }

    func testDetectionRequiresTheRuntimeRecognizerWithoutPersistingTheActiveMode() throws {
        var plan = LanguageSetup()
        plan.recognitionRoute = .tinyASR
        plan.automaticLanguage = true
        XCTAssertEqual(plan.recognitionIDs, [TinyASRPack.east.id, ModelDescriptor.turbo.id])
        let restored = try JSONDecoder().decode(LanguageSetup.self, from: JSONEncoder().encode(plan))
        XCTAssertFalse(restored.automaticLanguage)
        XCTAssertEqual(restored.recognitionIDs, [TinyASRPack.east.id])
        plan.recognitionRoute = .ultra
        XCTAssertEqual(plan.recognitionIDs, [RecognitionCatalog.ultraID])
        plan.recognitionRoute = .psy2Metal
        XCTAssertTrue(plan.recognitionIDs.isEmpty)
        plan.recognition = false
        plan.recognitionRoute = .automatic
        XCTAssertTrue(plan.recognitionIDs.isEmpty)
    }

    func testDownloadPlanHonorsExplicitMicrophoneAcrossMultipleLanguages() throws {
        var plan = LanguageSetup(primaryID: "ru", targetIDs: ["en", "ja", "ky", "sr-Latn", "en"])
        plan.recognitionRoute = .ultra
        XCTAssertEqual(plan.recognitionIDs, [RecognitionCatalog.ultraID])
        XCTAssertEqual(plan.missingRecognition.map(\.rawValue), ["ja", "ky", "sr-Latn"])
        plan.recognitionRoute = .whisper
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id])
        XCTAssertEqual(plan.missingRecognition.map(\.rawValue), ["ky", "sr-Latn"])
        for preference in [RecognitionPreference.psy2Metal, .psy2Split] {
            plan.recognitionRoute = preference
            XCTAssertTrue(plan.recognitionIDs.isEmpty, "A local-only profile must not download Whisper")
            XCTAssertEqual(plan.missingRecognition.map(\.rawValue), ["ja", "ky", "sr-Latn"])
        }
        plan.recognitionRoute = .automatic
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id, LanguageSetup.omnilingualID])
        XCTAssertEqual(plan.missingRecognition.map(\.rawValue), ["sr-Latn"])
        plan.recognitionRoute = .tinyASR
        XCTAssertEqual(plan.recognitionIDs, Set([TinyASRPack.east, .japanese, .steppe, .balkan].map(\.id)))
        XCTAssertTrue(plan.missingRecognition.isEmpty)
        plan.recognition = false
        for preference in RecognitionPreference.allCases {
            plan.recognitionRoute = preference
            XCTAssertTrue(plan.recognitionIDs.isEmpty)
            XCTAssertTrue(plan.missingRecognition.isEmpty)
        }
    }

    func testOnlyGlobalPreferenceOwnsManualMicrophoneChoice() throws {
        let legacy = Data(#"{"primaryID":"ru","targetIDs":["en"],"recognition":true,"speech":false,"compactRecognition":true,"twoWay":true}"#.utf8)
        var plan = try JSONDecoder().decode(LanguageSetup.self, from: legacy)
        XCTAssertEqual(plan.recognitionRoute, .tinyASR)
        plan.recognitionRoute = .ultra
        let data = try JSONEncoder().encode(plan)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(keys.keys), ["primaryID", "targetIDs", "recognition", "speech", "compactRecognition", "twoWay"])
        var restored = try JSONDecoder().decode(LanguageSetup.self, from: data)
        XCTAssertEqual(restored.recognitionRoute, .automatic)
        restored.recognitionRoute = RecognitionPreference.restoredSelection("ultra")
        XCTAssertEqual(restored.recognitionIDs, [RecognitionCatalog.ultraID])
        XCTAssertEqual(restored.twoWay, true)
        restored.recognitionRoute = RecognitionPreference.restoredSelection("whisperKit")
        XCTAssertEqual(restored.recognitionIDs, [ModelDescriptor.turbo.id])
    }

    func testAutomaticPickerKeepsLanguagesOutsideTheCurrentlyLoadedVoxModel() {
        let ids = TranslationLanguage.selectable(for: .voxNexus, automatic: true).map(\.id)
        XCTAssertTrue(ids.contains("fi")); XCTAssertTrue(ids.contains("de"))
        XCTAssertFalse(TranslationLanguage.selectable(for: .voxNexus, automatic: false).map(\.id).contains("fi"))
    }
    func testEnglishRussianOnlyNeedsClassicWhisper() {
        let plan = LanguageSetup(primaryID: "ru", targetIDs: ["en"])
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id])
        XCTAssertEqual(plan.voiceLanguages.map(\.rawValue).sorted(), ["en", "ru"])
        XCTAssertEqual(plan.recommendedTranslation, .voxNexus)
    }
    func testMixedLanguagesAndTextOnly() {
        let plan = LanguageSetup(primaryID: "ru", targetIDs: ["en", "th", "ban", "en", "ru"])
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id, LanguageSetup.omnilingualID])
        XCTAssertEqual(plan.languages.count, 4)
        let text = LanguageSetup(primaryID: "ru", targetIDs: ["en"], recognition: false, speech: false)
        XCTAssertTrue(text.recognitionIDs.isEmpty)
        XCTAssertTrue(text.voiceLanguages.isEmpty)
        XCTAssertEqual(text.recommendedTranslation, .voxNexus)
    }
    func testRussianEnglishRecommendsVoxInBothDirections() {
        XCTAssertEqual(LanguageSetup(primaryID: "en", targetIDs: ["ru"]).recommendedTranslation, .voxNexus)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en", "en", "ru"]).recommendedTranslation, .voxNexus)
    }
    func testMixedLanguagesDeferOtherModels() {
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en", "fi"]).recommendedTranslation, .voxNexus)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en", "uk"]).recommendedTranslation, .voxNexus)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["uk"]).recommendedTranslation, .index9B)
        XCTAssertEqual(LanguageSetup(primaryID: "uk", targetIDs: ["ru", "en"]).recommendedTranslation, .index9B)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en", "ban"]).recommendedTranslation, .index9B)
        XCTAssertNotEqual(LanguageSetup(primaryID: "ru", targetIDs: []).recommendedTranslation, .voxNexus)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en"]).recommendedTranslation(strongDevice: true), .voxNexus)
        XCTAssertEqual(LanguageSetup(primaryID: "ru", targetIDs: ["en"]).recommendedTranslation(strongDevice: false), .voxNexus)
        XCTAssertEqual(TranslationModel.restoredSelection(nil), .index9B)
        XCTAssertEqual(TranslationModel.restoredSelection(TranslationModel.qwen9B.rawValue), .index9B)
    }
    func testAdditionalWhisperLanguagesReuseTheSameDownload() {
        var plan = LanguageSetup(primaryID: "ru", targetIDs: ["en"])
        plan.targetIDs.append("th")
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id])
        plan.targetIDs += ["fi", "th"]
        XCTAssertEqual(plan.recognitionIDs.count, 1)
        XCTAssertEqual(LanguageSetup(primaryID: "th", targetIDs: ["fi"]).recognitionIDs, [ModelDescriptor.turbo.id])
    }
    func testSharedAndInstalledFilesAreNotCountedTwice() {
        let files = [DownloadRequirement(id: "shared", bytes: 100, installed: false),
                     DownloadRequirement(id: "shared", bytes: 100, installed: false),
                     DownloadRequirement(id: "voice", bytes: 30, installed: true)]
        XCTAssertEqual(DownloadRequirement.missingBytes(files), 100)
    }
    func testUltraOnlyDoesNotPretendToRecognizeThai() throws {
        let ultra = URL(fileURLWithPath: "/models/" + RecognitionCatalog.ultraID)
        let files = PipelineFiles(asr: nil, translation: URL(fileURLWithPath: "/mt"), voices: [:], ultra: ultra, recognitionPreference: .ultra)
        XCTAssertEqual(try files.recognitionURL(for: .russian), ultra)
        XCTAssertEqual(try files.recognitionURL(for: nil), ultra)
        XCTAssertThrowsError(try files.recognitionURL(for: .thai))
    }
    func testAutoTranslationFollowsPairAndInstalledModels() {
        let all: Set<TranslationModel> = [.voxNexus, .index2B, .index9B]
        func resolve(_ s: SpeechLanguage, _ t: SpeechLanguage, strong: Bool, installed: Set<TranslationModel>) -> TranslationModel? {
            AutoTranslation.resolve(source: s, target: t, strongDevice: strong, installed: { installed.contains($0) })
        }
        XCTAssertEqual(resolve(.russian, .english, strong: true, installed: all), .voxNexus)
        XCTAssertEqual(resolve(.russian, .english, strong: false, installed: all), .voxNexus)
        XCTAssertEqual(resolve(.russian, .japanese, strong: false, installed: all), .voxNexus)
        XCTAssertEqual(resolve(.russian, .japanese, strong: false, installed: [.index9B]), .index9B)
        XCTAssertNil(resolve(.russian, .japanese, strong: false, installed: []))
    }
}
