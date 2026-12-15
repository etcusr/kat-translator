import XCTest
@testable import OfflineCore

final class VoxNexusTests: XCTestCase {
    func testVoxPlanDefersIndexForMixedListsRegardlessOfLanguageOrder() {
        for targets in [["en", "fi", "kk"], ["fi", "kk", "en"]] {
            let mixed = LanguageSetup(primaryID: "ru", targetIDs: targets)
            XCTAssertEqual(VoxNexus.setupModel(mixed, installed: { _ in false }), .voxNexus)
            XCTAssertEqual(VoxNexus.setupModel(mixed, installed: { _ in true }), .voxNexus)
        }
        let index = LanguageSetup(primaryID: "fi", targetIDs: ["ru", "en"])
        XCTAssertEqual(VoxNexus.setupModel(index, installed: { _ in false }), .index2B)
        XCTAssertEqual(VoxNexus.setupModel(index, installed: { $0 == .index9B }), .index9B)
    }

    func testManualVoxKeepsEverySupportedPairEvenWithBothIndexes() throws {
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

    func testManualVoxUsesInstalledIndexOrOffersOnlyTheSmallerOne() {
        for (source, target) in [(SpeechLanguage.russian, SpeechLanguage.lang_fi), (.lang_fi, .english)] {
            func model(_ available: Set<TranslationModel>) -> TranslationModel? {
                VoxNexus.modelForPair(source: source, target: target, installed: available.contains)
            }
            XCTAssertEqual(model([.voxNexus]), .index2B)
            XCTAssertEqual(model([.index9B]), .index9B)
            XCTAssertEqual(model([.index2B]), .index2B)
            XCTAssertEqual(model([.index2B, .index9B]), .index2B)
        }
        XCTAssertNil(VoxNexus.modelForPair(source: .russian, target: .lang_ban, installed: { _ in true }))
    }

    func testManualVoxWaitsForDetectionUnlessTargetRequiresIndex() {
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .english, installed: { _ in true }), .voxNexus)
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .lang_fi, installed: { $0 == .index9B }), .index9B)
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .lang_fi, installed: { _ in false }), .index2B)
    }

    func testConfiguredDeviceTiersAndCoverage() {
        let compact: (TranslationModel) -> Bool = { [.voxNexus, .opusTiny].contains($0) }
        func pick(_ s: SpeechLanguage, _ t: SpeechLanguage, _ gb: UInt64, _ strong: Bool = false) -> TranslationModel? {
            CompactTranslation.preferred(source: s, target: t, strongDevice: strong, memory: gb * 1_000_000_000, available: compact)
        }
        XCTAssertEqual(pick(.russian, .english, 4), .opusTiny)
        XCTAssertEqual(pick(.english, .russian, 4), .opusTiny)
        XCTAssertEqual(pick(.russian, .english, 6), .voxNexus)
        XCTAssertEqual(pick(.english, .japanese, 4), .voxNexus)
        XCTAssertEqual(pick(.russian, .japanese, 12, true), .index9B)
        XCTAssertNil(pick(.russian, .russian, 8))
        XCTAssertNil(pick(.russian, .lang_ban, 8))
        XCTAssertNil(CompactTranslation.preferred(source: .russian, target: .english, strongDevice: false,
                                                   memory: 8_000_000_000, available: { _ in false }))
        XCTAssertTrue(ModelMemoryAdvice.recommended(.voxNexus, physicalMemory: 6_000_000_000, compactAvailable: true))
        XCTAssertTrue(ModelMemoryAdvice.recommended(.opusTiny, physicalMemory: 4_000_000_000, compactAvailable: true))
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
        XCTAssertEqual(select(regular.union([.voxNexus,.opusTiny]), false, 4), .opusTiny)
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
        XCTAssertEqual(VoxNexus.languages.count, 32)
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
