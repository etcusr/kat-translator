// Append only to a fresh owned Bn/selected acceptance source copy, after its existing
// MacMLXIntegrationTests. The registered production test file and old hosts stay frozen.
// This tests data continuity across reconstructed binary runs in one owned data root.
// It is not a production installation, live microphone, playback or timing benchmark.
import Foundation
import AVFoundation

private struct E11UpdateFile: Codable, Equatable {
    let bytes: Int64
    let sha256: String
}
private struct E11UpdateInput: Decodable {
    let schema: String
    let phase: String
    let sourceRole: String
    let root: String
    let resources: [String: String]
    let packages: [String]
    let modelFiles: [String: E11UpdateFile]
    let audio: String
    let audioPin: E11UpdateFile
    let audioText: String
    let audioOrigin: String
}
private struct E11UpdateStoredFile: Codable, Equatable {
    let bytes: Int64
    let sha256: String
    let inode: UInt64
    let modified: Double
}
private struct E11UpdateSnapshot: Codable {
    let schema: String
    let phase: String
    let appPID: Int32
    let sourceRole: String
    let root: String
    let container: String
    let bundleID: String
    let originalDefaultsSHA256: String
    let preferences: Data
    let modelIDs: [String: String]
    let packages: [String: String]
    let files: [String: E11UpdateStoredFile]
    let entries: [HistoryEntry]
    let attachments: [String: E11UpdateFile]
    let translations: [String: String]
    let provenance: String
}
private struct E11UpdateContext {
    let input: E11UpdateInput
    let root: URL
    let output: URL
    let bundleID: String
    var data: URL { root.appendingPathComponent("test-data") }
    var control: URL { root.appendingPathComponent("update-control") }
    var originalDefaults: URL { control.appendingPathComponent("original-defaults.plist") }
    func url(_ relative: String) throws -> URL {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."),
                                 "Unsafe update fixture path")
        let raw = root.appendingPathComponent(relative).standardizedFileURL
        let actual = raw.resolvingSymlinksInPath()
        try mlxAcceptanceRequire(actual.path.hasPrefix(root.path + "/") && actual.path == raw.path,
                                 "Update fixture must stay in the owned root without symlinks")
        return actual
    }
}
private let e11UpdatePreferenceKeys = [
    "selectedTranslationModel", "translationAuto", "translationSource", "translationTarget",
    "automaticLanguage", "automaticSpeechText", "memorySaving", "recognitionPreference",
    "historyRecordText", "historyRecordAudio", "historyRecordImages",
    "historyTextCount", "historyAudioCount", "historyImageCount",
    "historyTextDays", "historyAudioDays", "historyImageDays", "historyAppliedPolicy",
    "languageSetupCompleted", "languageSetup", "quickTranslationTarget", "downloadAllPending",
    "unfinishedAutomaticModelLoad"
]
private func e11UpdatePin(_ url: URL) throws -> E11UpdateFile {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    try mlxAcceptanceRequire(values.isRegularFile == true && values.isSymbolicLink == false,
                             "Update input is not a regular file")
    return E11UpdateFile(bytes: Int64(try XCTUnwrap(values.fileSize)), sha256: try mlxAcceptanceSHA(url))
}
private func e11UpdateFileState(_ url: URL) throws -> E11UpdateStoredFile {
    let pin = try e11UpdatePin(url)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let inode = try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    let modified = try XCTUnwrap(attributes[.modificationDate] as? Date).timeIntervalSince1970
    return E11UpdateStoredFile(bytes: pin.bytes, sha256: pin.sha256, inode: inode, modified: modified)
}
private func e11UpdateWrite<T: Encodable>(_ value: T, _ url: URL) throws {
    try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: url.path), "Refusing to overwrite update evidence")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: url, options: .withoutOverwriting)
}
@MainActor private func e11UpdateContext(_ expectedPhase: String) throws -> E11UpdateContext {
    let env = ProcessInfo.processInfo.environment
    guard env["KAT_E11_UPDATE_ACCEPTANCE"] == "1" else { throw XCTSkip("Explicit owned update fixture required") }
    // Preserve the original full fixture guard, including the eight immutable Index files,
    // disposable container, data root, temporary path and active resource receipt.
    _ = try mlxAcceptanceModel()
    let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(root.lastPathComponent.hasPrefix("KatMLXAcceptance-E11-Update-"),
                             "Dedicated update host required")
    let receipt = URL(fileURLWithPath: try XCTUnwrap(env["KAT_E11_UPDATE_INPUT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(receipt.deletingLastPathComponent().path == root.appendingPathComponent("update-control").path,
                             "Wrong immutable update input receipt")
    let digest = try mlxAcceptanceSHA(receipt)
    try mlxAcceptanceRequire(digest == env["KAT_E11_UPDATE_INPUT_SHA256"], "Update input receipt changed")
    let input = try JSONDecoder().decode(E11UpdateInput.self, from: Data(contentsOf: receipt))
    try mlxAcceptanceRequire(input.schema == "kat.e11.update-input.v1" && input.phase == expectedPhase &&
                             input.phase == env["KAT_E11_UPDATE_PHASE"] && input.root == root.path,
                             "Wrong update phase")
    try mlxAcceptanceRequire(["bn-reconstruction", "selected-combination"].contains(input.sourceRole),
                             "Unexpected source role")
    try mlxAcceptanceRequire(expectedPhase != "seed" || input.sourceRole == "bn-reconstruction",
                             "Seed must use the historical Bn source")
    try mlxAcceptanceRequire(expectedPhase != "verify" || input.sourceRole == "selected-combination",
                             "Verify must use the selected source")
    try mlxAcceptanceRequire(expectedPhase != "rollback" || input.sourceRole == "bn-reconstruction",
                             "Rollback must reuse the retained Bn source")
    let output = root.appendingPathComponent("update-results/" + expectedPhase)
    try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: output.path), "Fresh update result required")
    let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
    let context = E11UpdateContext(input: input, root: root, output: output, bundleID: bundleID)
    let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
    try mlxAcceptanceRequire(Bundle.main.bundleURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
                             "Actual update app must be in the dedicated host")
    let executable = try XCTUnwrap(Bundle.main.executableURL).lastPathComponent
    let required = ["MacOS/" + executable, "Frameworks/OpusRuntime.framework/OpusRuntime",
                    "Resources/OpusPython/opus_gpu.py", "Resources/IndexPython/index_mlx.py",
                    "Resources/python/lib/python3.11/os.py"]
    try mlxAcceptanceRequire(required.allSatisfy { input.resources[$0] != nil } && input.resources.count > 100,
                             "Incomplete actual app resource seal")
    for (relative, expected) in input.resources {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."),
                                 "Unsafe resource path")
        let value = try mlxAcceptanceSHA(contents.appendingPathComponent(relative))
        try mlxAcceptanceRequire(value == expected, "Wrong packaged update resource: " + relative)
    }
    try mlxAcceptanceRequire(input.packages.count == 4 && Set(input.packages).count == 4 &&
                             input.modelFiles.count == 36, "Expected Index8, Big18 and two five-file directions")
    try mlxAcceptanceRequire(input.audioOrigin == "own-synthetic-closed-audio", "Synthetic audio provenance required")
    let audio = try context.url(input.audio)
    let audioPin = try e11UpdatePin(audio)
    try mlxAcceptanceRequire(audioPin == input.audioPin, "Owned audio bytes changed")
    try mlxAcceptanceRequire(FileManager.default.fileExists(atPath: context.originalDefaults.path),
                             "Pre-AppModel original preference backup missing")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
    return context
}
@MainActor private func e11UpdatePreferences(_ bundleID: String) throws -> Data {
    let domain = UserDefaults.standard.persistentDomain(forName: bundleID) ?? [:]
    let selected = domain.filter { e11UpdatePreferenceKeys.contains($0.key) }
    return try PropertyListSerialization.data(fromPropertyList: selected, format: .binary, options: 0)
}
private func e11UpdateSamePreferences(_ first: Data, _ second: Data) throws -> Bool {
    let a = try XCTUnwrap(PropertyListSerialization.propertyList(from: first, format: nil) as? NSDictionary)
    let b = try XCTUnwrap(PropertyListSerialization.propertyList(from: second, format: nil) as? NSDictionary)
    return a.isEqual(b)
}
@MainActor private func e11UpdatePackages(_ app: AppModel, _ context: E11UpdateContext) async throws -> [String: URL] {
    // Restore only the four owned packages through the real package APIs. The
    // unrelated retirement/global-download restore flow is not part of this fixture.
    let p = app.packages
    await p.indexMLX.restore()
    await p.opus.restore()
    for id in context.input.packages where id != MacIndexPackage.id && id != OpusPackage.packageID {
        let item = try XCTUnwrap(p.opusDirections.package(id))
        await item.restore()
    }
    var result: [String: URL] = [
        MacIndexPackage.id: try XCTUnwrap(p.indexMLX.directory),
        OpusPackage.packageID: try XCTUnwrap(p.opus.directory)
    ]
    for id in context.input.packages where result[id] == nil {
        result[id] = try XCTUnwrap(p.opusDirections.package(id)?.directory)
    }
    try mlxAcceptanceRequire(Set(result.keys) == Set(context.input.packages), "Actual package IDs differ")
    for (id, url) in result {
        let expected = context.data.appendingPathComponent("TranslationPackages/" + id).path
        try mlxAcceptanceRequire(url.resolvingSymlinksInPath().path == expected, "Package restored outside shared data")
    }
    try mlxAcceptanceRequire(p.translationURL(for: .index9B)?.path == result[MacIndexPackage.id]?.path &&
                             p.translationURL(for: .opusBig)?.path == result[OpusPackage.packageID]?.path &&
                             p.translationURL(for: .opusDirections)?.path == context.data.appendingPathComponent("TranslationPackages").path,
                             "Historical model IDs no longer resolve to the owned packages")
    try mlxAcceptanceRequire(p.opusDirections.installedRoute("en", "es") != nil &&
                             p.opusDirections.installedRoute("es", "en") != nil,
                             "Both actual direction routes must restore")
    try mlxAcceptanceRequire(p.downloaders.allSatisfy {
        $0.state.phase != .downloading && $0.state.phase != .checking && !$0.isManaging && $0.state.receivedBytes == 0
    }, "Unexpected download/verification transfer activity")
    return result
}
@MainActor private func e11UpdateTranslate(_ app: AppModel, text: String) async throws -> String {
    app.selectInputMode(.text)
    await app.load(resultMode: .text)
    try mlxAcceptanceRequire(app.session.isReady && !app.session.isBusy, "Restored actual Text route did not prepare")
    await app.translateText(text)
    let value = app.session.textFields.translatedText
    try mlxAcceptanceRequire(!app.session.isBusy && app.session.textFields.error == nil &&
                             app.session.textFields.sourceText == text && !value.isEmpty,
                             "Actual AppModel translation failed after restoring data")
    return value
}
@MainActor private func e11UpdateSnapshot(_ context: E11UpdateContext, app: AppModel,
                                        packages: [String: URL], translations: [String: String]) async throws -> E11UpdateSnapshot {
    var files: [String: E11UpdateStoredFile] = [:]
    for (relative, expected) in context.input.modelFiles {
        try mlxAcceptanceRequire(relative.hasPrefix("test-data/TranslationPackages/"), "Wrong model layout")
        let state = try e11UpdateFileState(context.url(relative))
        try mlxAcceptanceRequire(state.bytes == expected.bytes && state.sha256 == expected.sha256, "Installed model changed")
        files[relative] = state
    }
    var directories: [String: String] = [:]
    for (id, directory) in packages {
        directories[id] = directory.path
        let relative = "test-data/TranslationPackages/" + id + "/receipt.json"
        files[relative] = try e11UpdateFileState(context.url(relative))
    }
    await app.history.refresh()
    try mlxAcceptanceRequire(app.history.error == nil, "HistoryModel refresh failed")
    let entries = try await app.history.store.list()
    try mlxAcceptanceRequire(entries == app.history.entries, "UI history and actual store disagree")
    var attachments: [String: E11UpdateFile] = [:]
    for entry in entries where entry.hasAudio {
        let name = "test-data/History/" + entry.id.uuidString + ".m4a"
        let url = try context.url(name)
        attachments[name] = try e11UpdatePin(url)
        let audio = try AVAudioFile(forReading: url)
        try mlxAcceptanceRequire(audio.length > 0, "Stored original audio no longer decodes")
    }
    let preferences = try e11UpdatePreferences(context.bundleID)
    let originalSHA = try mlxAcceptanceSHA(context.originalDefaults)
    return E11UpdateSnapshot(schema: "kat.e11.update-snapshot.v1", phase: context.input.phase,
        appPID: ProcessInfo.processInfo.processIdentifier, sourceRole: context.input.sourceRole,
        root: context.root.path, container: URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path,
        bundleID: context.bundleID, originalDefaultsSHA256: originalSHA, preferences: preferences,
        modelIDs: ["index": TranslationModel.index9B.rawValue, "big": TranslationModel.opusBig.rawValue,
                   "directions": TranslationModel.opusDirections.rawValue],
        packages: directories, files: files, entries: entries, attachments: attachments,
        translations: translations,
        provenance: "Owned reconstructed-binary data continuity; synthetic original audio; no production installation/live microphone/playback claim")
}
private func e11UpdateCompare(_ old: E11UpdateSnapshot, _ current: E11UpdateSnapshot) throws {
    try mlxAcceptanceRequire(old.schema == current.schema && old.root == current.root &&
                             old.container == current.container && old.bundleID == current.bundleID,
                             "Data root/container identity changed")
    try mlxAcceptanceRequire(old.appPID != current.appPID, "A fresh actual app process is required")
    try mlxAcceptanceRequire(old.originalDefaultsSHA256 == current.originalDefaultsSHA256, "Original preference backup changed")
    let samePreferences = try e11UpdateSamePreferences(old.preferences, current.preferences)
    try mlxAcceptanceRequire(samePreferences, "Persistent selected settings were not preserved")
    try mlxAcceptanceRequire(old.modelIDs == current.modelIDs && old.packages == current.packages &&
                             old.files == current.files, "Model ID/path/hash/inode/receipt changed or was reinstalled")
    try mlxAcceptanceRequire(old.entries == current.entries && old.attachments == current.attachments,
                             "History IDs/dates/text/kind/audio attachments were not preserved")
}

private func e11UpdateRequireTranslation(_ entry: HistoryEntry, source: String, translation: String) throws {
    try mlxAcceptanceRequire(entry.kind == .translation && entry.source == .english && entry.target == .spanish &&
                             entry.text?.original == source && entry.text?.translation == translation &&
                             !entry.hasAudio && !entry.hasImage,
                             "New stored Text entry does not match the actual EN-to-ES request and output")
}

extension MacMLXIntegrationTests {
    @MainActor func testE11OwnedUpdateSeed() async throws {
        let context = try e11UpdateContext("seed")
        let app = AppModel()
        var report: [String: String] = [:]
        do {
            try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: context.control.appendingPathComponent("baseline.snapshot.json").path),
                                     "Fresh baseline state required")
            let existing = try await app.history.store.list()
            try mlxAcceptanceRequire(existing.isEmpty, "Seed must use an empty owned history")
            let defaults = UserDefaults.standard
            defaults.set(false, forKey: "automaticSpeechText")
            defaults.set(false, forKey: "memorySaving")
            defaults.set(true, forKey: "historyRecordText")
            defaults.set(true, forKey: "historyRecordAudio")
            defaults.set(true, forKey: "historyRecordImages")
            for (key, value) in ["historyTextCount": 13, "historyAudioCount": 7, "historyImageCount": 5,
                                 "historyTextDays": 30, "historyAudioDays": 30, "historyImageDays": 30] {
                defaults.set(value, forKey: key)
            }
            app.packages.setAutoTranslation(false)
            app.languages = LanguageSelection(sourceID: "en", targetID: "es", automaticRequested: false)
            await app.selectTranslation(.opusDirections)
            await app.history.confirmPolicy()
            let packages = try await e11UpdatePackages(app, context)
            let source = "Please keep the two blue boxes beside door seven."
            let translated = try await e11UpdateTranslate(app, text: source)
            report[source] = translated
            await app.history.applyRecordingSettings()
            let audioURL = try context.url(context.input.audio)
            let savedAudioID = try await app.history.store.saveOriginalRecording(audioURL, text: context.input.audioText, language: .russian)
            let audioID = try XCTUnwrap(savedAudioID, "Own original-audio history was not saved")
            await app.shutdown()
            _ = defaults.synchronize()
            let snapshot = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: report)
            try mlxAcceptanceRequire(snapshot.entries.count == 2 && snapshot.attachments.count == 1,
                                     "Baseline must contain exactly the translation and own original audio")
            let recording = try XCTUnwrap(snapshot.entries.first { $0.id == audioID })
            try mlxAcceptanceRequire(recording.kind == .originalRecording && recording.hasAudio && !recording.hasImage &&
                                     recording.source == .russian && recording.target == .russian &&
                                     recording.text?.original == context.input.audioText && recording.text?.translation == "",
                                     "Original recording ID, label or language differs from the submitted owned audio")
            let attachment = "test-data/History/" + audioID.uuidString + ".m4a"
            try mlxAcceptanceRequire(snapshot.attachments[attachment] == context.input.audioPin,
                                     "Stored original recording bytes differ from the owned input")
            let textEntry = try XCTUnwrap(snapshot.entries.first { $0.id != audioID })
            try e11UpdateRequireTranslation(textEntry, source: source, translation: translated)
            try e11UpdateWrite(snapshot, context.control.appendingPathComponent("baseline.snapshot.json"))
            try e11UpdateWrite(snapshot, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "seed", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateVerify() async throws {
        let context = try e11UpdateContext("verify")
        let baseline = context.control.appendingPathComponent("baseline.snapshot.json")
        let baselineSHA = try mlxAcceptanceSHA(baseline)
        try mlxAcceptanceRequire(baselineSHA == ProcessInfo.processInfo.environment["KAT_E11_UPDATE_BASELINE_SHA256"],
                                 "Baseline snapshot changed after the seed run")
        let old = try JSONDecoder().decode(E11UpdateSnapshot.self, from: Data(contentsOf: baseline))
        let app = AppModel()
        do {
            let initialPreferences = try e11UpdatePreferences(context.bundleID)
            let samePreferences = try e11UpdateSamePreferences(old.preferences, initialPreferences)
            try mlxAcceptanceRequire(samePreferences && app.packages.selectedTranslation == .opusDirections &&
                                     !app.packages.autoTranslation && app.languages.sourceID == "en" &&
                                     app.languages.targetID == "es" && !app.languages.automaticRequested,
                                     "New binary did not restore actual saved selections")
            let packages = try await e11UpdatePackages(app, context)
            let initial = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [:])
            try e11UpdateCompare(old, initial)
            try e11UpdateWrite(initial, context.output.appendingPathComponent("before-new-request.json"))
            let source = "Please leave the red box beside the blue table."
            let translated = try await e11UpdateTranslate(app, text: source)
            await app.shutdown()
            let after = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [source: translated])
            try mlxAcceptanceRequire(after.entries.count == old.entries.count + 1 &&
                                     old.entries.allSatisfy { after.entries.contains($0) } &&
                                     after.files == old.files && after.attachments == old.attachments,
                                     "A fresh request damaged prior history or installed models")
            let oldIDs = Set(old.entries.map(\.id))
            let added = after.entries.filter { !oldIDs.contains($0.id) }
            try mlxAcceptanceRequire(added.count == 1, "Exactly one new history ID must be created")
            let addedEntry = try XCTUnwrap(added.first)
            try e11UpdateRequireTranslation(addedEntry, source: source, translation: translated)
            try e11UpdateWrite(after, context.control.appendingPathComponent("candidate.snapshot.json"))
            try e11UpdateWrite(after, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "verify", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateRollback() async throws {
        let context = try e11UpdateContext("rollback")
        let path = context.control.appendingPathComponent("candidate.snapshot.json")
        let digest = try mlxAcceptanceSHA(path)
        try mlxAcceptanceRequire(digest == ProcessInfo.processInfo.environment["KAT_E11_UPDATE_BASELINE_SHA256"],
                                 "Candidate state changed before rollback observation")
        let previous = try JSONDecoder().decode(E11UpdateSnapshot.self, from: Data(contentsOf: path))
        let app = AppModel()
        do {
            let packages = try await e11UpdatePackages(app, context)
            let restored = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [:])
            try e11UpdateCompare(previous, restored)
            let source = "Please keep the receipt until Friday."
            let translated = try await e11UpdateTranslate(app, text: source)
            await app.shutdown()
            let final = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [source: translated])
            try mlxAcceptanceRequire(final.entries.count == previous.entries.count + 1 &&
                                     previous.entries.allSatisfy { final.entries.contains($0) } &&
                                     final.files == previous.files && final.attachments == previous.attachments,
                                     "Retained Bn binary did not preserve candidate-created data")
            let previousIDs = Set(previous.entries.map(\.id))
            let added = final.entries.filter { !previousIDs.contains($0.id) }
            try mlxAcceptanceRequire(added.count == 1, "Rollback request must create one new history ID")
            let addedEntry = try XCTUnwrap(added.first)
            try e11UpdateRequireTranslation(addedEntry, source: source, translation: translated)
            try e11UpdateWrite(final, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "rollback", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateRestorePreferences() throws {
        let context = try e11UpdateContext("cleanup")
        let original = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: context.originalDefaults), format: nil) as? [String: Any])
        // Root reserves this disposable test container through completion. Restore only
        // keys this fixture/startup can change; all other existing settings remain intact.
        for key in e11UpdatePreferenceKeys {
            if let value = original[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        _ = UserDefaults.standard.synchronize()
        let current = UserDefaults.standard.persistentDomain(forName: context.bundleID) ?? [:]
        let beforeSubset = original.filter { e11UpdatePreferenceKeys.contains($0.key) }
        let afterSubset = current.filter { e11UpdatePreferenceKeys.contains($0.key) }
        try mlxAcceptanceRequire(NSDictionary(dictionary: beforeSubset).isEqual(NSDictionary(dictionary: afterSubset)),
                                 "Owned preferences were not restored")
        try e11UpdateWrite(["status": "passed", "scope": "Only declared disposable-domain keys restored; data/history/models retained",
                            "originalDefaultsSHA256": try mlxAcceptanceSHA(context.originalDefaults)],
                           context.output.appendingPathComponent("report.json"))
    }
}

