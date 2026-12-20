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

    /// Match old model, GPU, direction and individual file IDs only in preferences.
    /// Disk cleanup uses the exact allowlist below, never the ID prefix.
    public static func isLegacyPackage(_ id: String) -> Bool {
        id.hasPrefix("opus-") || id == "kat-opus-tiny"
    }

    public static func migratePreferences(_ defaults: UserDefaults) {
        if let selected = defaults.string(forKey: "selectedTranslationModel"), selected == index2BID || isLegacyPackage(selected) {
            defaults.set(TranslationModel.voxNexus.rawValue, forKey: "selectedTranslationModel")
            defaults.set(true, forKey: AutoTranslation.preferenceKey)
            defaults.set(false, forKey: "downloadAllPending")
        }
        if let pending = defaults.string(forKey: "unfinishedAutomaticModelLoad"), pending == index2BID || isLegacyPackage(pending) {
            defaults.removeObject(forKey: "unfinishedAutomaticModelLoad")
        }
        if let data = defaults.data(forKey: "currentDownloadBatch"),
           var batch = try? JSONDecoder().decode(DownloadBatch.self, from: data), batch.ids.contains(where: { $0 == index2BID || isLegacyPackage($0) }) {
            for id in batch.ids where id == index2BID || isLegacyPackage(id) { batch.discard(id) }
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

/// The pre-retirement catalog. TranslationPackages is shared with Index MLX.
/// Never interpret a receipt, session identifier or user preference as a path.
public enum RetiredOpus {
    private static let routes = """
        zle-de de-zle zle-fr fr-zle zle-es es-zle zle-it it-zle zle-pt pt-zle zle-fi fi-zle
        zle-zle zle-zlw zlw-zle zle-zls zls-zle zle-gmq gmq-zle en-es en-fr en-it en-bg en-el
        en-et en-hu en-lt en-lv en-ro en-tr en-pt en-ar en-fi en-gmq en-ces_slk en-cat_oci_spa
        fr-en it-en ar-en bg-en el-en et-en fi-en hu-en lt-en lv-en tr-en he-en cat_oci_spa-en
        ces_slk-en zlw-en sh-en zls-en gmq-en
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    static let packageIDs: Set<String> = Set(routes.map {
        "opus-tc-big-" + $0.replacingOccurrences(of: "_", with: "-") + "-int8"
    } + [TranslationModel.opusTiny.rawValue, TranslationModel.opusBig.rawValue, "opus-mt-big-gpu-fp16"])

    static let partIDs: Set<String> = {
        let cpu = ["config-json", "model-bin", "shared_vocabulary-json", "source-spm", "target-spm"]
        let gpu = ["README-md", "config-json", "generation_config-json", "model-safetensors", "source-spm",
                   "special_tokens_map-json", "target-spm", "tokenizer_config-json", "vocab-json"]
        var parts = Set<String>()
        for route in routes {
            for file in cpu { parts.insert("opus-\(route)-\(file)") }
        }
        for route in ["en-zle", "zle-en"] {
            for file in cpu + ["LICENSE-CC-BY-4-0-txt"] { parts.insert("opus-big-\(route)-\(file)") }
            for file in gpu { parts.insert("opus-gpu-\(route)-\(file)") }
        }
        return parts
    }()

    private static let transferIDs = packageIDs.union(partIDs)
    private static let modelFiles = Set(transferIDs.flatMap { [$0 + ".bin", $0 + ".json", $0 + ".verified.json"] })
    private static let packageFiles = packageIDs.union(packageIDs.map { $0 + ".verified.json" })

    // List just the managed directory. Do not follow a link to a different store.
    private static func children(_ directory: URL) throws -> [URL] {
        let fm = FileManager.default
        do {
            guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory
            else { return [] }
            return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    public struct Transfer: Sendable {
        public let id: String
        public let resumeData: Data?
    }

    /// The downloader persisted a task ID before resuming a transfer. Paused downloads
    /// retain a system-managed partial file even after the active task ID is cleared.
    public static func pendingTransfers(root: URL) throws -> [Transfer] {
        struct Record: Decodable { let taskID: Int? }
        var pending: [Transfer] = []
        for dir in try children(root.appendingPathComponent("Downloads")) where transferIDs.contains(dir.lastPathComponent) {
            let entries = try children(dir)
            func read(_ name: String) throws -> Data? {
                guard let file = entries.first(where: { $0.lastPathComponent == name }) else { return nil }
                let flags = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard flags.isRegularFile == true, flags.isSymbolicLink != true else { return nil }
                return try Data(contentsOf: file)
            }
            let resume = try read("resume.data")
            if resume == nil {
                guard let data = try read("transfer.json") else { continue }
                if let record = try? JSONDecoder().decode(Record.self, from: data), record.taskID == nil { continue }
            }
            pending.append(Transfer(id: dir.lastPathComponent, resumeData: resume))
        }
        return pending
    }

    private static func isInterruptedAssembly(_ url: URL) throws -> Bool {
        let name = url.lastPathComponent
        guard name.hasPrefix("staging-"), UUID(uuidString: String(name.dropFirst(8))) != nil else { return false }
        let entries = try children(url)
        if let receipt = entries.first(where: { $0.lastPathComponent == "receipt.json" }) {
            let flags = try receipt.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard flags.isRegularFile == true, flags.isSymbolicLink != true,
                  let data = try? Data(contentsOf: receipt),
                  let package = try? JSONDecoder().decode(ModelPackage.self, from: data) else { return false }
            return packageIDs.contains(package.id)
        }
        // A killed assembly may not have written a receipt yet. Only accept
        // layouts of the former paired models or a single known direction.
        let names = Set(entries.map(\.lastPathComponent))
        let dirs = names.subtracting(["LICENSE.txt", "NOTICE.txt"])
        guard let first = dirs.first else { return false }
        return dirs.isSubset(of: ["en-ru", "ru-en"]) || dirs.isSubset(of: ["en-zle", "zle-en"])
            || (dirs.count == 1 && routes.contains(first))
    }

    public static func removeFiles(root: URL) throws {
        var firstFailure: Error?
        for (folder, names) in [("Downloads", transferIDs), ("Models", modelFiles), ("TranslationPackages", packageFiles)] {
            let directory = root.appendingPathComponent(folder)
            for item in try children(directory) {
                do {
                    if try names.contains(item.lastPathComponent) || (folder == "TranslationPackages" && isInterruptedAssembly(item)) {
                        try FileManager.default.removeItem(at: item)
                    }
                } catch {
                    if firstFailure == nil { firstFailure = error }
                }
            }
        }
        if let firstFailure { throw firstFailure }
    }
}
