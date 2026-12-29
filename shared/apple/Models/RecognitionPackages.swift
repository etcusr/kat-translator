import Foundation
import Combine
import OfflineCore

struct RecognitionPackage: Decodable, Identifiable {
    let id: String, title: String, license: String, developmentFolder: String
    let sourceURL: URL
    let parts: [VoicePackagePart]
    var manifest: ModelPackage { ModelPackage(id: id, archiveRoot: id, files: parts.map { PackageFile(path: $0.path, byteCount: $0.byteCount, sha256: $0.sha256) }) }
}

/// Multi-file CoreML packages use the same verified, resumable downloads as other models.
@MainActor final class RecognitionPackages: ObservableObject {
    static let definitions: [RecognitionPackage] = {
        guard let url = Bundle.main.url(forResource: "recognition-packages", withExtension: "json"),
              let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([RecognitionPackage].self, from: data) else {
            preconditionFailure("Invalid recognition package catalog")
        }
        #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
        if let pair = LoopbackPackage.recognitionPair { return pair }
        if let fixture = LoopbackPackage.recognition { return [fixture] + list + TinySpeech.packages }
        #endif
        return list + TinySpeech.packages
    }()
    let downloaders: [ModelDownloader]
    @Published private(set) var directories: [String: URL] = [:]
    @Published private(set) var busyID: String?
    @Published private(set) var localBusyID: String?
    @Published private(set) var errors: [String: String] = [:]
    private let store = PackageStore(root: ModelDownloader.root.appendingPathComponent("RecognitionPackages", isDirectory: true), onUncachedVerification: ModelVerificationStatus.changed)
    private var job: Task<Void, Never>?
    private var assemblies: [String: Task<URL, Error>] = [:]
    private var observers = Set<AnyCancellable>()
    private let pendingKey = "pendingRecognitionPackages"
    init() {
        downloaders = Self.definitions.flatMap { definition in definition.parts.map {
            ModelDownloader(model: ModelDescriptor(id: $0.id, title: definition.title, remoteURL: $0.remoteURL, byteCount: $0.byteCount, sha256: $0.sha256))
        } }
        for downloader in downloaders {
            downloader.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observers)
        }
    }
    func parts(_ definition: RecognitionPackage) -> [ModelDownloader] {
        definition.parts.compactMap { part in downloaders.first { $0.model.id == part.id } }
    }
    var ultra: URL? { directories[RecognitionCatalog.ultraID] }
    private static let compactIDs = Set(TinyASRPack.allCases.map(\.id))
    var hasCompact: Bool { directories.keys.contains(where: Self.compactIDs.contains) }
    var compactDirectories: [String: URL] {
        directories.filter { id, _ in Self.compactIDs.contains(id) }
    }
    func restore() async {
        if Psy2NativeAPI.bundledBinary != nil {
            for profile in Psy2LocalCatalog.profiles {
                do { directories[profile.manifest.id] = try await store.readyDirectory(for: profile.manifest) }
                catch { errors[profile.manifest.id] = error.localizedDescription }
            }
        }
        for definition in Self.definitions {
            do {
                if let ready = try await store.readyDirectory(for: definition.manifest) { directories[definition.id] = ready; continue }
                // Reuse the benchmark files already transferred by cable. Hashes are mandatory;
                // development paths never become inference paths and are never trusted by name.
                let staged = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("DevelopmentModels/" + definition.developmentFolder)
                if FileManager.default.fileExists(atPath: staged.path) {
                    directories[definition.id] = try await store.install(files: Dictionary(uniqueKeysWithValues: definition.parts.map { ($0.path, staged.appendingPathComponent($0.path)) }), package: definition.manifest)
                } else if parts(definition).allSatisfy({ $0.installedURL != nil }) {
                    try await assemble(definition)
                }
            } catch { errors[definition.id] = L10n.text("Не удалось проверить пакет распознавания. Скачайте его заново.") }
        }
        if let ids = UserDefaults.standard.stringArray(forKey: pendingKey) { start(ids: ids) }
    }
    /// Only user-chosen local folders, never executable downloads. The exact
    /// model manifest controls the payload, not a receipt supplied by the folder.
    func importPsy2(_ profile: Psy2LocalProfile, folder: URL) async {
        let id = profile.manifest.id
        guard Psy2NativeAPI.bundledBinary != nil, localBusyID == nil, busyID == nil,
              Psy2LocalCatalog.profiles.contains(where: { $0.manifest == profile.manifest }) else { return }
        localBusyID = id; errors[id] = nil
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() }; localBusyID = nil }
        do {
            let root = ModelDownloader.root.appendingPathComponent("RecognitionPackages", isDirectory: true)
            directories[id] = try await Psy2LocalCatalog.importVerified(profile, folder: folder, root: root)
        } catch { errors[id] = error.localizedDescription }
    }

    func removePsy2(_ profile: Psy2LocalProfile) async {
        let id = profile.manifest.id
        guard localBusyID == nil, busyID == nil else { return }
        localBusyID = id
        defer { localBusyID = nil }
        do { try await store.remove(profile.manifest); directories[id] = nil; errors[id] = nil }
        catch { errors[id] = error.localizedDescription }
    }

    private func assemble(_ definition: RecognitionPackage) async throws {
        if directories[definition.id] != nil { return }
        if let pending = assemblies[definition.id] { _ = try await pending.value; return }
        let items = parts(definition)
        guard items.allSatisfy({ $0.installedURL != nil }) else { throw PackageError.incomplete }
        let files = Dictionary(uniqueKeysWithValues: zip(definition.parts, items).map { ($0.0.path, $0.1.installedURL!) })
        let pending = Task {
            #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
            // Hold the real handoff to PackageStore long enough to inspect it.
            if definition.id == LoopbackPackage.recognition?.id { try await Task.sleep(for: .seconds(42)) }
            #endif
            return try await store.install(files: files, package: definition.manifest)
        }
        assemblies[definition.id] = pending
        let background = DownloadBackgroundWork()
        defer { assemblies[definition.id] = nil; background.end() }
        directories[definition.id] = try await pending.value
        DownloadLiveActivity.changed()
        await DownloadNotifications.ready(definition.id, title: definition.title)
    }

    func assembleCompletedPackages() async {
        for definition in Self.definitions where directories[definition.id] == nil && parts(definition).allSatisfy({ $0.installedURL != nil }) {
            do { try await assemble(definition) } catch { errors[definition.id] = error.localizedDescription }
        }
    }
    #if os(iOS)
    @Published private(set) var cancellingID: String?
    @Published private var monitoredIDs = Set<String>()

    func isMonitoring(_ definition: RecognitionPackage) -> Bool { monitoredIDs.contains(definition.id) }

    /// Rejoin only after an explicit row action and the normal download access check.
    func resumeTransfer(_ definition: RecognitionPackage) {
        let items = parts(definition)
        guard cancellingID == nil, job?.isCancelled != true, !PackageDownloadCoordinator.shared.cancellingBatch,
              assemblies[definition.id] == nil,
              directories[definition.id] == nil, items.contains(where: { $0.state.phase == .paused }),
              !items.contains(where: { !$0.restored || $0.isManaging || $0.state.phase == .downloading })
        else { return }
        guard job != nil else { start(ids: [definition.id]); return }
        monitoredIDs.insert(definition.id)
        UserDefaults.standard.set(monitoredIDs.sorted(), forKey: pendingKey)
        errors[definition.id] = nil
        for item in items where item.installedURL == nil { item.start(resuming: item.state.phase == .paused) }
    }

    // Submissions are concurrent. A completed package must not wait behind a stalled
    // sibling. Re-read the set after each suspension so a row can leave or rejoin it.
    private func monitorTransfers() async {
        while !Task.isCancelled {
            let pending = Self.definitions.filter { monitoredIDs.contains($0.id) && directories[$0.id] == nil }
            guard let first = pending.first else { return }
            if busyID != first.id { busyID = first.id }
            for definition in pending where monitoredIDs.contains(definition.id) {
                guard !Task.isCancelled else { return }
                let items = parts(definition)
                if items.contains(where: { $0.isManaging || [.downloading, .checking].contains($0.state.phase) }) {
                    continue
                }
                do { try await assemble(definition) }
                catch is CancellationError { return }
                catch { errors[definition.id] = L10n.text("Не удалось скачать пакет распознавания. Можно продолжить загрузку.") }
                monitoredIDs.remove(definition.id)
                UserDefaults.standard.set(monitoredIDs.sorted(), forKey: pendingKey)
            }
            if monitoredIDs.isEmpty { return }
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
        }
    }

    func pauseTransfer(_ definition: RecognitionPackage) async {
        let items = parts(definition)
        guard cancellingID == nil, directories[definition.id] == nil, assemblies[definition.id] == nil,
              !items.contains(where: { $0.isManaging }), items.contains(where: { $0.state.phase == .downloading })
        else { return }
        // Exclude the whole package before suspending. Both monitors can otherwise
        // submit a second request for a paused part, including after relaunch.
        if monitoredIDs.remove(definition.id) != nil {
            UserDefaults.standard.set(monitoredIDs.sorted(), forKey: pendingKey)
        }
        PackageDownloadCoordinator.shared.detachFromSetup(items)
        for item in items where item.state.phase == .downloading { await item.pause() }
    }

    func startSetup(ids: Set<String>, excludingParts excluded: Set<String>) {
        let held = Self.definitions.filter { definition in
            definition.parts.contains { excluded.contains($0.id) }
        }
        start(ids: Array(ids.subtracting(held.map(\.id))))
    }

    func canCancelTransfer(_ definition: RecognitionPackage) -> Bool {
        // A setup batch owns its own cancellation and may include other packages.
        guard cancellingID == nil, directories[definition.id] == nil, assemblies[definition.id] == nil,
              job == nil || (busyID == definition.id && UserDefaults.standard.stringArray(forKey: pendingKey) == [definition.id]),
              PackageDownloadCoordinator.shared.currentBatch.ids.isDisjoint(with: definition.parts.map(\.id)) else { return false }
        let items = parts(definition)
        return !items.contains { $0.isManaging } && items.contains {
            $0.installedURL == nil && [.downloading, .paused].contains($0.state.phase)
        }
    }

    func cancelTransfer(_ definition: RecognitionPackage) async {
        guard canCancelTransfer(definition) else { return }
        cancellingID = definition.id
        defer { cancellingID = nil }
        // Stop the monitor before cancelling its transfers. Keep verified files for a later retry.
        let monitor = job
        monitor?.cancel()
        await monitor?.value
        for item in parts(definition) where item.installedURL == nil && [.downloading, .paused].contains(item.state.phase) {
            await item.cancel()
        }
        errors[definition.id] = nil
    }
    #endif

    func start(ids: [String]) {
        #if os(iOS)
        guard cancellingID == nil else { return }
        #endif
        guard job == nil else { return }
        #if os(iOS)
        monitoredIDs = Set(ids)
        #endif
        UserDefaults.standard.set(ids, forKey: pendingKey)
        // Submit the entire set while foregrounded; iOS owns transfers after suspension.
        for definition in Self.definitions where ids.contains(definition.id) && directories[definition.id] == nil {
            #if os(iOS)
            errors[definition.id] = nil
            #endif
            #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
            if LoopbackPackage.recognitionPair == nil && definition.id != LoopbackPackage.recognition?.id {
                DownloadNotifications.started(definition.id)
            }
            #else
            DownloadNotifications.started(definition.id)
            #endif
            for item in parts(definition) where item.installedURL == nil { item.start(resuming: item.state.phase == .paused) }
        }
        job = Task {
            #if os(iOS)
            defer {
                job = nil; busyID = nil; monitoredIDs.removeAll()
                UserDefaults.standard.removeObject(forKey: pendingKey)
            }
            await monitorTransfers()
            #else
            defer { job = nil; busyID = nil; UserDefaults.standard.removeObject(forKey: pendingKey) }
            for definition in Self.definitions where ids.contains(definition.id) && directories[definition.id] == nil {
                busyID = definition.id; errors[definition.id] = nil
                do {
                    for item in parts(definition) {
                        try Task.checkCancellation()
                        if item.installedURL == nil {
                            item.start(resuming: item.state.phase == .paused)
                            while item.isManaging || [.downloading, .checking].contains(item.state.phase) {
                                try await Task.sleep(nanoseconds: 200_000_000)
                            }
                            guard item.installedURL != nil else { throw PackageError.incomplete }
                        }
                    }
                    try Task.checkCancellation(); try await assemble(definition)
                } catch is CancellationError { return }
                catch { errors[definition.id] = L10n.text("Не удалось скачать пакет распознавания. Можно продолжить загрузку."); return }
            }
            #endif
        }
    }
    func waitForDownloads() async { await job?.value }
    func pause() async {
        job?.cancel(); await job?.value
        for item in downloaders where item.state.phase == .downloading { await item.pause() }
    }
    func remove(_ definition: RecognitionPackage) async {
        await pause()
        do {
            try await store.remove(definition.manifest)
            directories[definition.id] = nil
            for item in parts(definition) { await item.cancel(); try await item.store.remove(item.model); await item.clearInstalledReference() }
            // Prevent automatic re-import of a deliberately deleted package on the next launch.
            let staged = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("DevelopmentModels/" + definition.developmentFolder)
            if FileManager.default.fileExists(atPath: staged.path) { try FileManager.default.removeItem(at: staged) }
        } catch { errors[definition.id] = error.localizedDescription }
    }
    func discardAssembly(_ definition: RecognitionPackage) async throws {
        assemblies[definition.id]?.cancel()
        _ = try? await assemblies[definition.id]?.value
        try await store.remove(definition.manifest)
        directories[definition.id] = nil; errors[definition.id] = nil
        let pending = UserDefaults.standard.stringArray(forKey: pendingKey) ?? []
        UserDefaults.standard.set(pending.filter { $0 != definition.id }, forKey: pendingKey)
    }
}


struct Psy2LocalProfile: Identifiable, Sendable {
    let title: String
    let nativeProfile: Int32
    let manifest: ModelPackage
    var id: String { manifest.id }
}
enum Psy2LocalCatalog {
    static let modelFilename = "transcribepsy2-0.6b-q8_0.gguf"
    /// A bounded retry for transient post-install file metadata misses.
    /// No failed integrity check is accepted.
    static func verifiedDirectory(root: URL, package: ModelPackage) async throws -> URL? {
        for attempt in 0..<4 {
            try Task.checkCancellation()
            let store = PackageStore(root: URL(fileURLWithPath: root.path, isDirectory: true))
            if let directory = try await store.readyDirectory(for: package) { return directory }
            guard FileManager.default.fileExists(atPath: root.appendingPathComponent(package.id).path) else { return nil }
            if attempt < 3 { try await Task.sleep(nanoseconds: [50_000_000, 150_000_000, 400_000_000][attempt]) }
        }
        return nil
    }
    static func importVerified(_ profile: Psy2LocalProfile, folder: URL, root: URL) async throws -> URL {
        guard profiles.contains(where: { $0.manifest == profile.manifest && $0.nativeProfile == profile.nativeProfile }) else { throw PackageError.integrity }
        let folder = folder.standardizedFileURL
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink == false else { throw PackageError.unsafePath }
        if let ready = try await verifiedDirectory(root: root, package: profile.manifest) { return ready }
        var files: [String: URL] = [:]
        for part in profile.manifest.files {
            try Task.checkCancellation()
            let source = folder.appendingPathComponent(part.path)
            var parent = source.deletingLastPathComponent()
            while parent.standardizedFileURL.path != folder.path {
                guard parent.path.hasPrefix(folder.path.hasSuffix("/") ? folder.path : folder.path + "/"),
                      try parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
                else { throw PackageError.unsafePath }
                parent = parent.deletingLastPathComponent()
            }
            files[part.path] = source
        }
        let store = PackageStore(root: root)
        _ = try await store.install(files: files, package: profile.manifest)
        guard let directory = try await verifiedDirectory(root: root, package: profile.manifest) else { throw PackageError.integrity }
        return directory
    }

    static let profiles: [Psy2LocalProfile] = [
        .init(title: "TranscribePsy2 0.6B Q8 · Metal", nativeProfile: 0,
            manifest: ModelPackage(id: RecognitionCatalog.psy2MetalID, archiveRoot: "", files: [
                PackageFile(path: "transcribepsy2-0.6b-q8_0.gguf", byteCount: 749639392, sha256: "e214ad8a0ffbb3001d9e8148b925cf39590f5ae680b37a2a1a0e85aae50c65f4")
            ])),
        .init(title: "TranscribePsy2 0.6B · Split15 Core ML", nativeProfile: 1,
            manifest: ModelPackage(id: RecognitionCatalog.psy2SplitID, archiveRoot: "", files: [
                PackageFile(path: "last-six.mlmodelc/analytics/coremldata.bin", byteCount: 243, sha256: "efd9e3ffe969682b4209d15771c2126034e9c02b9c87f3deac13ce9f4b31a3ae"),
                PackageFile(path: "last-six.mlmodelc/coremldata.bin", byteCount: 436, sha256: "48d5946f86ad7908b617083ac1c0b7c059d954ac3362f105a81717b032f117bb"),
                PackageFile(path: "last-six.mlmodelc/metadata.json", byteCount: 2640, sha256: "c28701f6df1da92f32bf9bf812625c5c03b0f1cb1e1075d0b6abf8e78de8bea9"),
                PackageFile(path: "last-six.mlmodelc/model.mil", byteCount: 179086, sha256: "155b421016c91ccb276b684b905b9a07f01b34335fe82c84bcd2568256339c56"),
                PackageFile(path: "last-six.mlmodelc/weights/weight.bin", byteCount: 294299200, sha256: "8bf746db835eb728867182b869f07a30dfc6517678155ac892e8f503738f9989"),
                PackageFile(path: "middle-six.mlmodelc/analytics/coremldata.bin", byteCount: 243, sha256: "e749eb083aa4e51560768e81053e6241e2ae645c3947e35b18ed3c36102f9c88"),
                PackageFile(path: "middle-six.mlmodelc/coremldata.bin", byteCount: 436, sha256: "05a78b14db74d8d8dd8cff49030275daddd81338aca16602cfcc75fbcb7d8e67"),
                PackageFile(path: "middle-six.mlmodelc/metadata.json", byteCount: 2642, sha256: "23de4145182ba5e42a0802f0b214b0c4b12294e8056e42c9ff355d7944584575"),
                PackageFile(path: "middle-six.mlmodelc/model.mil", byteCount: 178930, sha256: "330646a359ff70ce55397aaf813ecb2bf5911d42b4e16193e4a838bba0524836"),
                PackageFile(path: "middle-six.mlmodelc/weights/weight.bin", byteCount: 294299200, sha256: "3e749095a100725ff95f451cc3dce19459853854c6b4b9ac37ea82a4d60f8507"),
                PackageFile(path: "third-six.mlmodelc/analytics/coremldata.bin", byteCount: 243, sha256: "6f4a344a42462d766c6b17556ae0eb964b0ac2a047cf4f6344712c2054503932"),
                PackageFile(path: "third-six.mlmodelc/coremldata.bin", byteCount: 436, sha256: "e7b216596c6c653f3b6b9550e734b77a00ffeff350f2a56aab09e0ed5e47f6b3"),
                PackageFile(path: "third-six.mlmodelc/metadata.json", byteCount: 2641, sha256: "511c47abe9136ef1c083160d2581871182622e7d93fb4f795b74f878f0f31a13"),
                PackageFile(path: "third-six.mlmodelc/model.mil", byteCount: 179086, sha256: "43a92c97bb0c59675e238c5b3439f8f8817ab9541fc370713d1bc887576570fc"),
                PackageFile(path: "third-six.mlmodelc/weights/weight.bin", byteCount: 294299200, sha256: "f07578cc0774409cd36ddbd7c9c3de216a6c90c1d6fbaeb232687e5cda152e0b"),
                PackageFile(path: "transcribepsy2-0.6b-encoder.mlmodelc/analytics/coremldata.bin", byteCount: 243, sha256: "c78eb633cd97955b76c9bda3b8bba676e3cde31cf9d3aef56ea27e9527044b2b"),
                PackageFile(path: "transcribepsy2-0.6b-encoder.mlmodelc/coremldata.bin", byteCount: 460, sha256: "fb0a2b5f533f6ea2311067466080923f272a01c08d1efe2abe786767dbe6a361"),
                PackageFile(path: "transcribepsy2-0.6b-encoder.mlmodelc/metadata.json", byteCount: 3002, sha256: "b95fc624e43d744c424f22232fc8f736b5bb2ef37c89c57b254c086b440a0422"),
                PackageFile(path: "transcribepsy2-0.6b-encoder.mlmodelc/model.mil", byteCount: 192469, sha256: "7f283dc078e3a0fb3de4ee5d7e71ee022d334a8932b3d3374a6be2b587f2a056"),
                PackageFile(path: "transcribepsy2-0.6b-encoder.mlmodelc/weights/weight.bin", byteCount: 302969152, sha256: "4d4a5c8473f0f7a8ba97bc850e7b4e2afa448e9a610ef6aae0d407f48ff775db"),
                PackageFile(path: "transcribepsy2-0.6b-q8_0.gguf", byteCount: 21090816, sha256: "1f7a312f7ced23e5568426c2917e77fa92d4100d34dd69f94440ba6a994be712")
            ]))
    ]
}
