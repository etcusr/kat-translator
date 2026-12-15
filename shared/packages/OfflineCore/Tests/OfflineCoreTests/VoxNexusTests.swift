import XCTest
@testable import OfflineCore

final class VoxNexusTests: XCTestCase {
    func testVoxPlanDefersIndexForMixedListsRegardlessOfLanguageOrder() {
        for targets in [["en", "fi", "kk"], ["fi", "kk", "en"]] {
            let mixed = LanguageSetup(primaryID: "ru", targetIDs: targets)
            XCTAssertTrue(VoxNexus.coversAny(mixed))
        }
        XCTAssertFalse(VoxNexus.coversAny(LanguageSetup(primaryID: "fi", targetIDs: ["ru", "en"])))
    }

    func testPairMatrixAndDirectionalDownloads() throws {
        let enabled = try TranslationLanguage.supported(by: .index9B).map { try XCTUnwrap(SpeechLanguage(rawValue: $0.id)) }
        XCTAssertEqual(enabled.count, 149)
        var count = 0
        for source in enabled {
            for target in enabled where source != target {
                let vox = VoxNexus.languages.contains(source.rawValue) && VoxNexus.languages.contains(target.rawValue)
                let direct = TranslationModel.opusBig.supports(source: source, target: target)
                let available = VoxNexus.modelForPair(source: source, target: target, installed: { _ in false })
                XCTAssertEqual(available, vox ? .voxNexus : direct ? .opusBig : .index9B)
                let installed = VoxNexus.modelForPair(source: source, target: target, directionInstalled: true, installed: { _ in true })
                XCTAssertEqual(installed, vox ? .voxNexus : .opusDirections)
                let weak = AutoTranslation.resolve(source: source, target: target, strongDevice: false,
                    installed: { [.index9B, .voxNexus, .index2B].contains($0) }, directionInstalled: { _, _ in false })
                XCTAssertEqual(weak, vox ? .voxNexus : .index9B)
                let strong = AutoTranslation.resolve(source: source, target: target, strongDevice: true,
                    installed: { _ in true }, directionInstalled: { _, _ in true })
                XCTAssertEqual(strong, .index9B)
                count += 1
            }
        }
        XCTAssertEqual(count, 22_052)
        XCTAssertNil(VoxNexus.modelForPair(source: .lang_uk, target: .lang_fi, directionInstalled: true, installed: { _ in true }))
        XCTAssertNil(AutoTranslation.resolve(source: .lang_fi, target: .lang_uk, strongDevice: true,
                    installed: { _ in true }, directionInstalled: { _, _ in true }))
    }

    func testFinnishDirectionIsIndependentOfReverseAndOfOtherInstalledOpusPackages() throws {
        for (src, dst) in [("ru","fi"),("fi","ru"),("en","fi"),("fi","en")] {
            let from = try XCTUnwrap(SpeechLanguage(rawValue: src)), to = try XCTUnwrap(SpeechLanguage(rawValue: dst))
            func resolve(_ ready: Bool, _ mirror: Bool, _ index: Bool) -> TranslationModel? {
                VoxNexus.modelForPair(source: from, target: to, directionInstalled: ready, directionHosted: mirror,
                                      installed: { $0 == .opusDirections || ($0 == .index9B && index) })
            }
            XCTAssertEqual(resolve(true,true,true), .opusDirections)
            XCTAssertEqual(resolve(false,true,true), .index9B)
            XCTAssertEqual(resolve(false,true,false), .opusDirections)
            XCTAssertEqual(resolve(false,false,false), .index9B)
        }
    }

    func testManualVoxKeepsEverySupportedPairEvenWithIndex() throws {
        let languages = try VoxNexus.languages.map { try XCTUnwrap(SpeechLanguage(rawValue: $0)) }
        for source in languages {
            for target in languages {
                XCTAssertEqual(VoxNexus.modelForPair(source: source, target: target, installed: { _ in
                    XCTFail("A Vox pair should never need to look up Index")
                    return true
                }), .voxNexus)
            }
        }
    }

    func testManualVoxSkipsRetiredIndexAndUses9BWithoutHostedPairs() {
        for (source, target) in [(SpeechLanguage.russian, SpeechLanguage.lang_fi), (.lang_fi, .english)] {
            func model(_ available: Set<TranslationModel>) -> TranslationModel? {
                VoxNexus.modelForPair(source: source, target: target, installed: available.contains)
            }
            XCTAssertEqual(model([.voxNexus]), .index9B)
            XCTAssertEqual(model([.index9B]), .index9B)
            XCTAssertEqual(model([.index2B]), .index9B)
            XCTAssertEqual(model([.index2B, .index9B]), .index9B)
        }
        XCTAssertNil(VoxNexus.modelForPair(source: .russian, target: .lang_ban, installed: { _ in true }))
    }

    func testManualVoxWaitsForDetectionUnlessTargetRequiresIndex() {
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .english, installed: { _ in true }), .voxNexus)
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .lang_fi, installed: { $0 == .index9B }), .index9B)
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .lang_fi, installed: { _ in false }), .index9B)
    }

    func testConfiguredDeviceTiersAndCoverage() {
        let compact: (TranslationModel) -> Bool = { [.voxNexus, .opusTiny].contains($0) }
        func pick(_ s: SpeechLanguage, _ t: SpeechLanguage, _ gb: UInt64, _ strong: Bool = false) -> TranslationModel? {
            CompactTranslation.preferred(source: s, target: t, strongDevice: strong, memory: gb * 1_000_000_000, available: compact)
        }
        XCTAssertEqual(pick(.russian, .english, 4), .voxNexus)
        XCTAssertEqual(pick(.english, .russian, 4), .voxNexus)
        XCTAssertEqual(pick(.russian, .english, 6), .voxNexus)
        XCTAssertEqual(pick(.english, .japanese, 4), .voxNexus)
        XCTAssertEqual(pick(.russian, .japanese, 12, true), .index9B)
        XCTAssertNil(pick(.russian, .russian, 8))
        XCTAssertNil(pick(.russian, .lang_ban, 8))
        XCTAssertNil(CompactTranslation.preferred(source: .russian, target: .english, strongDevice: false,
                                                   memory: 8_000_000_000, available: { _ in false }))
        XCTAssertTrue(ModelMemoryAdvice.recommended(.voxNexus, physicalMemory: 6_000_000_000, compactAvailable: true))
        XCTAssertTrue(ModelMemoryAdvice.recommended(.voxNexus, physicalMemory: 4_000_000_000, compactAvailable: true))
    }
    func testAutomaticResolutionDoesNotInventInstalledFiles() {
        let regular: Set<TranslationModel> = [.index9B, .index2B, .opusBig]
        func select(_ models: Set<TranslationModel>, _ strong: Bool, _ gb: UInt64) -> TranslationModel? {
            AutoTranslation.resolve(source: .russian, target: .english, strongDevice: strong, memory: gb * 1_000_000_000,
                                    installed: models.contains, directionInstalled: { _, _ in false })
        }
        XCTAssertEqual(select(regular, false, 8), .opusBig)
        XCTAssertEqual(select(regular.union([.voxNexus,.opusTiny]), false, 8), .voxNexus)
        XCTAssertEqual(select(regular.union([.voxNexus,.opusTiny]), true, 12), .index9B)
        XCTAssertEqual(select(regular.union([.voxNexus,.opusTiny]), false, 4), .voxNexus)
        XCTAssertNil(select([],false,8))
    }
    func testIdentityAndLanguageLimits() {
        let model = TranslationModel.voxNexus
        XCTAssertEqual(TranslationModel.restoredSelection(model.rawValue), model)
        XCTAssertTrue(model.requiresGemmaTerms)
        XCTAssertTrue(model.supports(source: .chinese, target: .english))
        XCTAssertFalse(model.supports(source: .russian, target: .lang_zh_Hant))
        XCTAssertFalse(model.supports(source: .russian, target: .lang_ban))
        XCTAssertEqual(Set(TranslationLanguage.supported(by: model).map(\.id)), VoxNexus.languages)
        XCTAssertEqual(VoxNexus.languages.count, 31)
        XCTAssertEqual(VoxNexus.digest.count, 64)
    }
    func testBackendWithoutModelCannotTranslate() async {
        let backend = VoxTranslationBackend()
        do {
            _ = try await backend.translate(text: "Hello", source: .english, target: .russian)
            XCTFail("Unloaded backend returned a result")
        } catch PipelineError.modelLoad {} catch { XCTFail("Unexpected error \(error)") }
        backend.cancel()
        await backend.unload()
    }
}
