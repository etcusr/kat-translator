import Foundation
import XCTest
@testable import OfflineCore

final class TinyASRTests: XCTestCase {
    func testDecoderLeadAndEnglishEndpoint() {
        let original: [Float] = [0.25, -0.75]
        let pcm = TinyASRPack.decoderSamples(original, compactEnglish: false)
        XCTAssertEqual(pcm.count, 4_802)
        XCTAssertTrue(pcm.prefix(4_800).allSatisfy { $0 == 0 })
        XCTAssertEqual(Array(pcm.dropFirst(4_800)), original)
        let compact = TinyASRPack.decoderSamples(original, compactEnglish: true)
        XCTAssertEqual(compact.count, 9_602)
        XCTAssertTrue(compact.starts(with: pcm))
        XCTAssertTrue(compact.suffix(4_800).allSatisfy { $0 == 0 })
        let long = [Float](repeating: 0.5, count: 480_001)
        XCTAssertEqual(TinyASRPack.decoderSamples(long, compactEnglish: true).count, 484_801)
    }

    func testPlanDeDuplicatesAndKeepsFallbacks() throws {
        let data = Data(#"{"primaryID":"ru","targetIDs":["en"],"recognition":true,"speech":true}"#.utf8)
        var plan = try JSONDecoder().decode(LanguageSetup.self, from: data)
        XCTAssertEqual(plan.recognitionIDs, [ModelDescriptor.turbo.id])
        plan.compactRecognition = true
        XCTAssertEqual(plan.recognitionIDs, [TinyASRPack.east.id])
        plan.targetIDs += ["uk","en","de","fr","es","pt","it","pl","kk","ja","ca","ban"]
        XCTAssertEqual(plan.recognitionIDs, Set([TinyASRPack.east, .latin, .west, .central, .steppe, .japanese].map(\.id) +
                                                      [ModelDescriptor.turbo.id, LanguageSetup.omnilingualID]))
        XCTAssertEqual(TinyASRPack.packs(for: [.english, .spanish, .italian]), [.latin])
        XCTAssertEqual(TinyASRPack.packs(for: [.english,.german]), [.east,.west])
        plan.recognition = false
        XCTAssertEqual(plan.recognitionIDs, [])
    }
    func testFullLanguageSetup() throws {
        let codes = Set("af ar as az ba bg bn bs cs da de el en es et fa fi fr gu he hi hr hu hy id is it ja ka kk km kn ko ku ky lo lt lv mk ml mn mr ms my nl no or pa pl pt ro ru si sk sl sq sr sv ta te tg th tr tt uk ur uz vi yue zh".split(separator: " ").map(String.init))
        let all = TinyASRPack.allCases
        let selectable = codes.union(["apc", "ary", "arz", "ckb", "nn", "sr-Latn", "uz-Cyrl"])
        XCTAssertEqual(codes.count, 70)
        XCTAssertEqual(Set(all.map(\.id)).count, 33)
        XCTAssertEqual(Set(all.flatMap(\.languages).map(\.rawValue)), selectable)
        var plan = LanguageSetup(primaryID: "en", targetIDs: selectable.subtracting(["uk"]).sorted(), speech: false)
        plan.compactRecognition = true
        XCTAssertTrue(plan.isValid)
        XCTAssertEqual(plan.recognitionIDs, Set(all.map(\.id)))
        XCTAssertTrue(plan.missingRecognition.isEmpty)
        for language in plan.languages where language != .english {
            let pack = try XCTUnwrap(TinyASRPack.pack(for: language))
            plan.targetIDs = [language.rawValue]
            XCTAssertEqual(RecognitionCatalog.package(for: language, preference: .tinyASR), .tinyASR(pack))
            XCTAssertEqual(plan.recognitionIDs, pack.languages.contains(.english) ? [pack.id] : [pack.id, TinyASRPack.east.id])
            XCTAssertNotNil(pack.decoderCode(for: language))
            XCTAssertTrue(plan.isValid)
        }
        plan.targetIDs = ["fr"]
        for pack in all where pack.languages.contains(.english) {
            XCTAssertEqual(plan.recognitionIDs(installed: [pack.id]), [pack.id, TinyASRPack.west.id])
        }
        for lang in [SpeechLanguage.lang_fa, .lang_km, .lang_uz, .lang_uz_Cyrl] {
            plan.targetIDs = [lang.rawValue]
            let pack = try XCTUnwrap(TinyASRPack.pack(for: lang))
            XCTAssertEqual(plan.recognitionIDs(installed: [TinyASRPack.east.id]), [pack.id])
            XCTAssertEqual(plan.recognitionIDs, [pack.id])
        }
        XCTAssertEqual(TinyASRPack.steppe.modelRevision, TinyASRPack.revision)
        XCTAssertEqual(TinyASRPack.steppe.bytes, 37758501)
    }
    func testDecoderCodes() {
        for (language, expected) in [(SpeechLanguage.chinese, "zh-Hans"), (.lang_ku, "kmr"), (.lang_ckb, "ckb"),
            (.lang_sr_Latn, "sr_latn"), (.lang_no, "no-Bokmål"), (.lang_nn, "no-Nynorsk"),
            (.lang_uz, "uz-Latn"), (.lang_uz_Cyrl, "uz-Cyrl"), (.lang_ary, "ar-MA"),
            (.lang_arz, "ar-EG"), (.lang_apc, "ar-Levantine"), (.lang_yue, "yue")] {
            XCTAssertEqual(TinyASRPack.pack(for: language)?.decoderCode(for: language), expected)
        }
        XCTAssertNil(TinyASRPack.east.decoderCode(for: .german))
        XCTAssertNil(TinyASRPack.pack(for: .lang_tl))
        XCTAssertNil(TinyASRPack.pack(for: nil))
    }
    func testAutomaticAndExplicitSelection() {
        for mt in [TranslationModel.voxNexus] {
            XCTAssertEqual(TinyASRPack.preference(.automatic, available: true, translations: [mt]), .tinyASR)
            XCTAssertEqual(TinyASRPack.preference(.whisper, available: true, translations: [mt]), .whisper)
            XCTAssertEqual(TinyASRPack.preference(.ultra, available: true, translations: [mt]), .ultra)
            XCTAssertEqual(TinyASRPack.preference(.automatic, available: false, translations: [mt]), .automatic)
        }
        XCTAssertEqual(TinyASRPack.preference(.automatic, available: true, translations: [.index9B]), .automatic)
        for plan: [TranslationModel] in [[], [.index2B], [.opusBig]] {
            XCTAssertEqual(TinyASRPack.preference(.automatic, available: true, translations: plan, compactDevice: true), .tinyASR)
            XCTAssertEqual(TinyASRPack.preference(.whisper, available: true, translations: plan, compactDevice: true), .whisper)
            XCTAssertEqual(TinyASRPack.preference(.automatic, available: false, translations: plan, compactDevice: true), .automatic)
        }
        XCTAssertEqual(TinyASRPack.preference(.tinyASR, available: true, translations: [.index9B]), .tinyASR)
        XCTAssertTrue(RecognitionPreference.available(includeExperimental: false, includeTinyASR: true).contains(.tinyASR))
        XCTAssertEqual(RecognitionPreference.restoredSelection("tinyASR"), .tinyASR)
    }
    func testEveryPackAndMissingModelRoute() throws {
        let classic = URL(fileURLWithPath: "/models/" + ModelDescriptor.turbo.id + ".bin")
        let omni = URL(fileURLWithPath: "/omni")
        var folders = [String: URL]()
        for pack in TinyASRPack.allCases {
            folders[pack.id] = URL(fileURLWithPath: "/packs/" + pack.id, isDirectory: true)
            XCTAssertEqual(pack.remoteURL.scheme, "https")
            XCTAssertTrue(pack.remoteURL.path.contains(pack.modelRevision))
            XCTAssertEqual(pack.sha256.count, 64)
            XCTAssertGreaterThan(pack.expandedBytes, Int(pack.bytes))
            XCTAssertTrue(Set(pack.rawValue.split(separator: "-").map(String.init)).isSubset(of: pack.languages.map(\.rawValue)))
        }
        let files = PipelineFiles(asr: classic, translation: classic, voices: [:], omnilingual: omni,
                                  recognitionPreference: .tinyASR, compactASR: folders)
        XCTAssertEqual(try files.recognitionURL(for: nil), classic)
        XCTAssertEqual(try files.recognitionURL(for: .lang_ca), classic)
        XCTAssertEqual(try files.recognitionURL(for: .japanese), folders[TinyASRPack.japanese.id])
        XCTAssertEqual(try files.recognitionURL(for: .lang_ban), omni)
        let swapped = files.replacingTranslation(.init(model: .voxNexus, url: classic))
        for pack in TinyASRPack.allCases {
            for language in pack.languages where language != .english {
                XCTAssertEqual(try swapped.recognitionURL(for: language), folders[pack.id])
            }
        }
        let en = PipelineFiles(asr: nil, translation: classic, voices: [:], recognitionPreference: .tinyASR,
                               compactASR: [TinyASRPack.latin.id: folders[TinyASRPack.latin.id]!])
        XCTAssertEqual(try en.recognitionURL(for: .english), folders[TinyASRPack.latin.id])
        XCTAssertEqual(en.missingRecognitionPackage(for: .russian), .tinyASR(.east))
        XCTAssertEqual(en.missingRecognitionPackage(for: nil), .whisper)
        let invalid = PipelineFiles(asr: nil, translation: classic, voices: [:], recognitionPreference: .tinyASR,
                                    compactASR: [TinyASRPack.east.id: classic])
        XCTAssertThrowsError(try invalid.recognitionURL(for: .russian))
    }
}
