import XCTest
@testable import OfflineCore

final class RecognitionRoutingTests: XCTestCase {
    func testAutoConsidersOnlyPackagesThatCoverTheActiveMicrophone() throws {
        let east = TinyASRPack.east, japanese = TinyASRPack.japanese, latin = TinyASRPack.latin
        func installed(_ source: String, _ target: String = "en", twoWay: Bool = false,
                       detect: Bool = false, tiny: [TinyASRPack] = [], whisper: Bool = false,
                       meta: Bool = false) -> RecognitionPreference? {
            let selection = LanguageSelection(sourceID: source, targetID: target, automaticRequested: detect, twoWay: twoWay)
            let folders = Dictionary(uniqueKeysWithValues: tiny.map { ($0.id, URL(fileURLWithPath: "/packs/" + $0.id)) })
            return RecognitionCatalog.installedPreference(for: selection, whisperReady: whisper,
                                                          omnilingualReady: meta, directories: folders)
        }
        XCTAssertEqual(installed("ru", tiny: [japanese], whisper: true), .automatic)
        XCTAssertEqual(installed("ru", tiny: [east]), .tinyASR)
        XCTAssertNil(installed("ru", tiny: [east], whisper: true), "Keep the device profile on ties")
        XCTAssertNil(installed("ru", tiny: [japanese]))
        XCTAssertNil(installed("ru", detect: true, tiny: [east]))
        XCTAssertEqual(installed("en", "ru", tiny: [latin]), .tinyASR)
        XCTAssertEqual(installed("en", "ru", twoWay: true, tiny: [latin], whisper: true), .automatic)
        XCTAssertEqual(installed("en", "ru", twoWay: true, tiny: [latin]), .tinyASR)
        XCTAssertEqual(installed("ru", "en", twoWay: true, tiny: [latin]), .tinyASR)
        XCTAssertEqual(installed("ja", "en", twoWay: true, tiny: [japanese, latin]), .tinyASR)
        XCTAssertNil(installed("ja", "en", twoWay: true, tiny: [japanese, latin], whisper: true))
        XCTAssertEqual(installed("ru", "ca", twoWay: true, tiny: [east], whisper: true), .automatic)
        XCTAssertEqual(installed("sr-Latn", "en", twoWay: true, whisper: true), .tinyASR)
        XCTAssertEqual(installed("sr-Latn", tiny: [.balkan], whisper: true), .tinyASR)
        XCTAssertEqual(installed("uz-Cyrl", tiny: [.uzbek], whisper: true), .tinyASR)
        XCTAssertEqual(installed("ky", whisper: true, meta: true), .automatic)
        XCTAssertEqual(installed("ky", tiny: [.steppe], whisper: true), .tinyASR)
        XCTAssertNil(installed("ky", tiny: [.steppe], meta: true))
        XCTAssertNil(installed("nrm", tiny: [east], whisper: true, meta: true))
    }

    func testTinyReadyCheckUsesTheSameInstalledPackAsRuntime() throws {
        func url(_ pack: TinyASRPack) -> URL { URL(fileURLWithPath: "/packs/" + pack.id) }
        let folders = Dictionary(uniqueKeysWithValues: TinyASRPack.allCases.reversed().map { ($0.id, url($0)) })
        let files = PipelineFiles(asr: nil, translation: nil, voices: [:], recognitionPreference: .tinyASR,
                                  compactASR: folders)
        for language in SpeechLanguage.allCases {
            XCTAssertEqual(TinyASRPack.installedURL(for: language, in: folders), try? files.recognitionURL(for: language))
        }
        XCTAssertEqual(TinyASRPack.installedURL(for: .english, in: folders), url(.east))
        let wrong = [TinyASRPack.east.id: url(.japanese), TinyASRPack.latin.id: url(.latin)]
        XCTAssertNil(TinyASRPack.installedURL(for: .russian, in: wrong))
        XCTAssertEqual(TinyASRPack.installedURL(for: .english, in: wrong), url(.latin))
    }

    func testRetiredAppleSelectionUsesClassicWhisperWithInstalledUltra() throws {
        let preference = RecognitionPreference.restoredSelection("apple")
        let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let files = PipelineFiles(asr: classic, translation: classic, voices: [:],
                                  ultra: URL(fileURLWithPath: "/asr-parakeet-ultra"), recognitionPreference: preference)
        XCTAssertEqual(preference, .whisper)
        XCTAssertEqual(try files.recognitionURL(for: .russian), classic)
        XCTAssertEqual(try files.recognitionURL(for: nil), classic)
        XCTAssertFalse(RecognitionPreference.allCases.contains { $0.rawValue == "apple" })
    }
    func testRetiredSelectionMigratesToClassicAndIsNotOffered() {
        XCTAssertEqual(RecognitionPreference.restoredSelection("whisperKit"), .whisper)
        XCTAssertEqual(RecognitionPreference.restoredSelection("whisper"), .whisper)
        XCTAssertEqual(RecognitionPreference.restoredSelection("ultra"), .ultra)
        XCTAssertEqual(RecognitionPreference.restoredSelection(nil), .automatic)
        XCTAssertEqual(RecognitionPreference.available(includeExperimental: false), [.automatic, .ultra, .whisper])
        XCTAssertEqual(RecognitionPreference.available(includeExperimental: true), [.automatic, .ultra, .whisper, .psy2Metal, .psy2Split])
        XCTAssertEqual(RecognitionPreference.restoredSelection("psy2Metal"), .automatic)
        XCTAssertEqual(RecognitionPreference.restoredSelection("psy2Metal", includeExperimental: true), .psy2Metal)
    }
    func testPsy2IsExplicitLocalAndRestrictedToManualRUEN() throws {
        for preference in [RecognitionPreference.psy2Metal, .psy2Split] {
            let id = try XCTUnwrap(preference.psy2PackageID)
            let package = URL(fileURLWithPath: "/RecognitionPackages/" + id, isDirectory: true)
            let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
            let files = PipelineFiles(asr: package, translation: classic, voices: [:], recognitionPreference: preference)
            for language in [SpeechLanguage.english, .russian] {
                XCTAssertEqual(try files.recognitionURL(for: language), package)
                XCTAssertNil(files.missingRecognitionPackage(for: language))
            }
            for language: SpeechLanguage? in [nil, .japanese, .german, .thai] {
                XCTAssertThrowsError(try files.recognitionURL(for: language))
                XCTAssertNil(files.missingRecognitionPackage(for: language))
            }
            let wrong = PipelineFiles(asr: classic, translation: classic, voices: [:], recognitionPreference: preference)
            XCTAssertThrowsError(try wrong.recognitionURL(for: .english))
            XCTAssertEqual(wrong.missingRecognitionPackage(for: .english)?.localPsy2ID, id)
        }
    }
    func testAutoUsesClassicEvenWithUltraInstalledAndPreservesMeta() throws {
        let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/asr-parakeet-ultra", isDirectory: true)
        let omni = URL(fileURLWithPath: "/meta", isDirectory: true)
        let files = PipelineFiles(asr: classic, translation: classic, voices: [:], omnilingual: omni, ultra: ultra)
        for language: SpeechLanguage? in [nil, .russian, .english, .german, .spanish, .french, .lang_fi] {
            XCTAssertEqual(try files.recognitionURL(for: language), classic)
        }
        for language: SpeechLanguage in [.thai, .turkish, .chinese, .japanese, .lang_no, .lang_ca] {
            XCTAssertEqual(try files.recognitionURL(for: language), classic)
        }
        XCTAssertEqual(try files.recognitionURL(for: .lang_ban), omni)
        XCTAssertThrowsError(try files.recognitionURL(for: .lang_nrm))
        let missingUltra = PipelineFiles(asr: classic, translation: classic, voices: [:])
        XCTAssertEqual(try missingUltra.recognitionURL(for: .russian), classic)
        XCTAssertEqual(try missingUltra.recognitionURL(for: nil), classic)
        let onlyUltra = PipelineFiles(asr: nil, translation: classic, voices: [:], ultra: ultra)
        XCTAssertThrowsError(try onlyUltra.recognitionURL(for: nil))
        XCTAssertThrowsError(try onlyUltra.recognitionURL(for: .russian))
        XCTAssertThrowsError(try onlyUltra.recognitionURL(for: .thai))
    }
    func testManualRecognitionNeverSilentlyFallsBack() throws {
        let whisper = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/" + RecognitionCatalog.ultraID)
        let forced = PipelineFiles(asr: whisper, translation: whisper, voices: [:], ultra: ultra, recognitionPreference: .whisper)
        for language: SpeechLanguage? in [nil, .russian, .english, .thai] {
            XCTAssertEqual(try forced.recognitionURL(for: language), whisper)
        }
        XCTAssertThrowsError(try forced.recognitionURL(for: .lang_ban))
        let forcedUltra = PipelineFiles(asr: whisper, translation: whisper, voices: [:], ultra: ultra, recognitionPreference: .ultra)
        XCTAssertEqual(try forcedUltra.recognitionURL(for: nil), ultra)
        XCTAssertThrowsError(try forcedUltra.recognitionURL(for: .thai))
        for wrong in [nil, ultra, URL(fileURLWithPath: "/asr-whisperkit-turbo")] {
            XCTAssertThrowsError(try PipelineFiles(asr: wrong, translation: whisper, voices: [:], ultra: ultra,
                recognitionPreference: .whisper).recognitionURL(for: nil))
        }
    }
    func testOldDirectionsAndAutomaticKeepWhisper() throws {
        let whisper = URL(fileURLWithPath: "/whisper.bin")
        let omni = URL(fileURLWithPath: "/omni")
        let files = PipelineFiles(asr: whisper, translation: whisper, voices: [:], omnilingual: omni)
        XCTAssertEqual(try files.recognitionURL(for: .russian), whisper)
        XCTAssertEqual(try files.recognitionURL(for: nil), whisper)
        XCTAssertEqual(try files.recognitionURL(for: .lang_ban), omni)
        XCTAssertThrowsError(try files.recognitionURL(for: .lang_nrm))
    }
    func testMissingOptionalPackageDoesNotFallbackToWrongLanguage() {
        let url = URL(fileURLWithPath: "/whisper.bin")
        let files = PipelineFiles(asr: url, translation: url, voices: [:])
        XCTAssertThrowsError(try files.recognitionURL(for: .lang_ban))
        XCTAssertTrue(SpeechLanguage.lang_ban.supportsRecognition)
        XCTAssertFalse(SpeechLanguage.lang_sr_Latn.supportsRecognition)
        XCTAssertFalse(SpeechLanguage.lang_hi_Latn.supportsRecognition)
        XCTAssertEqual(RecognitionCatalog.omnilingualCodes["ban"], "ban_Latn")
    }
    /// The "download recognition" hint names the exact package the route would read (iPhone EN→RU without Whisper).
    func testMissingRecognitionHintNamesTheRoutedPackage() {
        let url = URL(fileURLWithPath: "/mt")
        let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let empty = PipelineFiles(asr: nil, translation: url, voices: [:])
        XCTAssertEqual(empty.missingRecognitionPackage(for: .english), .whisper)
        XCTAssertEqual(empty.missingRecognitionPackage(for: nil), .whisper)
        XCTAssertEqual(empty.missingRecognitionPackage(for: .lang_ban), .omnilingual)
        XCTAssertNil(empty.missingRecognitionPackage(for: .lang_sr_Latn), "unsupported voice input is not a download")
        let whisperOnly = PipelineFiles(asr: classic, translation: url, voices: [:])
        XCTAssertNil(whisperOnly.missingRecognitionPackage(for: .russian))
        XCTAssertEqual(whisperOnly.missingRecognitionPackage(for: .lang_ban), .omnilingual)
        let ultra = PipelineFiles(asr: classic, translation: url, voices: [:], recognitionPreference: .ultra)
        XCTAssertEqual(ultra.missingRecognitionPackage(for: .russian), .ultra)
        XCTAssertNil(ultra.missingRecognitionPackage(for: .japanese))
        let manualWhisper = PipelineFiles(asr: URL(fileURLWithPath: "/other.bin"), translation: url, voices: [:], recognitionPreference: .whisper)
        XCTAssertEqual(manualWhisper.missingRecognitionPackage(for: .english), .whisper)
        for preference in RecognitionPreference.allCases {
            for language in SpeechLanguage.allCases.map(Optional.some) + [nil] {
                let files = PipelineFiles(asr: nil, translation: url, voices: [:], recognitionPreference: preference)
                let kind = RecognitionCatalog.package(for: language, preference: preference)
                XCTAssertEqual(files.missingRecognitionPackage(for: language), kind)
                if kind == nil { XCTAssertThrowsError(try files.recognitionURL(for: language)) }
            }
        }
    }
}

final class RecognitionChunksTests: XCTestCase {
    func testSplitsNearQuietPauseWithoutLosingOrDuplicatingSamples() {
        var audio = [Float](repeating: 0.5, count: 45_000)
        audio.replaceSubrange(18_000..<18_200, with: repeatElement(0, count: 200))
        let ranges = RecognitionChunks.ranges(samples: audio, sampleRate: 1000)
        XCTAssertEqual(ranges.first?.lowerBound, 0)
        XCTAssertEqual(ranges.last?.upperBound, audio.count)
        XCTAssertLessThan(ranges[0].upperBound, 19_000)
        XCTAssertEqual(ranges.reduce(0) { $0 + $1.count }, audio.count)
        for pair in zip(ranges, ranges.dropFirst()) { XCTAssertEqual(pair.0.upperBound, pair.1.lowerBound) }
        XCTAssertTrue(ranges.allSatisfy { $0.count <= 20_000 && !$0.isEmpty })
        XCTAssertTrue(RecognitionChunks.ranges(samples: [], sampleRate: 16000).isEmpty)
    }
}

final class ModelMemoryAdviceTests: XCTestCase {
    func testTwelveGBClassRecommendsIndexButNotQwenOrTwelveB() {
        let reported: UInt64 = 11_450_000_000
        XCTAssertTrue(ModelMemoryAdvice.recommended(.index9B, physicalMemory: reported))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.qwen9B, physicalMemory: reported))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.mil12B, physicalMemory: reported))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.mil12B, physicalMemory: 24_000_000_000))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.qwen9B, physicalMemory: 8_000_000_000))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.gemma4B, physicalMemory: 7_600_000_000))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.opusBig, physicalMemory: 7_600_000_000))
        XCTAssertFalse(ModelMemoryAdvice.recommended(.gemma4B, physicalMemory: 4_000_000_000))
    }
}

final class TranslationQualitySwitchTests: XCTestCase {
    func testVisibilityAndModelReadiness() {
        func option(_ desktop:Bool,_ probe:Bool,_ ready:Bool,_ compact:Bool=true,
                    _ selected:Bool=false,_ online:Bool=false,_ busy:Bool=false) -> TranslationQualitySwitch {
            TranslationQualitySwitch(desktop:desktop,mobileProbePassed:probe,indexSelected:selected,
                indexReady:ready,compactReady:compact,online:online,busy:busy)
        }
        XCTAssertFalse(option(false,false,true).visible)
        XCTAssertFalse(option(false,false,true).enabled)
        XCTAssertTrue(option(true,false,false).visible)
        XCTAssertFalse(option(true,false,false).enabled)
        XCTAssertTrue(option(false,true,false).visible)
        XCTAssertFalse(option(false,true,false).enabled)
        XCTAssertTrue(option(false,true,true).enabled)
        XCTAssertFalse(option(false,true,true,false).enabled)
        XCTAssertFalse(option(true,false,true,true,true,true).enabled)
        XCTAssertFalse(option(true,false,true,true,true,false,true).enabled)
        XCTAssertTrue(option(true,false,true,true,true).checked)
        XCTAssertEqual(option(true,false,true,true,true).selection,.index9B)
        XCTAssertEqual(option(true,false,true).selection,.voxNexus)
    }
}
