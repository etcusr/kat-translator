import Foundation
import OSLog
import Combine
import OfflineCore

/// Keep transfer receipts and the visible status free of system-language text and endpoint URLs.
enum DownloadInterruption {
    private static let logger = Logger(subsystem: "org.openoffline.translator", category: "Download")

    static func receiptFailure(_ error: Error) -> String {
        let action = message(error as NSError, canResume: false)
        return L10n.text("Не удалось сохранить состояние загрузки: \(action)")
    }

    static func message(_ error: NSError, canResume: Bool) -> String {
        // Never interpolate the description, userInfo, URL, filename or an arbitrary error domain.
        let family: String
        switch error.domain {
        case NSURLErrorDomain: family = "url"
        case NSCocoaErrorDomain: family = "file"
        case NSPOSIXErrorDomain: family = "posix"
        default: family = "other"
        }
        logger.error("Transfer failed (\(family, privacy: .public), \(error.code, privacy: .public))")
        if canResume { return L10n.text("Загрузка прервана. Можно продолжить.") }
        if (error.domain == NSCocoaErrorDomain && error.code == CocoaError.fileWriteOutOfSpace.rawValue)
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC)) {
            return L10n.text("Недостаточно свободного места для модели.")
        }
        let restart = L10n.text("Файл скачан не полностью. Попробуйте скачать модель заново.")
        if error.domain == NSURLErrorDomain && error.code == URLError.notConnectedToInternet.rawValue {
            return L10n.text("Нет подключения к интернету") + ". " + restart
        }
        return restart
    }
}

/// The data comes from first-party asset packs, never a gated network URL.
/// Keep receipts stable if a future version changes delivery channels.
enum CompactPack: String {
    case vox = "kat-vox-06b"
    var model: TranslationModel { .voxNexus }
    var filename: String { VoxNexus.filename }
    /// Sideload/desktop products can contain the file itself, not just an ODR tag.
    /// Only a regular file at the signed bundle's own resource root qualifies.
    var bundledURL: URL? {
        guard let root = Bundle.main.resourceURL else { return nil }
        let url = root.appendingPathComponent(filename, isDirectory: false)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize,
              Int64(size) == VoxNexus.bytes else { return nil }
        return url
    }
    var descriptor: ModelDescriptor {
        ModelDescriptor(id: model.rawValue, title: model.title,
                        remoteURL: URL(string: "kat-pack://" + rawValue)!,
                        byteCount: VoxNexus.bytes,
                        sha256: VoxNexus.digest)
    }
    static let available = Bundle.main.url(forResource: "KatCompact", withExtension: "plist") != nil
    #if os(macOS)
    // The signed executable and its bundled resources do not change while
    // running. Do not query their file metadata on every language picker update.
    static let voxAvailable = available && VoxNexus.binary != nil && terms != nil
    static let bundledVoxURL = CompactPack.vox.bundledURL?.absoluteURL
    #else
    static var voxAvailable: Bool { available && VoxNexus.binary != nil && terms != nil }
    #endif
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
    private var automaticWiFiOnly = false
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
    private var connectedSession: URLSession?
    var hasBackgroundSession: Bool { connectedSession != nil }
    private var folderPrepared = false
    private var restoreJob: Task<Void, Never>?
    private var recordURL: URL { transferRoot.appendingPathComponent("transfer.json") }
    private var resumeURL: URL { transferRoot.appendingPathComponent("resume.data") }
    private struct Record: Codable {
        var state: TransferState
        var taskID: Int?
        var allowCellular: Bool
        var taskAllowsCellular: Bool?
        var automaticWiFiOnly: Bool?
    }
    init(model: ModelDescriptor) {
        self.model = model
        transferRoot = model.transferStorageKey.map { Self.root.appendingPathComponent("Downloads/" + $0) } ?? Self.root
        identifier = model.transferStorageKey.map { Self.sessionID + "." + $0 } ?? Self.sessionID
        store = ModelStore(root: Self.root.appendingPathComponent("Models", isDirectory: true), onUncachedVerification: ModelVerificationStatus.changed)
        super.init()
        state = TransferState(expectedBytes: model.byteCount)
        // Preserve the history backup migration and any previous transfer. On
        // Mac, catalog entries the user never requested have no transfer folder.
        #if os(macOS)
        let inspectTransfer = model.transferStorageKey == nil || FileManager.default.fileExists(atPath: transferRoot.path)
        #else
        let inspectTransfer = true
        #endif
        #if os(macOS)
        var decodedRecord = false
        #endif
        if inspectTransfer {
            do {
                try prepareFolder()
                if let data = try? Data(contentsOf: recordURL), let record = try? JSONDecoder().decode(Record.self, from: data) {
                    state = record.state; storedTaskID = record.taskID; taskAllowsCellular = record.taskAllowsCellular
                    automaticWiFiOnly = record.automaticWiFiOnly ?? false
                    #if os(macOS)
                    decodedRecord = true
                    #endif
                }
            } catch { state.fail(error.localizedDescription, generation: state.generation) }
        }
        allowCellular = DownloadAccessSettings.shared.allowCellular
        cellularObserver = DownloadAccessSettings.shared.$allowCellular.dropFirst().sink { [weak self] value in self?.allowCellular = value }
        #if os(macOS)
        // Reattach a live task before restoring staged files. A previously
        // created folder with a missing or invalid record may have orphan tasks.
        if storedTaskID != nil || state.phase == .downloading || state.phase == .checking ||
            (inspectTransfer && !decodedRecord && (model.transferStorageKey != nil ||
                FileManager.default.fileExists(atPath: recordURL.path))) {
            _ = session
        }
        #else
        _ = session
        #endif
    }
    private func prepareFolder() throws {
        guard !folderPrepared else { return }
        try Self.prepareTransferRoot(transferRoot, dataRoot: Self.root)
        folderPrepared = true
    }
    private var session: URLSession {
        if let connectedSession { return connectedSession }
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 7 * 24 * 3600
        let created = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        connectedSession = created
        return created
    }
    private func persist() {
        do {
            try prepareFolder()
            try JSONEncoder().encode(Record(state: state, taskID: storedTaskID, allowCellular: allowCellular, taskAllowsCellular: taskAllowsCellular, automaticWiFiOnly: automaticWiFiOnly))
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
        if let restoreJob { await restoreJob.value; return }
        guard !restored else { return }
        let job = Task { await restoreTransfer() }
        restoreJob = job
        await job.value
        restoreJob = nil
    }
    private func restoreTransfer() async {
        let tasks = await connectedSession?.allTasks ?? []
        for task in tasks {
            if task.taskIdentifier == storedTaskID, Int(task.taskDescription ?? "") == state.generation,
               state.phase == .downloading, let download = task as? URLSessionDownloadTask {
                currentTask = download; download.resume()
            } else { task.cancel() }
        }
        if folderPrepared { removeOrphanedStaging() }
        // Delegate delivery can begin verification while allTasks is suspended.
        if verificationGeneration == state.generation { restored = true; return }
        if currentTask != nil { restored = true; return }
        let staged = self.stagingURL(generation: state.generation)
        if [.checking, .downloading].contains(state.phase), FileManager.default.fileExists(atPath: staged.path) {
            state.phase = .checking; restored = true
            verify(staged, generation: state.generation); return
        }
        // Installed files can be imported without a transfer record. Always
        // validate the receipt, even when there was no network session.
        #if os(macOS)
        let previous = state
        let orphanID = storedTaskID
        storedTaskID = nil
        #endif
        isManaging = true
        do {
            let installed = try await store.installedURL(for: model)
            if installedURL != installed { installedURL = installed }
            if installed != nil {
                if state.phase != .installed { state.phase = .installed }
                if state.error != nil { state.error = nil }
            } else if [.downloading, .checking, .installed].contains(state.phase) {
                state.phase = FileManager.default.fileExists(atPath: resumeURL.path) ? .paused : .restartRequired
            }
        } catch { state.fail(error.localizedDescription, generation: state.generation) }
        isManaging = false; restored = true
        #if os(macOS)
        // Do not create an empty transfer record or rewrite an unchanged one.
        if previous.phase == state.phase, previous.error == state.error, orphanID == nil { return }
        #endif
        persist()
    }
    private func checkSpace() throws {
        try prepareFolder()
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
            automaticWiFiOnly = RequiredDownloadPolicy.wiFiOnly(previous: automaticWiFiOnly, initiation: DownloadStartContext.initiation)
            let cellularForTask = allowCellular && !automaticWiFiOnly
            if let pack = compactPack {
                guard CompactPack.voxAvailable else { throw PipelineError.modelLoad }
                state.start()
                taskAllowsCellular = cellularForTask
                persist()
                let ticket = state.generation
                packTask = Task { await self.acquire(pack, generation: ticket, allowCellular: cellularForTask) }
                return
            }
            var resume: Data?
            // Resume data embeds the old URLRequest. Recreate it if permission changed;
            // otherwise enabling cellular would leave the old Wi-Fi-only request waiting.
            if resuming && DownloadAccessItem.canResume(previousCellular: taskAllowsCellular, allowCellular: cellularForTask) {
                resume = try? Data(contentsOf: resumeURL)
                guard resume != nil else { state.phase = .restartRequired; persist(); return }
            }
            state.start(resuming: resume != nil)
            let task: URLSessionDownloadTask
            if let resume { task = session.downloadTask(withResumeData: resume) }
            else {
                try? FileManager.default.removeItem(at: resumeURL)
                var request = URLRequest(url: model.remoteURL)
                request.allowsCellularAccess = cellularForTask
                request.allowsExpensiveNetworkAccess = cellularForTask
                task = session.downloadTask(with: request)
            }
            taskAllowsCellular = cellularForTask
            task.taskDescription = String(state.generation)
            currentTask = task; storedTaskID = task.taskIdentifier
            if TranslationModel(rawValue: model.id) != nil || model.id == ModelDescriptor.turbo.id { DownloadNotifications.started(model.id) }
            DownloadLiveActivity.started(model.id)
            persist(); task.resume()
        } catch { state.fail(error.localizedDescription, generation: state.generation); persist() }
    }
    private func acquire(_ pack: CompactPack, generation: Int, allowCellular: Bool) async {
        let destination = stagingURL(generation: generation)
        defer { if generation == state.generation { packTask = nil } }
        do {
            try Task.checkCancellation()
            func copy(_ source: URL) async throws {
                try Task.checkCancellation()
                try await Task.detached(priority: .utility) {
                    try FileManager.default.copyItem(at: source, to: destination)
                }.value
            }
            if let local = pack.bundledURL {
                // A direct package is already on disk. Do not query network or ODR.
                // The normal verify/publish step below still checks the exact digest.
                try await copy(local)
            } else {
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
                guard let source = Bundle.main.url(forResource: pack.filename, withExtension: nil) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try await copy(source)
                #else
                throw CocoaError(.fileNoSuchFile)
                #endif
            }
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
            } catch {
                state.fail(DownloadInterruption.receiptFailure(error), generation: generation)
            }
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
        if currentTask == nil, let resume = try? Data(contentsOf: resumeURL) {
            // Resume data owns a system-managed partial file. Give it back to
            // URLSession for cancellation; deleting only the receipt leaks it.
            // Never start the task, and ignore its callbacks via the old generation.
            let abandoned = session.downloadTask(withResumeData: resume)
            abandoned.taskDescription = String(old)
            abandoned.cancel()
        }
        currentTask?.cancel(); currentTask = nil; storedTaskID = nil
        let pending = verification; pending?.cancel(); await pending?.value; verification = nil
        try? FileManager.default.removeItem(at: resumeURL)
        try? FileManager.default.removeItem(at: self.stagingURL(generation: old))
        // Installation may have finished just before cancellation. Drain verification before removing.
        if installedURL == nil { try? await removeStorage() }
        isManaging = false; persist()
    }
    func clearInstalledReference() async {
        installedURL = nil; state.cancel(); persist()
    }
    func removeStorage() async throws {
        try await store.remove(model)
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
                let installed = try await store.verifyAndInstall(stagingURL: url, model: model)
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
            if let resume, !resume.isEmpty {
                do {
                    try resume.write(to: self.resumeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    self.state.pause(hasResumeData: true, generation: generation)
                    self.state.error = DownloadInterruption.message(error, canResume: true)
                } catch {
                    self.state.fail(DownloadInterruption.receiptFailure(error), generation: generation)
                }
            } else {
                self.state.phase = .restartRequired
                self.state.error = DownloadInterruption.message(error, canResume: false)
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
