import Foundation
import OfflineCore
#if os(macOS)
import CryptoKit

enum OpusMemoryPressureState: String, Codable, Equatable, Sendable {
    case normal, warning, critical
}

struct OpusDirectionKey: Hashable, Codable, Sendable {
    let generation: UInt64
    let canonicalRoot: String
    let packageID: String
    let direction: String
    let receiptSHA256: String
}

struct OpusCacheEvent: Codable, Sendable {
    let sequence: Int
    let kind: String
    let contextID: Int?
    let key: OpusDirectionKey?
    let uptime: TimeInterval
    let liveContexts: Int
    let reason: String?
}

struct OpusCacheSnapshot: Codable, Sendable {
    var configuredCapacity: Int
    var effectiveCapacity: Int
    var creates = 0
    /// Explicit Swift calls to prepare_direction, not a native internal model-load counter.
    var prepareCalls = 0
    var prepareSuccesses = 0
    var cacheHits = 0
    var evictions = 0
    var frees = 0
    var liveContexts = 0
    var peakLiveContexts = 0
    var preparedContexts = 0
    var activeContextID: Int? = nil
    var events: [OpusCacheEvent] = []
    var droppedEvents = 0
    var memoryPressureSourceRegistered = false
    var pressureState: OpusMemoryPressureState = .normal
    var systemPressureEvents = 0
    var injectedPressureEvents = 0
}

/// Small state protected independently of the inference queue. No native handle crosses this lock.
final class OpusPressureLatch: @unchecked Sendable {
    struct Sample: Sendable {
        let state: OpusMemoryPressureState
        let trimEpoch: UInt64
        let trimOrigin: String
        let systemEvents: Int
        let injectedEvents: Int
    }
    private let lock = NSLock()
    private var state: OpusMemoryPressureState = .normal
    private var trimEpoch: UInt64 = 0
    private var trimOrigin = "none"
    private var wakeScheduled = false
    private var systemEvents = 0
    private var injectedEvents = 0

    /// Returns true only when the owner needs to enqueue a wakeup.
    func receive(_ state: OpusMemoryPressureState, origin: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        self.state = state
        if origin == "system" { systemEvents += 1 } else { injectedEvents += 1 }
        if state != .normal { trimEpoch &+= 1; trimOrigin = origin }
        if wakeScheduled { return false }
        wakeScheduled = true
        return true
    }

    func checkpoint() -> Sample {
        lock.lock(); defer { lock.unlock() }
        wakeScheduled = false
        return Sample(state: state, trimEpoch: trimEpoch, trimOrigin: trimOrigin,
                      systemEvents: systemEvents, injectedEvents: injectedEvents)
    }
}

/// Accessed only on the backend queue. Tests bind observable handles without loading model weights.
final class OpusDirectionStore<Handle> {
    private struct Entry {
        let handle: Handle
        let id: Int
        var lastUse: UInt64
    }
    let capacity: Int
    private let freeHandle: (Handle) -> Void
    private let recordEvents: Bool
    private var entries: [OpusDirectionKey: Entry] = [:]
    private var activeKey: OpusDirectionKey?
    private var tick: UInt64 = 0
    private var nextContextID = 0
    private var eventSequence = 0
    private var handledPressureEpoch: UInt64 = 0
    private var trimOnRelease = false
    private var report: OpusCacheSnapshot

    init(capacity: Int, recordEvents: Bool = false, free: @escaping (Handle) -> Void) {
        let bounded = min(2, max(1, capacity))
        self.capacity = bounded
        self.recordEvents = recordEvents
        self.freeHandle = free
        report = OpusCacheSnapshot(configuredCapacity: bounded, effectiveCapacity: bounded)
    }

    var snapshot: OpusCacheSnapshot {
        var value = report
        value.preparedContexts = entries.count
        value.activeContextID = activeKey.flatMap { entries[$0]?.id }
        return value
    }

    private func emit(_ kind: String, key: OpusDirectionKey? = nil, id: Int? = nil, reason: String? = nil) {
        eventSequence += 1
        guard recordEvents else { return }
        guard report.events.count < 8192 else { report.droppedEvents += 1; return }
        report.events.append(OpusCacheEvent(sequence: eventSequence, kind: kind, contextID: id, key: key,
            uptime: ProcessInfo.processInfo.systemUptime, liveContexts: report.liveContexts, reason: reason))
    }

    private func destroy(_ entry: Entry, key: OpusDirectionKey, reason: String) {
        freeHandle(entry.handle)
        report.frees += 1
        report.liveContexts -= 1
        emit("free", key: key, id: entry.id, reason: reason)
    }

    private func remove(_ key: OpusDirectionKey, reason: String, eviction: Bool = false) {
        guard key != activeKey, let entry = entries.removeValue(forKey: key) else { return }
        if eviction { report.evictions += 1; emit("evict", key: key, id: entry.id, reason: reason) }
        destroy(entry, key: key, reason: reason)
    }

    func acquire(key: OpusDirectionKey, create: () throws -> Handle, prepare: (Handle) throws -> Void) throws -> Handle {
        guard activeKey == nil else { throw PipelineError.inference }
        // A replaced receipt invalidates the old package, even when its model folder did not move.
        let obsolete = entries.keys.filter {
            $0.canonicalRoot == key.canonicalRoot && $0.packageID == key.packageID &&
            ($0.generation != key.generation || $0.receiptSHA256 != key.receiptSHA256)
        }
        for previous in obsolete { remove(previous, reason: "package_replaced") }
        tick &+= 1
        if var entry = entries[key] {
            entry.lastUse = tick
            entries[key] = entry
            activeKey = key
            report.cacheHits += 1
            emit("cache_hit", key: key, id: entry.id)
            emit("pin", key: key, id: entry.id)
            return entry.handle
        }

        // Finish destruction before opening a provisional handle: the bound includes preparation.
        while entries.count >= report.effectiveCapacity {
            guard let victim = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key else { throw PipelineError.inference }
            remove(victim, reason: "capacity", eviction: true)
        }
        let handle = try create()
        nextContextID += 1
        let entry = Entry(handle: handle, id: nextContextID, lastUse: tick)
        report.creates += 1
        report.liveContexts += 1
        report.peakLiveContexts = max(report.peakLiveContexts, report.liveContexts)
        emit("create", key: key, id: entry.id)
        report.prepareCalls += 1
        emit("prepare_begin", key: key, id: entry.id)
        do {
            try prepare(handle)
            report.prepareSuccesses += 1
            emit("prepare_success", key: key, id: entry.id)
            entries[key] = entry
            activeKey = key
            emit("pin", key: key, id: entry.id)
            return handle
        } catch {
            emit("prepare_failure", key: key, id: entry.id, reason: String(describing: error))
            destroy(entry, key: key, reason: "prepare_failure")
            throw error
        }
    }

    func release() {
        guard let key = activeKey else { return }
        let id = entries[key]?.id
        activeKey = nil
        emit("release", key: key, id: id)
        if trimOnRelease || report.pressureState != .normal {
            removeAll(reason: "memory_pressure_idle")
            trimOnRelease = false
        }
    }

    func servicePressure(_ sample: OpusPressureLatch.Sample) {
        let needsTrim = sample.trimEpoch != handledPressureEpoch
        let stateChanged = sample.state != report.pressureState
        handledPressureEpoch = sample.trimEpoch
        report.pressureState = sample.state
        report.effectiveCapacity = sample.state == .normal ? capacity : 1
        report.systemPressureEvents = sample.systemEvents
        report.injectedPressureEvents = sample.injectedEvents
        if needsTrim || stateChanged {
            emit("pressure", reason: "\(sample.state.rawValue):\(sample.trimOrigin):epoch\(sample.trimEpoch)")
        }
        // A warning followed by normal still owes a trim; normal must not erase the pending epoch.
        guard needsTrim || trimOnRelease || sample.state != .normal else { return }
        if activeKey != nil {
            for key in Array(entries.keys) where key != activeKey { remove(key, reason: "memory_pressure_spare") }
            trimOnRelease = true
        } else {
            removeAll(reason: "memory_pressure_idle")
            trimOnRelease = false
        }
    }

    func removeAll(reason: String) {
        precondition(activeKey == nil, "The active translation owns its context until release")
        for key in Array(entries.keys) { remove(key, reason: reason) }
        trimOnRelease = false
    }

    deinit {
        // The owner cannot deinitialize while its queued translation retains it.
        activeKey = nil
        removeAll(reason: "deinit")
    }
}
#endif

private final class OpusCancellation: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
    private let lock = NSLock()
    private var stopped = false
    init() throws { guard let value = ot_opus_flag_create() else { throw PipelineError.modelLoad }; pointer = value }
    func cancel() { lock.lock(); stopped = true; ot_opus_flag_cancel(pointer); lock.unlock() }
    func check() throws {
        lock.lock(); let stopped = stopped; lock.unlock()
        if stopped { throw CancellationError() }
    }
    deinit { ot_opus_flag_free(pointer) }
}

final class OpusTranslationBackend: TranslationBackend, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.translation.opus", qos: .userInitiated)
    /// Legacy Big context; iOS also retains its original single catalog-package context here.
    private var context: UnsafeMutableRawPointer?
    private let lock = NSLock()
    private var flag: OpusCancellation?
    private var cancellationEpoch: UInt64 = 0
    private let beforeRequestActivationForTesting: (@Sendable () -> Void)?
    private var directionsRoot: URL?
    private var tiny = false
    #if os(macOS)
    private let directionStore: OpusDirectionStore<UnsafeMutableRawPointer>
    private var loadGeneration: UInt64 = 0
    private let pressureLatch = OpusPressureLatch()
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    #else
    private var loadedPackage: String?
    #endif

    init(directionCapacity: Int = 1, recordCacheEvents: Bool = false, observeMemoryPressure: Bool = true,
         beforeRequestActivationForTesting: (@Sendable () -> Void)? = nil) {
        self.beforeRequestActivationForTesting = beforeRequestActivationForTesting
        #if os(macOS)
        directionStore = OpusDirectionStore(capacity: directionCapacity, recordEvents: recordCacheEvents, free: { ot_opus_free($0) })
        if directionStore.capacity > 1 && observeMemoryPressure {
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
                                                                queue: DispatchQueue.global(qos: .utility))
            memoryPressureSource = source
            source.setEventHandler { [weak self] in
                guard let self, let source = self.memoryPressureSource else { return }
                let event = source.data
                if event.contains(.critical) { self.receivePressure(.critical, origin: "system") }
                else if event.contains(.warning) { self.receivePressure(.warning, origin: "system") }
                else if event.contains(.normal) { self.receivePressure(.normal, origin: "system") }
            }
            source.activate()
        }
        #endif
    }

    private func submissionEpoch() -> UInt64 { lock.lock(); defer { lock.unlock() }; return cancellationEpoch }
    private func activate(_ value: OpusCancellation, submittedAt epoch: UInt64) {
        lock.lock(); defer { lock.unlock() }
        flag = value
        if epoch != cancellationEpoch { value.cancel() }
    }
    private func clearFlag() { lock.lock(); defer { lock.unlock() }; flag = nil }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancellationEpoch &+= 1
        flag?.cancel()
    }

    /// Only called on queue after the preceding request has released its pin.
    private func clearContexts(reason: String) {
        if let previous = context { ot_opus_free(previous); context = nil }
        #if os(macOS)
        directionStore.removeAll(reason: reason)
        loadGeneration &+= 1
        #else
        loadedPackage = nil
        #endif
        directionsRoot = nil
        tiny = false
    }

    func load(modelURL: URL, model: TranslationModel) async throws {
        guard model == .opusDirections else { return try await loadSingle(modelURL, tiny: model == .opusTiny) }
        cancel()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in queue.async {
            self.clearContexts(reason: "load")
            self.directionsRoot = modelURL.standardizedFileURL.resolvingSymlinksInPath()
            self.servicePressureAtCheckpoint()
            continuation.resume()
        } }
    }

    func load(modelURL: URL) async throws {
        try await loadSingle(modelURL, tiny: false)
    }

    private func loadSingle(_ modelURL: URL, tiny: Bool) async throws {
        cancel()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in queue.async {
            self.clearContexts(reason: "load_legacy")
            self.tiny = tiny
            self.context = ot_opus_load(modelURL.path)
            if self.context != nil { continuation.resume() } else { continuation.resume(throwing: PipelineError.modelLoad) }
        } }
    }

    #if os(macOS)
    private func receivePressure(_ state: OpusMemoryPressureState, origin: String) {
        guard pressureLatch.receive(state, origin: origin) else { return }
        queue.async { [weak self] in self?.servicePressureAtCheckpoint() }
    }

    /// Injection verifies owner behavior. It is not evidence that macOS delivered a pressure event.
    func injectMemoryPressureForTesting(_ state: OpusMemoryPressureState) { receivePressure(state, origin: "injected") }

    func cacheDiagnostics() async -> OpusCacheSnapshot {
        await withCheckedContinuation { continuation in queue.async {
            self.servicePressureAtCheckpoint()
            var value = self.directionStore.snapshot
            value.memoryPressureSourceRegistered = self.memoryPressureSource != nil
            continuation.resume(returning: value)
        } }
    }

    private func directionContext(root: URL, route: OpusDirectionRoute, cancellation: OpusCancellation) throws -> UnsafeMutableRawPointer {
        let package = root.appendingPathComponent(route.packageID)
        let receipt = package.appendingPathComponent("receipt.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: receipt.path)
        guard let size = attributes[.size] as? NSNumber, size.intValue > 0, size.intValue <= 1_048_576 else { throw PipelineError.modelLoad }
        let data = try Data(contentsOf: receipt)
        guard !data.isEmpty, data.count <= 1_048_576 else { throw PipelineError.modelLoad }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let key = OpusDirectionKey(generation: loadGeneration, canonicalRoot: root.path,
                                  packageID: route.packageID, direction: route.direction, receiptSHA256: digest)
        return try directionStore.acquire(key: key, create: {
            try cancellation.check()
            guard let handle = ot_opus_load(package.path) else { throw PipelineError.modelLoad }
            return handle
        }, prepare: { handle in
            // Counted prepareCalls correspond to this explicit native API invocation.
            let code = ot_opus_prepare_direction(handle, route.direction, cancellation.pointer)
            if code == 2 { throw CancellationError() }
            guard code == 0 else { throw PipelineError.modelLoad }
            try cancellation.check()
        })
    }
    #endif

    private func servicePressureAtCheckpoint() {
        #if os(macOS)
        directionStore.servicePressure(pressureLatch.checkpoint())
        #endif
    }

    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try Task.checkCancellation()
        let epoch = submissionEpoch()
        let cancellation = try OpusCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in self.queue.async {
                self.beforeRequestActivationForTesting?()
                self.activate(cancellation, submittedAt: epoch)
                defer { self.clearFlag() }
                do {
                    try cancellation.check()
                    self.servicePressureAtCheckpoint()
                    // Route and context selection use the same queue as load/model switching.
                    let directionsRoot = self.directionsRoot
                    let tiny = self.tiny
                    let route = tiny ? OpusTiny.route(source, target) : directionsRoot.flatMap { root in OpusDirectionRoutes.route(source.rawValue, target.rawValue, available: { route in
                        FileManager.default.fileExists(atPath: root.appendingPathComponent(route.packageID).appendingPathComponent("receipt.json").path)
                    }) }
                    let supported = tiny ? TranslationModel.opusTiny.supports(source: source, target: target)
                        : directionsRoot == nil ? TranslationModel.opusBig.supports(source: source, target: target)
                        : route != nil || source == target
                    guard supported else { throw PipelineError.modelLanguageUnavailable }
                    try TranslationPrompt.validate(text)
                    if source == target { return continuation.resume(returning: TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)) }
                    // Includes metadata and explicit weight preparation, previously lazy in run().
                    let started = ProcessInfo.processInfo.systemUptime
                    let context: UnsafeMutableRawPointer
                    #if os(macOS)
                    var hasDirectionPin = false
                    defer {
                        if hasDirectionPin { self.directionStore.release() }
                        self.servicePressureAtCheckpoint()
                    }
                    if let route, let root = directionsRoot {
                        context = try self.directionContext(root: root, route: route, cancellation: cancellation)
                        hasDirectionPin = true
                    } else {
                        guard let legacy = self.context else { throw PipelineError.modelLoad }
                        context = legacy
                    }
                    self.servicePressureAtCheckpoint()
                    #else
                    if let route, let root = directionsRoot, self.loadedPackage != route.packageID {
                        if let previous = self.context { ot_opus_free(previous); self.context = nil }
                        self.context = ot_opus_load(root.appendingPathComponent(route.packageID).path)
                        self.loadedPackage = self.context == nil ? nil : route.packageID
                    }
                    guard let selected = self.context else { throw PipelineError.modelLoad }
                    context = selected
                    #endif
                    func count(_ part: String) -> Int32 {
                        if let route { return ot_opus_count_direction(context, part, route.direction, route.marker(target.rawValue)) }
                        return ot_opus_count(context, part, source.rawValue, target.rawValue)
                    }
                    let pieces = try OpusTextSegments.split(text) { part in
                        let count = count(part)
                        return count > 0 && count <= (tiny ? Int32(OpusTiny.maxTokens) : 480)
                    }
                    var work = TranslationWork(pieces: pieces)
                    var translated = "", fragments = 0
                    try cancellation.check()
                    progress(work.progress)
                    while let part = work.current {
                        try cancellation.check()
                        self.servicePressureAtCheckpoint()
                        let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        if input.isEmpty { work.completeCurrent(); progress(work.progress); continue }
                        var output = [CChar](repeating: 0, count: 65_536)
                        let code = route.map { ot_opus_run_direction(context, input, $0.direction, $0.marker(target.rawValue), cancellation.pointer, &output, output.count) }
                            ?? ot_opus_run(context, input, source.rawValue, target.rawValue, cancellation.pointer, &output, output.count)
                        if code == 2 { throw CancellationError() }
                        try cancellation.check()
                        if code == 1 { try work.splitCurrent(); progress(work.progress); continue }
                        guard code == 0 else { throw PipelineError.inference }
                        let result = String(cString: output).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw PipelineError.inference }
                        let leading = part.prefix(while: \.isWhitespace)
                        if !translated.isEmpty { translated += leading.contains("\n") ? "\n\n" : " " }
                        translated += result; fragments += 1
                        work.completeCurrent(); progress(work.progress)
                    }
                    try cancellation.check()
                    guard !translated.isEmpty else { throw PipelineError.noSpeech }
                    continuation.resume(returning: TranslationResult(text: translated, firstTokenSeconds: nil,
                        processingSeconds: ProcessInfo.processInfo.systemUptime - started, fragments: fragments))
                } catch { continuation.resume(throwing: error) }
            } }
        } onCancel: { cancellation.cancel() }
    }

    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        #if os(macOS)
        if source != target, !texts.isEmpty,
           let result = try await translateReadyDirections(texts: texts, source: source, target: target, progress: progress, completed: completed) {
            return result
        }
        #endif
        return try await translateReadySequentially(texts: texts, source: source, target: target, progress: progress, completed: completed)
    }

    #if os(macOS)
    private func translateReadyDirections(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                                         progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                                         completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult? {
        try Task.checkCancellation()
        let epoch = submissionEpoch()
        let cancellation = try OpusCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TranslationReadyResult?, Error>) in self.queue.async {
                self.beforeRequestActivationForTesting?()
                self.activate(cancellation, submittedAt: epoch)
                defer { self.clearFlag() }
                do {
                    try cancellation.check()
                    self.servicePressureAtCheckpoint()
                    guard let root = self.directionsRoot else { continuation.resume(returning: nil); return }
                    guard let route = OpusDirectionRoutes.route(source.rawValue, target.rawValue, available: { route in
                        FileManager.default.fileExists(atPath: root.appendingPathComponent(route.packageID).appendingPathComponent("receipt.json").path)
                    }) else { throw PipelineError.modelLanguageUnavailable }
                    for text in texts { try TranslationPrompt.validate(text) }
                    let started = ProcessInfo.processInfo.systemUptime
                    let context = try self.directionContext(root: root, route: route, cancellation: cancellation)
                    defer {
                        self.directionStore.release()
                        self.servicePressureAtCheckpoint()
                    }
                    self.servicePressureAtCheckpoint()
                    let items = try OpusTextSegments.translateReady(texts: texts, batchLimit: 2, count: { text in
                        Int(ot_opus_count_direction(context, text, route.direction, route.marker(target.rawValue)))
                    }, run: { inputs in
                        try Self.runReadyBatch(context: context, inputs: inputs, route: route, target: target, cancellation: cancellation)
                    }, checkCancellation: {
                        try cancellation.check()
                        self.servicePressureAtCheckpoint()
                    }, progress: progress, completed: completed)
                    try cancellation.check()
                    continuation.resume(returning: TranslationReadyResult(items: items, processingSeconds: ProcessInfo.processInfo.systemUptime - started))
                } catch { continuation.resume(throwing: error) }
            } }
        } onCancel: { cancellation.cancel() }
    }

    private static func runReadyBatch(context: UnsafeMutableRawPointer, inputs: [String], route: OpusDirectionRoute,
                                      target: SpeechLanguage, cancellation: OpusCancellation) throws -> [OpusBatchResult] {
        let inputBuffers: [UnsafeMutablePointer<CChar>?] = inputs.map { strdup($0) }
        defer { inputBuffers.forEach { free($0) } }
        guard inputBuffers.allSatisfy({ $0 != nil }) else { throw PipelineError.inference }
        let inputPointers: [UnsafePointer<CChar>?] = inputBuffers.map { $0.map { UnsafePointer($0) } }
        let capacity = 65_536
        let outputBuffers = inputs.map { _ in UnsafeMutablePointer<CChar>.allocate(capacity: capacity) }
        for output in outputBuffers { output.initialize(repeating: 0, count: capacity) }
        defer { for output in outputBuffers { output.deinitialize(count: capacity); output.deallocate() } }
        let outputPointers: [UnsafeMutablePointer<CChar>?] = outputBuffers.map { $0 }
        let capacities = Array(repeating: Int32(capacity), count: inputs.count)
        var codes = Array(repeating: Int32(-1), count: inputs.count)
        let code = inputPointers.withUnsafeBufferPointer { input in
            outputPointers.withUnsafeBufferPointer { output in
                capacities.withUnsafeBufferPointer { capacities in
                    codes.withUnsafeMutableBufferPointer { codes in
                        ot_opus_run_batch_direction(context, input.baseAddress, Int32(inputs.count), route.direction,
                            route.marker(target.rawValue), cancellation.pointer, output.baseAddress, capacities.baseAddress, codes.baseAddress)
                    }
                }
            }
        }
        if code == 2 { throw CancellationError() }
        guard code == 0 else { throw PipelineError.inference }
        return try codes.enumerated().map { index, code in
            if code == 1 { return OpusBatchResult.limit }
            guard code == 0 else { throw PipelineError.inference }
            let text = String(cString: outputBuffers[index]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw PipelineError.inference }
            return OpusBatchResult.translated(text)
        }
    }
    #endif


    func unload() async {
        cancel()
        await withCheckedContinuation { continuation in queue.async {
            self.clearContexts(reason: "unload")
            self.servicePressureAtCheckpoint()
            continuation.resume()
        } }
    }
    deinit {
        #if os(macOS)
        memoryPressureSource?.cancel()
        directionStore.removeAll(reason: "deinit")
        #endif
        if let context { ot_opus_free(context) }
    }
}
