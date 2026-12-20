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

    func testPairMatrixAcrossOfflineLanguages() throws {
        let enabled = try TranslationLanguage.supported(by: .index9B).map { try XCTUnwrap(SpeechLanguage(rawValue: $0.id)) }
        XCTAssertEqual(enabled.count, 149)
        var count = 0
        for source in enabled {
            for target in enabled where source != target {
                let vox = VoxNexus.languages.contains(source.rawValue) && VoxNexus.languages.contains(target.rawValue)
                XCTAssertEqual(VoxNexus.modelForPair(source: source, target: target), vox ? .voxNexus : .index9B)
                let weak = AutoTranslation.resolve(source: source, target: target, strongDevice: false,
                    installed: { [.index9B, .voxNexus, .index2B].contains($0) })
                XCTAssertEqual(weak, vox ? .voxNexus : .index9B)
                let strong = AutoTranslation.resolve(source: source, target: target, strongDevice: true,
                    installed: { _ in true })
                XCTAssertEqual(strong, vox ? .voxNexus : .index9B)
                count += 1
            }
        }
        XCTAssertEqual(count, 22_052)
        XCTAssertNil(VoxNexus.modelForPair(source: .lang_uk, target: .lang_fi))
        XCTAssertNil(AutoTranslation.resolve(source: .lang_fi, target: .lang_uk, strongDevice: true,
                    installed: { _ in true }))
    }


    func testPairResolutionUsesOnlyTheRemainingModels() {
        XCTAssertNil(VoxNexus.modelForPair(source: .russian, target: .lang_ban))
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .english), .voxNexus)
        XCTAssertEqual(VoxNexus.modelForPair(source: nil, target: .lang_fi), .index9B)
        XCTAssertEqual(VoxNexus.modelForPair(source: .lang_fi, target: .russian), .index9B)
        for strong in [false, true] {
            func pick(_ models: Set<TranslationModel>) -> TranslationModel? {
                AutoTranslation.resolve(source: .russian, target: .english, strongDevice: strong, installed: models.contains)
            }
            XCTAssertNil(pick([.opusBig, .opusTiny, .opusDirections, .index2B]))
            XCTAssertEqual(pick([.voxNexus]), .voxNexus)
            XCTAssertEqual(pick([.index9B]), .index9B)
            XCTAssertEqual(pick([.voxNexus, .index9B]), .voxNexus)
            XCTAssertNil(AutoTranslation.resolve(source: .russian, target: .lang_fi, strongDevice: strong,
                                                  installed: { $0 == .voxNexus }))
            XCTAssertEqual(AutoTranslation.resolve(source: .russian, target: .lang_fi, strongDevice: strong,
                                                    installed: { _ in true }), .index9B)
        }
        for memory: UInt64 in [4_000_000_000, 16_000_000_000, 64_000_000_000] {
            XCTAssertTrue(ModelMemoryAdvice.recommended(.voxNexus, physicalMemory: memory, compactAvailable: true))
            XCTAssertFalse(ModelMemoryAdvice.recommended(.index9B, physicalMemory: memory, compactAvailable: true))
        }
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
