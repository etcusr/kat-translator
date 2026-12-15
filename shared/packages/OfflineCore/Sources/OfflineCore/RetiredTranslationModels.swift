import Foundation

/// Retired IDs remain decodable in history; only their model files are removed.
public enum RetiredTranslationModels {
    public static let index2BID = TranslationModel.index2B.rawValue

    /// A separate pass also covers upgrades that already ran the original retirement.
    /// This model was a single managed file. Never scan Documents or match by prefix.
    public static func removeIndex2B(root: URL) throws {
        let id = index2BID
        let paths = ["Models/\(id).bin", "Models/\(id).json", "Models/\(id).verified.json", "Downloads/\(id)"]
        for path in paths {
            let item = root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: item.path) {
                guard item.deletingLastPathComponent().resolvingSymlinksInPath().path ==
                        root.resolvingSymlinksInPath().appendingPathComponent(String(path.prefix { $0 != "/" })).path
                else { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.removeItem(at: item)
            }
        }
    }

    public static let ids = [TranslationModel.gemma4B, .mil4B, .mil12B, .qwen9B].map(\.rawValue)
    public static let developmentFilenames = [
        "translategemma-4b-it.Q4_K_M.gguf", "MiLMMT-46-4B-v1.0.Q4_K_M.gguf",
        "MiLMMT-46-12B-v1.0.Q4_K_M.gguf", "Qwen3.5-9B-Q4_K_M.gguf"
    ]

    public static func removeFiles(root: URL, documents: URL) throws {
        let paths = ids.flatMap { id in
            ["Models/\(id).bin", "Models/\(id).json", "Models/\(id).verified.json", "Downloads/\(id)"]
        }
        let urls = paths.map { root.appendingPathComponent($0) } + developmentFilenames.map {
            documents.appendingPathComponent("DevelopmentModels/" + $0)
        }
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public static func migratePreferences(_ defaults: UserDefaults) {
        if defaults.string(forKey: "selectedTranslationModel") == index2BID {
            defaults.set(TranslationModel.voxNexus.rawValue, forKey: "selectedTranslationModel")
            defaults.set(true, forKey: AutoTranslation.preferenceKey)
            defaults.set(false, forKey: "downloadAllPending")
        }
        if defaults.string(forKey: "unfinishedAutomaticModelLoad") == index2BID {
            defaults.removeObject(forKey: "unfinishedAutomaticModelLoad")
        }
        if let data = defaults.data(forKey: "currentDownloadBatch"),
           var batch = try? JSONDecoder().decode(DownloadBatch.self, from: data), batch.ids.contains(index2BID) {
            batch.discard(index2BID)
            if let encoded = try? JSONEncoder().encode(batch) {
                defaults.set(encoded, forKey: "currentDownloadBatch")
                defaults.set(false, forKey: "downloadAllPending")
            }
        }
        if let old = defaults.string(forKey: "selectedTranslationModel"), ids.contains(old) {
            defaults.set(TranslationModel.index9B.rawValue, forKey: "selectedTranslationModel")
            defaults.set(false, forKey: "downloadAllPending")
        }
        if defaults.string(forKey: "translationSource") == "uk" || defaults.string(forKey: "translationTarget") == "uk" {
            // Keep the other side. Show setup before first use of the replacement pair.
            let source = defaults.string(forKey: "translationSource") ?? "ru"
            let target = defaults.string(forKey: "translationTarget") ?? "en"
            let nextSource = source == "uk" ? (target == "en" ? "ru" : "en") : source
            let nextTarget = target == "uk" ? (nextSource == "en" ? "ru" : "en") : target
            defaults.set(nextSource, forKey: "translationSource")
            defaults.set(nextTarget, forKey: "translationTarget")
            defaults.set(true, forKey: "reviewChangedLanguagePair")
        }
        // The traditional-script entry is retired, not ordinary Chinese.
        for key in ["translationSource", "translationTarget", "quickTranslationTarget"] {
            if defaults.string(forKey: key) == "zh-Hant" { defaults.set("zh", forKey: key) }
        }
        if let data = defaults.data(forKey: "languageSetup"),
           var setup = try? JSONDecoder().decode(LanguageSetup.self, from: data),
           setup.primaryID == "zh-Hant" || setup.targetIDs.contains("zh-Hant") || setup.primaryID == "uk" || setup.targetIDs.contains("uk") {
            if setup.primaryID == "uk" || setup.targetIDs.contains("uk") {
                defaults.set(false, forKey: "downloadAllPending")
                setup.targetIDs.removeAll { $0 == "uk" }
                if setup.primaryID == "uk" {
                    setup.primaryID = setup.targetIDs.first ?? defaults.string(forKey: "translationSource") ?? "ru"
                }
            }
            if setup.primaryID == "zh-Hant" { setup.primaryID = "zh" }
            setup.targetIDs = setup.targetIDs.map { $0 == "zh-Hant" ? "zh" : $0 }
            var seen = Set([setup.primaryID])
            setup.targetIDs = setup.targetIDs.filter { seen.insert($0).inserted }
            if let updated = try? JSONEncoder().encode(setup) { defaults.set(updated, forKey: "languageSetup") }
        }
    }
}
