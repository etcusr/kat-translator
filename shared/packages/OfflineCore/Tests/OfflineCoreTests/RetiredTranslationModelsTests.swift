import XCTest
@testable import OfflineCore

final class RetiredTranslationModelsTests: XCTestCase {
    func testRemovalPreservesOtherModelsVoicesHistoryAndASR() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let removed = RetiredTranslationModels.ids.flatMap {
            ["Models/\($0).bin", "Models/\($0).json", "Models/\($0).verified.json",
             "Downloads/\($0)/resume.data", "Downloads/\($0)/staging-1.bin"]
        } + RetiredTranslationModels.developmentFilenames.map { "Documents/DevelopmentModels/" + $0 }
        let retained = ["Models/index-translate-9b-q4km.bin", "Models/whisper-large-v3-turbo-f16.bin",
                        "Translationshared/packages/opus-mt-big-en-zle-int8/en-zle/model.bin", "Voiceshared/packages/ru/model.onnx",
                        "History/history.json", "Models/qwen35-9b-q4km-unrelated.bin",
                        "Documents/DevelopmentModels/qwen3-asr-06b/model.safetensors"]
        for path in removed + retained {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
        }
        try RetiredTranslationModels.removeFiles(root: root, documents: root.appendingPathComponent("Documents"))
        try RetiredTranslationModels.removeFiles(root: root, documents: root.appendingPathComponent("Documents"))
        for path in removed { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path), path) }
        for path in retained { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), Data(path.utf8)) }
    }

    func testRetiredSelectionFallsBackAndOldHistoryIDsStillDecode() throws {
        XCTAssertEqual(TranslationModel.selectable, [.voxNexus, .index9B])
        for id in RetiredTranslationModels.ids {
            XCTAssertEqual(TranslationModel.restoredSelection(id), .index9B)
            XCTAssertEqual(try JSONDecoder().decode(TranslationModel.self, from: JSONEncoder().encode(id)).rawValue, id)
        }
        XCTAssertEqual(TranslationModel.restoredSelection(TranslationModel.opusBig.rawValue), .voxNexus)
    }

    func testUpgradeRetiresOnlyIndex2BOnRepeatedLaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = RetiredTranslationModels.index2BID
        let remove = ["Models/\(id).bin", "Models/\(id).json", "Models/\(id).verified.json",
                      "Downloads/\(id)/resume.data", "Downloads/\(id)/transfer.json", "Downloads/\(id)/staging-1.bin"]
        let keep = ["Models/\(id)-other.bin", "Downloads/\(id)-other/resume.data",
                    "Models/index-translate-9b-q4km.bin", "Models/voxnexus-mt-06b-q4-0.bin",
                    "TranslationPackages/opus-tc-big-fi-zle-int8/receipt.json", "History/history.json",
                    "Models/whisper-large-v3-turbo-f16.bin", "Voices/fi/voice.bin"]
        for path in remove + keep {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "removedGemmaMiLQwenTranslationV1")
        defaults.set(false, forKey: AutoTranslation.preferenceKey)
        defaults.set(id, forKey: "selectedTranslationModel")
        defaults.set(id, forKey: "unfinishedAutomaticModelLoad")
        defaults.set(true, forKey: "downloadAllPending")
        defaults.set("fi", forKey: "translationSource")
        defaults.set("ru", forKey: "translationTarget")
        var batch = DownloadBatch()
        batch.include([id, "voice"].map { DownloadRequirement(id: $0, bytes: 42, installed: false) })
        defaults.set(try JSONEncoder().encode(batch), forKey: "currentDownloadBatch")
        for _ in 1...2 {
            try RetiredTranslationModels.removeIndex2B(root: root)
            RetiredTranslationModels.migratePreferences(defaults)
        }
        for path in remove { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)) }
        for path in keep { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), Data(path.utf8)) }
        XCTAssertEqual(defaults.string(forKey: "selectedTranslationModel"), TranslationModel.voxNexus.rawValue)
        XCTAssertTrue(defaults.bool(forKey: AutoTranslation.preferenceKey))
        XCTAssertFalse(defaults.bool(forKey: "downloadAllPending"))
        XCTAssertNil(defaults.string(forKey: "unfinishedAutomaticModelLoad"))
        XCTAssertEqual(defaults.string(forKey: "translationSource"), "fi")
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "ru")
        let updated = try JSONDecoder().decode(DownloadBatch.self, from: XCTUnwrap(defaults.data(forKey: "currentDownloadBatch")))
        XCTAssertEqual(updated.ids, ["voice"])
        XCTAssertEqual(try JSONDecoder().decode(TranslationModel.self, from: JSONEncoder().encode(id)), .index2B)
        XCTAssertFalse(TranslationModel.index2B.supports(source: .english, target: .russian))
    }

    func testUkrainianStaysInHistorySelectionsAndSetup() throws {
        XCTAssertEqual(try JSONDecoder().decode(SpeechLanguage.self, from: Data(#""uk""#.utf8)), .lang_uk)
        XCTAssertTrue(SpeechLanguage.lang_uk.hasVoice)
        XCTAssertEqual(SpeechLanguage.lang_uk.whisperCode, "uk")
        XCTAssertEqual(TinyASRPack.pack(for: .lang_uk), .east)
        XCTAssertTrue(LanguageSelection(sourceID: "uk", targetID: "ru").isAvailable)
        XCTAssertEqual(LanguageSetup.initial(preferredLanguages: ["uk-UA"]).primaryID, "uk")
        XCTAssertTrue(TranslationModel.index9B.supports(source: .english, target: .lang_uk))
        XCTAssertFalse(TranslationModel.voxNexus.supports(source: .english, target: .lang_uk))
        for model in TranslationModel.selectable {
            XCTAssertTrue(TranslationLanguage.selectable(for: model, automatic: true).contains { $0.id == "uk" })
        }
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        for (source, target) in [("uk", "fi"), ("ru", "uk")] {
            defaults.set(source, forKey: "translationSource")
            defaults.set(target, forKey: "translationTarget")
            defaults.set("uk", forKey: "quickTranslationTarget")
            defaults.set(true, forKey: "downloadAllPending")
            let setup = LanguageSetup(primaryID: source, targetIDs: [target, "en"])
            XCTAssertTrue(setup.isValid)
            XCTAssertEqual(setup.recommendedTranslation, source == "uk" ? .index9B : .voxNexus)
            let data = try JSONEncoder().encode(setup)
            defaults.set(data, forKey: "languageSetup")
            RetiredTranslationModels.migratePreferences(defaults)
            RetiredTranslationModels.migratePreferences(defaults)
            XCTAssertFalse(defaults.bool(forKey: "reviewChangedLanguagePair"))
            XCTAssertTrue(defaults.bool(forKey: "downloadAllPending"))
            XCTAssertEqual(defaults.string(forKey: "translationSource"), source)
            XCTAssertEqual(defaults.string(forKey: "translationTarget"), target)
            XCTAssertEqual(defaults.string(forKey: "quickTranslationTarget"), "uk")
            XCTAssertEqual(defaults.data(forKey: "languageSetup"), data)
        }
    }

    func testPreferenceMigrationIsScoped() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(TranslationModel.qwen9B.rawValue, forKey: "selectedTranslationModel")
        defaults.set("zh-Hant", forKey: "translationSource")
        defaults.set("ru", forKey: "translationTarget")
        defaults.set("zh-Hant", forKey: "quickTranslationTarget")
        defaults.set("unchanged", forKey: "history")
        defaults.set(true, forKey: "downloadAllPending")
        defaults.set(try JSONEncoder().encode(LanguageSetup(primaryID: "ru", targetIDs: ["zh", "zh-Hant", "en"])), forKey: "languageSetup")
        RetiredTranslationModels.migratePreferences(defaults)
        RetiredTranslationModels.migratePreferences(defaults)
        XCTAssertEqual(defaults.string(forKey: "selectedTranslationModel"), TranslationModel.index9B.rawValue)
        XCTAssertEqual(defaults.string(forKey: "translationSource"), "zh")
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "ru")
        XCTAssertEqual(defaults.string(forKey: "quickTranslationTarget"), "zh")
        XCTAssertEqual(defaults.string(forKey: "history"), "unchanged")
        XCTAssertFalse(defaults.bool(forKey: "downloadAllPending"))
        XCTAssertEqual(try JSONDecoder().decode(LanguageSetup.self, from: XCTUnwrap(defaults.data(forKey: "languageSetup"))).targetIDs, ["zh", "en"])
        defaults.set(TranslationModel.opusBig.rawValue, forKey: "selectedTranslationModel")
        RetiredTranslationModels.migratePreferences(defaults)
        XCTAssertEqual(defaults.string(forKey: "selectedTranslationModel"), TranslationModel.voxNexus.rawValue)
    }

    func testRetiredPackageMigrationRetainsHistoryAndOtherDownloads() throws {
        for old in [TranslationModel.opusTiny, .opusBig, .opusDirections] {
            let name = UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { prefs.removePersistentDomain(forName: name) }
            XCTAssertEqual(try JSONDecoder().decode(TranslationModel.self, from: JSONEncoder().encode(old)), old)
            XCTAssertNil(old.modelCardURL)
            XCTAssertFalse(old.supports(source: .english, target: .russian))
            prefs.set(old.rawValue, forKey: "selectedTranslationModel")
            prefs.set(old.rawValue, forKey: "unfinishedAutomaticModelLoad")
            prefs.set(true, forKey: "downloadAllPending")
            prefs.set(Data(#"{"ids":["opus-gpu-model","opus-tc-big-fi-zle-int8","voice"]}"#.utf8), forKey: "currentDownloadBatch")
            for _ in 0..<2 { RetiredTranslationModels.migratePreferences(prefs) }
            XCTAssertEqual(prefs.string(forKey: "selectedTranslationModel"), TranslationModel.voxNexus.rawValue)
            XCTAssertTrue(prefs.bool(forKey: AutoTranslation.preferenceKey))
            XCTAssertNil(prefs.string(forKey: "unfinishedAutomaticModelLoad"))
            XCTAssertFalse(prefs.bool(forKey: "downloadAllPending"))
            let batch = try JSONDecoder().decode(DownloadBatch.self, from: XCTUnwrap(prefs.data(forKey: "currentDownloadBatch")))
            XCTAssertEqual(batch.ids, ["voice"])
        }
    }

    func testOnlineCatalogIsIndependentOfLocalEngines() {
        XCTAssertEqual(TranslationLanguage.online.count, 151)
        XCTAssertEqual(Set(TranslationLanguage.online.map(\.id)).subtracting(TranslationLanguage.supported(by: .index9B).map(\.id)), ["ban"])
        XCTAssertNil(AutoTranslation.resolve(source: .russian, target: .lang_ban, strongDevice: true, installed: { _ in true }))
    }

    func testOnlyBalineseIsOutsideIndexAndTraditionalChineseIsUnavailable() {
        XCTAssertFalse(TranslationLanguage.details(.lang_zh_Hant).available)
        for model in TranslationModel.selectable {
            XCTAssertFalse(TranslationLanguage.supported(by: model).contains { $0.id == "zh-Hant" })
        }
        XCTAssertEqual(TranslationLanguage.catalog.filter { $0.available && !$0.connected(to: .index9B) }.map(\.id), ["ban"])
        XCTAssertTrue(TranslationLanguage.details(.chinese).connected(to: .index9B))
        XCTAssertFalse(LanguageSetup(primaryID: "ru", targetIDs: ["ban"]).isValid)
        XCTAssertEqual(LanguageSelection(sourceID: "zh-Hant", targetID: "en").sourceID, "zh")
    }

    func testCleanupOfAllOpusPackagesAndPartsIsRepeatableAndIsolated() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try RetiredOpus.removeFiles(root: root)
        XCTAssertEqual(RetiredOpus.packageIDs.count, 57)
        XCTAssertEqual(RetiredOpus.partIDs.count, 300)
        XCTAssertTrue(RetiredOpus.partIDs.contains("opus-cat_oci_spa-en-model-bin"))
        XCTAssertTrue(RetiredOpus.packageIDs.contains("opus-tc-big-cat-oci-spa-en-int8"))
        func create(_ path: String, _ contents: String = "weights") throws {
            let item = root.appendingPathComponent(path)
            try fm.createDirectory(at: item.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contents.utf8).write(to: item)
        }
        let tiny = "opus-mt-tiny-en-ru-int8"
        let part = "opus-gpu-en-zle-model-safetensors"
        let staging = "TranslationPackages/staging-" + UUID().uuidString
        let index = "TranslationPackages/staging-" + UUID().uuidString
        let assembled = "TranslationPackages/staging-" + UUID().uuidString
        let keepAssembly = "TranslationPackages/staging-" + UUID().uuidString
        let removed = RetiredOpus.packageIDs.flatMap {
            ["TranslationPackages/\($0)/receipt.json", "TranslationPackages/\($0).verified.json"]
        } + RetiredOpus.partIDs.map { "Models/\($0).bin" } + [
            "Models/\(part).json", "Models/\(part).verified.json", "Downloads/\(part)/resume.data",
            "Downloads/\(part)/staging-7.bin", "Downloads/\(tiny)/import.partial",
            "\(staging)/zle-en/model.bin", "TranslationPackages/\(tiny)/ru-en/model.bin"
        ]
        let kept = ["History/history.json", "Models/index-translate-9b-q4km.bin", "Models/voxnexus-mt-06b-q4-0.bin",
                    "TranslationPackages/index-mlx/weights.safetensors", "\(index)/config.json",
                    "TranslationPackages/opus-extra/receipt.json", "Downloads/\(part)-other/transfer.json",
                    "Models/opus-note.bin", "VoicePackages/ru/model.onnx", "Models/whisper-large-v3-turbo-f16.bin",
                    "Recordings/family.opus", "Documents/Kat-OPUS-Tiny-RU-EN.tar.bz2", "Downloads/\(part)-backup/resume.data"]
        for path in removed + kept { try create(path, path) }
        try create("Downloads/\(part)/transfer.json", #"{"taskID":7}"#)
        try create("Downloads/opus-big-en-zle-source-spm/transfer.json", #"{"state":{"phase":"idle"}}"#)
        for (dir, id) in [(assembled, tiny), (keepAssembly, "index-mlx")] {
            let receipt = ModelPackage(id: id, archiveRoot: id, files: [])
            try create(dir + "/receipt.json", String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self))
        }
        let paused = "opus-zle-fr-model-bin"
        try create("Downloads/\(paused)/transfer.json", #"{"state":{"phase":"paused"}}"#)
        try create("Downloads/\(paused)/resume.data", "paused only")
        let active = "opus-en-es-config-json"
        try create("Downloads/\(active)/transfer.json", #"{"taskID":4}"#)
        let transfers = try RetiredOpus.pendingTransfers(root: root)
        XCTAssertEqual(Set(transfers.map(\.id)), [part, paused, active])
        XCTAssertEqual(transfers.first { $0.id == paused }?.resumeData, Data("paused only".utf8))
        XCTAssertNil(transfers.first { $0.id == active }?.resumeData)
        for _ in 0..<2 { try RetiredOpus.removeFiles(root: root) }
        XCTAssertTrue(try RetiredOpus.pendingTransfers(root: root).isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent(keepAssembly + "/receipt.json").path))
        for path in removed + [assembled, "Downloads/\(paused)", "Downloads/\(active)", "Downloads/\(part)", "Downloads/opus-big-en-zle-source-spm", staging] {
            XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent(path).path), path)
        }
        for path in kept { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), Data(path.utf8)) }
    }

    func testOpusCleanupDoesNotFollowLinksOutsideManagedStorage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let other = root.appendingPathComponent("User")
        let file = other.appendingPathComponent("opus-big-en-zle-model-bin.bin")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data([1]).write(to: file)
        try fm.createSymbolicLink(at: root.appendingPathComponent("Models"), withDestinationURL: other)
        let dir = root.appendingPathComponent("TranslationPackages")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("opus-mt-tiny-en-ru-int8"), withDestinationURL: other)
        try RetiredOpus.removeFiles(root: root)
        XCTAssertEqual(try Data(contentsOf: file), Data([1]))
    }
}
