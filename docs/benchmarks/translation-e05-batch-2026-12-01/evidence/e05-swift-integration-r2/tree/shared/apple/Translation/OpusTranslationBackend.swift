import Foundation
import OfflineCore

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
    private var context: UnsafeMutableRawPointer?
    private let lock = NSLock()
    private var flag: OpusCancellation?
    /// Direction packages: the TranslationPackages root; one package context is loaded at a time.
    private var directionsRoot: URL?
    private var loadedPackage: String?
    private func setFlag(_ value: OpusCancellation?) { lock.lock(); defer { lock.unlock() }; flag = value }
    func cancel() { lock.lock(); defer { lock.unlock() }; flag?.cancel() }
    func load(modelURL: URL, model: TranslationModel) async throws {
        guard model == .opusDirections else { return try await load(modelURL: modelURL) }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in queue.async {
            if let previous = self.context { ot_opus_free(previous); self.context = nil }
            self.directionsRoot = modelURL; self.loadedPackage = nil
            continuation.resume()
        } }
    }
    func load(modelURL: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in queue.async {
            if let previous = self.context { ot_opus_free(previous); self.context = nil }
            self.directionsRoot = nil; self.loadedPackage = nil
            self.context = ot_opus_load(modelURL.path)
            if self.context != nil { continuation.resume() } else { continuation.resume(throwing: PipelineError.modelLoad) }
        } }
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try Task.checkCancellation()
        let cancellation = try OpusCancellation(); setFlag(cancellation); defer { setFlag(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in self.queue.async {
                do {
                    // Route from the state load() writes on this queue: a route planned before a
                    // concurrent model switch could run a direction request on the opusBig context (audit 22.10, iOS M12).
                    let directionsRoot = self.directionsRoot
                    let route = directionsRoot.flatMap { root in OpusDirectionRoutes.route(source.rawValue, target.rawValue, available: { route in
                        FileManager.default.fileExists(atPath: root.appendingPathComponent(route.packageID).appendingPathComponent("receipt.json").path)
                    }) }
                    guard directionsRoot == nil ? TranslationModel.opusBig.supports(source: source, target: target) : (route != nil || source == target) else { throw PipelineError.modelLanguageUnavailable }
                    try TranslationPrompt.validate(text)
                    if source == target { return continuation.resume(returning: TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)) }
                    if let route, let root = directionsRoot, self.loadedPackage != route.packageID {
                        if let previous = self.context { ot_opus_free(previous); self.context = nil }
                        self.context = ot_opus_load(root.appendingPathComponent(route.packageID).path)
                        self.loadedPackage = self.context == nil ? nil : route.packageID
                    }
                    guard let context = self.context else { throw PipelineError.modelLoad }
                    func count(_ part: String) -> Int32 {
                        if let route { return ot_opus_count_direction(context, part, route.direction, route.marker(target.rawValue)) }
                        return ot_opus_count(context, part, source.rawValue, target.rawValue)
                    }
                    let started = ProcessInfo.processInfo.systemUptime
                    let pieces = try OpusTextSegments.split(text) { part in
                        let count = count(part)
                        return count > 0 && count <= 480
                    }
                    var work = TranslationWork(pieces: pieces)
                    var translated = "", fragments = 0
                    progress(work.progress)
                    while let part = work.current {
                        let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        if input.isEmpty { work.completeCurrent(); progress(work.progress); continue }
                        var output = [CChar](repeating: 0, count: 65_536)
                        let code = route.map { ot_opus_run_direction(context, input, $0.direction, $0.marker(target.rawValue), cancellation.pointer, &output, output.count) }
                            ?? ot_opus_run(context, input, source.rawValue, target.rawValue, cancellation.pointer, &output, output.count)
                        if code == 2 { throw CancellationError() }
                        if code == 1 { try work.splitCurrent(); progress(work.progress); continue }
                        guard code == 0 else { throw PipelineError.inference }
                        let result = String(cString: output).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw PipelineError.inference }
                        let leading = part.prefix(while: \.isWhitespace)
                        if !translated.isEmpty { translated += leading.contains("\n") ? "\n\n" : " " }
                        translated += result; fragments += 1
                        work.completeCurrent(); progress(work.progress)
                    }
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
        // iOS and the legacy English CT2 package keep their scalar implementation.
        return try await translateReadySequentially(texts: texts, source: source, target: target, progress: progress, completed: completed)
    }

    #if os(macOS)
    private func translateReadyDirections(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                                         progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                                         completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult? {
        try Task.checkCancellation()
        let cancellation = try OpusCancellation(); setFlag(cancellation); defer { setFlag(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TranslationReadyResult?, Error>) in self.queue.async {
                do {
                    try cancellation.check()
                    // Route and context selection stay on the same queue as load/model switching.
                    guard let root = self.directionsRoot else { continuation.resume(returning: nil); return }
                    guard let route = OpusDirectionRoutes.route(source.rawValue, target.rawValue, available: { route in
                        FileManager.default.fileExists(atPath: root.appendingPathComponent(route.packageID).appendingPathComponent("receipt.json").path)
                    }) else { throw PipelineError.modelLanguageUnavailable }
                    for text in texts { try TranslationPrompt.validate(text) }
                    if self.loadedPackage != route.packageID {
                        if let previous = self.context { ot_opus_free(previous); self.context = nil }
                        self.context = ot_opus_load(root.appendingPathComponent(route.packageID).path)
                        self.loadedPackage = self.context == nil ? nil : route.packageID
                    }
                    guard let context = self.context else { throw PipelineError.modelLoad }
                    let started = ProcessInfo.processInfo.systemUptime
                    let items = try OpusTextSegments.translateReady(texts: texts, batchLimit: 2, count: { text in
                        Int(ot_opus_count_direction(context, text, route.direction, route.marker(target.rawValue)))
                    }, run: { inputs in
                        try Self.runReadyBatch(context: context, inputs: inputs, route: route, target: target, cancellation: cancellation)
                    }, checkCancellation: { try cancellation.check() }, progress: progress, completed: completed)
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
            if let context = self.context { ot_opus_free(context); self.context = nil }
            self.loadedPackage = nil
            continuation.resume()
        } }
    }
    deinit { if let context { ot_opus_free(context) } }
}
