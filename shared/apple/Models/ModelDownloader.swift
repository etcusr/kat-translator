import Foundation
import Combine
import OfflineCore

/// The data comes from first-party asset packs, never a gated network URL.
/// Keep receipts stable if a future version changes delivery channels.
enum CompactPack: String {
    case vox = "kat-vox-06b"
    case tiny = "kat-opus-tiny"
    var model: TranslationModel { self == .vox ? .voxNexus : .opusTiny }
    var filename: String { self == .vox ? VoxNexus.filename : OpusTiny.filename }
    var descriptor: ModelDescriptor {
        ModelDescriptor(id: model.rawValue, title: model.title,
                        remoteURL: URL(string: "kat-pack://" + rawValue)!,
                        byteCount: self == .vox ? VoxNexus.bytes : OpusTiny.archiveBytes,
                        sha256: self == .vox ? VoxNexus.digest : OpusTiny.archiveDigest)
    }
    static let available = Bundle.main.url(forResource: "KatCompact", withExtension: "plist") != nil
    static var voxAvailable: Bool { available && VoxNexus.binary != nil && terms != nil }
    static let terms: String? = {
        var documents = [String]()
        for name in ["NOTICE", "LICENSE", "GEMMA_TERMS", "ENGINE", "JSON"] {
            guard let url = Bundle.main.url(forResource: "VoxNexus-" + name, withExtension: "txt"),
                  let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
            documents.append(text)
        }
        return documents.joined(separator: "\n\n")
    }()
}

@MainActor
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = ModelDownloader(model: .turbo)
    #if os(iOS)
    // Reconnect on an old background-session callback only; do not start new F16 downloads.
    static let legacyWhisper = ModelDownloader(model: SharedModelAssets.turboDefault)
    #endif
    nonisolated static let sessionID = "org.openoffline.translator.models.v1"
    nonisolated static let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OfflineTranslator", isDirectory: true)
    static var backgroundCompletions: [String: () -> Void] = [:]
    nonisolated let transferRoot: URL
    nonisolated let identifier: String
    let model: ModelDescriptor
    let store: ModelStore
    @Published private(set) var state = TransferState(expectedBytes: ModelDescriptor.turbo.byteCount)
    @Published private(set) var installedURL: URL?
    @Published private(set) var isManaging = false
    @Published private(set) var restored = false
    @Published private(set) var allowCellular = false
    private var cellularObserver: AnyCancellable?
    private var taskAllowsCellular: Bool?
    private lazy var tinyPackages = PackageStore(root: Self.root.appendingPathComponent("TranslationPackages"))
    var compactPack: CompactPack? {
        guard model.remoteURL.scheme == "kat-pack", let name = model.remoteURL.host else { return nil }
        return CompactPack(rawValue: name)
    }
    private var packTask: Task<Void, Never>?
    #if os(iOS)
    private var packRequest: NSBundleResourceRequest?
    #endif
    private var currentTask: URLSessionDownloadTask?
    private var verification: Task<Void, Never>?
    private var verificationGeneration: Int?
    private var storedTaskID: Int?
    private var lastPersist = Date.distantPast
    private var session: URLSession?
    private var sessionRestored = false
    private var restoreStarted = false
    private var recordURL: URL { transferRoot.appendingPathComponent("transfer.json") }
    private var resumeURL: URL { transferRoot.appendingPathComponent("resume.data") }
    private struct Record: Codable {
        var state: TransferState
        var taskID: Int?
        var allowCellular: Bool
        var taskAllowsCellular: Bool?
    }
    init(model: ModelDescriptor) {
        self.model = model
        transferRoot = model.transferStorageKey.map { Self.root.appendingPathComponent("Downloads/" + $0) } ?? Self.root
        identifier = model.transferStorageKey.map { Self.sessionID + "." + $0 } ?? Self.sessionID
        store = ModelStore(root: Self.root.appendingPathComponent("Models", isDirectory: true), onUncachedVerification: ModelVerificationStatus.changed)
        super.init()
        state = TransferState(expectedBytes: model.byteCount)
        do {
            try Self.prepareTransferRoot(transferRoot, dataRoot: Self.root)
            if let data = try? Data(contentsOf: recordURL), let record = try? JSONDecoder().decode(Record.self, from: data) {
                state = record.state; storedTaskID = record.taskID; taskAllowsCellular = record.taskAllowsCellular
            }
        } catch { state.fail(error.localizedDescription, generation: state.generation) }
        allowCellular = DownloadAccessSettings.shared.allowCellular
        cellularObserver = DownloadAccessSettings.shared.$allowCellular.dropFirst().sink { [weak self] value in self?.allowCellular = value }
    }
    /// nsurlsessiond cannot create a missing sandbox Library/Caches on the app's behalf.
    /// Repeat this preparation even for an existing session: caches may have been removed.
    nonisolated static func prepareDownloadCache(fileManager: FileManager = .default) throws {
        do {
            let cache = try fileManager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            try fileManager.createDirectory(at: cache, withIntermediateDirectories: true)
        } catch {
            throw NSError(domain: "ModelDownload", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L10n.text("Не удалось подготовить каталог кэша загрузок: \(error.localizedDescription)"),
                NSUnderlyingErrorKey: error
            ])
        }
    }
    private func preparedSession() throws -> URLSession {
        try Self.prepareDownloadCache()
        if let session { return session }
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 7 * 24 * 3600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        return session
    }
    private func persist() {
        do {
            try JSONEncoder().encode(Record(state: state, taskID: storedTaskID, allowCellular: allowCellular, taskAllowsCellular: taskAllowsCellular))
                .write(to: recordURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Keep the active session usable; expose that restoration cannot be guaranteed.
            state.error = L10n.text("Не удалось сохранить состояние загрузки: \(error.localizedDescription)")
        }
        lastPersist = Date()
        DownloadLiveActivity.changed()
    }
    nonisolated private func stagingURL(generation: Int) -> URL {
        transferRoot.appendingPathComponent("staging-\(generation).bin")
    }
    /// The legacy Whisper transfer folder is the data root itself, which also holds History. Excluding it
    /// removed history from backups (always on the Mac); exclude only per-model transfer folders and undo the
    /// old root exclusion. Model and package stores exclude their own folders (audit 22.10, iOS M8).
    nonisolated static func prepareTransferRoot(_ transferRoot: URL, dataRoot: URL) throws {
        try FileManager.default.createDirectory(at: transferRoot, withIntermediateDirectories: true)
        let exclude = transferRoot.standardizedFileURL.path != dataRoot.standardizedFileURL.path
        // A fresh URL: a cached value on a reused URL object can make the write a no-op.
        var folder = URL(fileURLWithPath: transferRoot.path, isDirectory: true); var values = URLResourceValues()
        values.isExcludedFromBackup = exclude
        try folder.setResourceValues(values)
        if !exclude { removexattr(transferRoot.path, backupExclusionAttribute, 0) }
    }
    nonisolated static let backupExclusionAttribute = "com.apple.metadata:com_apple_backup_excludeItem"
    /// Staged downloads of earlier generations are orphans once their generation is gone.
    private func removeOrphanedStaging() {
        let current = stagingURL(generation: state.generation).lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: transferRoot.path)) ?? []
        for name in names where name.hasPrefix("staging-") && name.hasSuffix(".bin") && name != current {
            try? FileManager.default.removeItem(at: transferRoot.appendingPathComponent(name))
        }
    }
    func restore() async {
        guard !restoreStarted else { return }; restoreStarted = true
        let tasks: [URLSessionTask]
        do { tasks = await (try preparedSession()).allTasks; sessionRestored = true }
        catch {
            // Still restore installed/staged files and enable retry when preparation fails.
            state.error = error.localizedDescription; tasks = []
        }
        for task in tasks {
            if task.taskIdentifier == storedTaskID, Int(task.taskDescription ?? "") == state.generation,
               state.phase == .downloading, let download = task as? URLSessionDownloadTask {
                currentTask = download; download.resume()
            } else { task.cancel() }
        }
        removeOrphanedStaging()
        // Delegate delivery can begin verification while allTasks is suspended.
        if verificationGeneration == state.generation { restored = true; return }
        if currentTask != nil { restored = true; return }
        let staged = self.stagingURL(generation: state.generation)
        if FileManager.default.fileExists(atPath: staged.path), [.checking, .downloading].contains(state.phase) {
            state.phase = .checking; restored = true
            verify(staged, generation: state.generation); return
        }
        isManaging = true
        do {
            if compactPack == .tiny { installedURL = try await OpusTiny.installed(in: tinyPackages) }
            else { installedURL = try await store.installedURL(for: model) }
            if installedURL != nil { state.phase = .installed; state.error = nil }
            else if [.downloading, .checking, .installed].contains(state.phase) {
                state.phase = FileManager.default.fileExists(atPath: resumeURL.path) ? .paused : .restartRequired
            }
        } catch { state.fail(error.localizedDescription, generation: state.generation) }
        isManaging = false; restored = true; persist()
    }
    private func checkSpace() throws {
        let available = try transferRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        let required = model.byteCount * 2 + 256 * 1024 * 1024
        if let available, available < required {
            throw NSError(domain: "ModelDownload", code: 1, userInfo: [NSLocalizedDescriptionKey:
                L10n.text("Нужно \(L10n.bytes(required)) свободного места; доступно \(L10n.bytes(Int64(available))).")])
        }
    }
    func start(resuming: Bool = false) {
        guard restored, !isManaging, installedURL == nil, ![.downloading, .checking].contains(state.phase) else { return }
        do {
            try checkSpace()
            if let pack = compactPack {
                guard CompactPack.available, pack != .vox || CompactPack.voxAvailable else { throw PipelineError.modelLoad }
                state.start()
                persist()
                let ticket = state.generation
                packTask = Task { await self.acquire(pack, generation: ticket) }
                return
            }
            let session = try preparedSession()
            if !sessionRestored {
                // A failed cache preparation may have prevented reconnecting to old daemon tasks.
                // Reconcile them before a retry creates another task, without restarting a cancelled request.
                let generation = state.generation
                restored = false; restoreStarted = false
                Task {
                    await restore()
                    if sessionRestored, generation == state.generation { start(resuming: resuming) }
                }
                return
            }
            var resume: Data?
            // Resume data embeds the old URLRequest. Recreate it if permission changed;
            // otherwise enabling cellular would leave the old Wi-Fi-only request waiting.
            if resuming && DownloadAccessItem.canResume(previousCellular: taskAllowsCellular, allowCellular: allowCellular) {
                resume = try? Data(contentsOf: resumeURL)
                guard resume != nil else { state.phase = .restartRequired; persist(); return }
            }
            state.start(resuming: resume != nil)
            let task: URLSessionDownloadTask
            if let resume { task = session.downloadTask(withResumeData: resume) }
            else {
                if let obsolete = try? Data(contentsOf: resumeURL) {
                    // Dispose of a partial file retained by a failed cancellation or changed network policy.
                    let discarded = session.downloadTask(withResumeData: obsolete)
                    discarded.taskDescription = String(state.generation - 1); discarded.cancel()
                }
                try? FileManager.default.removeItem(at: resumeURL)
                var request = URLRequest(url: model.remoteURL)
                request.allowsCellularAccess = allowCellular
                request.allowsExpensiveNetworkAccess = allowCellular
                task = session.downloadTask(with: request)
            }
            taskAllowsCellular = allowCellular
            task.taskDescription = String(state.generation)
            currentTask = task; storedTaskID = task.taskIdentifier
            if TranslationModel(rawValue: model.id) != nil || model.id == ModelDescriptor.turbo.id { DownloadNotifications.started(model.id) }
            DownloadLiveActivity.started(model.id)
            persist(); task.resume()
        } catch { state.fail(error.localizedDescription, generation: state.generation); persist() }
    }
    private func acquire(_ pack: CompactPack, generation: Int) async {
        let destination = stagingURL(generation: generation)
        defer { if generation == state.generation { packTask = nil } }
        do {
            try Task.checkCancellation()
            #if os(iOS)
            let request = NSBundleResourceRequest(tags: [pack.rawValue])
            packRequest = request
            defer { if packRequest === request { packRequest = nil } }
            let monitor = Task { @MainActor in
                while !Task.isCancelled, generation == state.generation {
                    let received = Double(model.byteCount) * max(0, min(1, request.progress.fractionCompleted))
                    state.receive(Int64(received), generation: generation)
                    do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                }
            }
            defer { monitor.cancel() }
            if !(await request.conditionallyBeginAccessingResources()) {
                let network = await DownloadNetworkMonitor.shared.currentState()
                guard network.canDownload(allowCellular: allowCellular) else { throw URLError(.notConnectedToInternet) }
                try Task.checkCancellation()
                try await request.beginAccessingResources()
            }
            defer { request.endAccessingResources() }
            #endif
            try Task.checkCancellation()
            guard let source = Bundle.main.url(forResource: pack.filename, withExtension: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try await Task.detached(priority: .utility) {
                try FileManager.default.copyItem(at: source, to: destination)
            }.value
            try Task.checkCancellation()
            guard generation == state.generation else { throw CancellationError() }
            state.receive(model.byteCount, generation: generation)
            verify(destination, generation: generation)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            guard !Task.isCancelled, generation == state.generation else { return }
            state.fail(error.localizedDescription, generation: generation)
            persist()
        }
    }
    private func stopPack() async {
        guard let task = packTask else { return }
        packTask = nil
        task.cancel()
        #if os(iOS)
        packRequest?.progress.cancel()
        #endif
        await task.value
    }
    func pause() async {
        if packTask != nil, state.phase == .downloading, !isManaging {
            isManaging = true
            state.pause(hasResumeData: false, generation: state.generation)
            await stopPack()
            isManaging = false
            persist()
            return
        }
        guard !isManaging, state.phase == .downloading, let task = currentTask else { return }
        isManaging = true
        let generation = state.generation
        state.pause(hasResumeData: false, generation: generation)
        let data: Data? = await withCheckedContinuation { continuation in
            task.cancel { data in continuation.resume(returning: data) }
        }
        if generation == state.generation {
            do {
                if let data {
                    try data.write(to: resumeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    state.phase = .paused
                } else { state.phase = .restartRequired }
            } catch { state.fail(error.localizedDescription, generation: generation) }
            currentTask = nil; storedTaskID = nil; persist()
        }
        isManaging = false
    }
    func cancel() async {
        guard !isManaging else { return }
        isManaging = true
        let old = state.generation
        state.cancel(); persist()
        await stopPack()
        var keepResumeData = false
        if currentTask == nil, let resume = try? Data(contentsOf: resumeURL) {
            // Resume data owns a system-managed partial file. Give it back to
            // URLSession for cancellation; deleting only the receipt leaks it.
            // Never start the task, and ignore its callbacks via the old generation.
            do {
                let abandoned = try (session ?? preparedSession()).downloadTask(withResumeData: resume)
                abandoned.taskDescription = String(old)
                abandoned.cancel()
            } catch {
                // Preserve the receipt for disposal later, but still cancel/drain verification below.
                keepResumeData = true; state.error = error.localizedDescription
            }
        }
        currentTask?.cancel(); currentTask = nil; storedTaskID = nil
        let pending = verification; pending?.cancel(); await pending?.value; verification = nil
        if !keepResumeData { try? FileManager.default.removeItem(at: resumeURL) }
        try? FileManager.default.removeItem(at: self.stagingURL(generation: old))
        // Installation may have finished just before cancellation. Drain verification before removing.
        if installedURL == nil { try? await removeStorage() }
        isManaging = false; persist()
    }
    func clearInstalledReference() async {
        installedURL = nil; state.cancel(); persist()
    }
    func removeStorage() async throws {
        if compactPack == .tiny { try await OpusTiny.remove(from: tinyPackages) }
        else { try await store.remove(model) }
    }
    func remove() async {
        guard !isManaging, state.phase == .installed else { return }
        isManaging = true
        do { try await removeStorage(); installedURL = nil; state.cancel() }
        catch { state.error = error.localizedDescription }
        isManaging = false; persist()
    }
    func importFile(_ url: URL) async {
        guard restored, !isManaging, installedURL == nil, ![.downloading, .checking].contains(state.phase) else { return }
        isManaging = true
        state.start(); state.phase = .checking; persist()
        let generation = state.generation
        let staging = self.stagingURL(generation: generation)
        do {
            try checkSpace()
            try await Task.detached {
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                try FileManager.default.copyItem(at: url, to: staging)
            }.value
            isManaging = false; verify(staging, generation: generation)
        } catch { isManaging = false; state.fail(error.localizedDescription, generation: generation); persist() }
    }
    private func verify(_ url: URL, generation: Int) {
        guard generation == state.generation else { try? FileManager.default.removeItem(at: url); return }
        guard verificationGeneration != generation else { return }
        verificationGeneration = generation
        state.phase = .checking; currentTask = nil; storedTaskID = nil; persist()
        verification = Task {
            let background = DownloadBackgroundWork()
            defer {
                background.end()
                if verificationGeneration == generation {
                    verificationGeneration = nil; verification = nil
                }
            }
            do {
                let installed: URL
                if compactPack == .tiny {
                    defer { try? FileManager.default.removeItem(at: url) }
                    installed = try await OpusTiny.install(url, in: tinyPackages)
                } else {
                    installed = try await store.verifyAndInstall(stagingURL: url, model: model)
                }
                guard generation == state.generation, !Task.isCancelled else { return }
                installedURL = installed; state.verified(generation: generation)
                if TranslationModel(rawValue: model.id) != nil || model.id == ModelDescriptor.turbo.id {
                    await DownloadNotifications.ready(model.id, title: model.title)
                }
                try? FileManager.default.removeItem(at: resumeURL)
            } catch {
                try? FileManager.default.removeItem(at: url)
                guard generation == state.generation else { return }
                state.fail(error.localizedDescription, generation: generation)
            }
            persist()
        }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                               didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let generation = Int(downloadTask.taskDescription ?? "") ?? -1
        Task { @MainActor in
            self.state.receive(totalBytesWritten, generation: generation)
            if Date().timeIntervalSince(self.lastPersist) > 2 { self.persist() }
        }
    }
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let generation = Int(downloadTask.taskDescription ?? "") ?? -1
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            Task { @MainActor in self.handleFailure(L10n.text("Сервер вернул HTTP \(status). Попробуйте позже."), generation: generation) }
            return
        }
        let staging = self.stagingURL(generation: generation)
        do {
            // URLSession removes location after this callback; transfer ownership synchronously.
            if FileManager.default.fileExists(atPath: staging.path) { try FileManager.default.removeItem(at: staging) }
            try FileManager.default.moveItem(at: location, to: staging)
            var file = staging; var values = URLResourceValues(); values.isExcludedFromBackup = true
            try? file.setResourceValues(values) // the legacy transfer folder itself is backed up
            Task { @MainActor in
                guard generation == self.state.generation else {
                    try? FileManager.default.removeItem(at: staging); return
                }
                // Paused or cancelled at the moment of completion: nothing will verify this file later.
                guard self.state.phase == .downloading else { try? FileManager.default.removeItem(at: staging); return }
                self.state.finished(generation: generation); self.verify(staging, generation: generation)
            }
        } catch {
            let message = error.localizedDescription
            Task { @MainActor in self.handleFailure(message, generation: generation) }
        }
    }
    private func handleFailure(_ message: String, generation: Int) {
        guard generation == state.generation, state.phase == .downloading else { return }
        currentTask = nil; storedTaskID = nil
        state.fail(message, generation: generation); persist()
    }
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError? else { return }
        let generation = Int(task.taskDescription ?? "") ?? -1
        let resume = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        Task { @MainActor in
            guard generation == self.state.generation, self.state.phase == .downloading else { return }
            self.currentTask = nil; self.storedTaskID = nil
            if let resume {
                do {
                    try resume.write(to: self.resumeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    self.state.pause(hasResumeData: true, generation: generation)
                    self.state.error = L10n.text("Загрузка прервана. Можно продолжить.")
                } catch { self.state.fail(error.localizedDescription, generation: generation) }
            } else {
                self.state.phase = .restartRequired
                self.state.error = L10n.text("Не удалось продолжить загрузку: \(error.localizedDescription)")
                try? FileManager.default.removeItem(at: self.resumeURL)
            }
            self.persist()
        }
    }
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            // The temporary file is moved synchronously by didFinishDownloadingTo.
            // Start validation here too in case its MainActor callback has not run yet.
            let staging = self.stagingURL(generation: self.state.generation)
            if FileManager.default.fileExists(atPath: staging.path), [.downloading, .checking].contains(self.state.phase) {
                self.verify(staging, generation: self.state.generation)
            }
            await self.verification?.value
            await PackageDownloadCoordinator.shared.finishBackgroundDownload(self)
            self.persist()
            // Do not relinquish background runtime with a publication still
            // sleeping in the Live Activity throttle.
            await DownloadLiveActivity.flush()
            let completion = Self.backgroundCompletions.removeValue(forKey: self.identifier)
            completion?()
        }
    }
}
