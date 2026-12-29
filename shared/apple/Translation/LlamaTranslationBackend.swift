import Foundation
import OfflineCore
private final class TranslationFlag: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
    init() throws { guard let p = ot_mt_flag_create() else { throw PipelineError.modelLoad }; pointer = p }
    func cancel() { ot_mt_flag_cancel(pointer) }
    deinit { ot_mt_flag_free(pointer) }
}
/// Polls the running request's generated text off the translation queue; `stop()` drains the last poll.
private final class PartialWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.translation.partial", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    private var last = ""
    init(context: UnsafeMutableRawPointer, report: @escaping @Sendable (String) -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(60), repeating: .milliseconds(60))
        timer.setEventHandler { [unowned self] in
            var buffer = [CChar](repeating: 0, count: 16_384)
            let length = ot_mt_partial(context, &buffer, buffer.count)
            guard length > 0, length < buffer.count else { return }
            let text = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
            guard text != self.last else { return }
            self.last = text; report(text)
        }
        timer.resume()
    }
    func stop() { timer.cancel(); queue.sync {} }
}
final class LlamaTranslationBackend: TranslationBackend, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.translation", qos: .userInitiated)
    private var context: UnsafeMutableRawPointer?
    private var model: TranslationModel = .index9B
    private let lock = NSLock()
    private var flag: TranslationFlag?
    func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    func load(modelURL: URL, model: TranslationModel) async throws {
        guard model == .index9B else { throw PipelineError.modelLoad }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in queue.async {
            if let old = self.context { ot_mt_free(old); self.context = nil }
            self.model = model
            TranslationMemoryTrace.record("load.start", model: model)
            let start = ProcessInfo.processInfo.systemUptime
            self.context = ot_mt_load(modelURL.path)
            TranslationMemoryTrace.record(self.context == nil ? "load.failed" : "load.complete", model: model, seconds: ProcessInfo.processInfo.systemUptime - start)
            if self.context == nil { c.resume(throwing: PipelineError.modelLoad) } else { c.resume() }
        } }
    }
    private func setFlag(_ flag: TranslationFlag?) { lock.lock(); defer { lock.unlock() }; self.flag = flag }
    func cancel() { lock.lock(); defer { lock.unlock() }; flag?.cancel() }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: progress, partial: nil)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: progress, partial: Optional(partial))
    }
    private func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                           partial: (@Sendable (String) -> Void)?) async throws -> TranslationResult {
        try Task.checkCancellation()
        let flag = try TranslationFlag(); setFlag(flag); defer { setFlag(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in self.queue.async {
                do {
                    // `model` is written by load() on this queue; checking it here sees the model a
                    // concurrent "Auto" switch has just loaded (audit 22.10, iOS M12).
                    guard TranslationLanguage.details(source).connected(to: self.model), TranslationLanguage.details(target).connected(to: self.model) else { throw PipelineError.modelLanguageUnavailable }
                    try TranslationPrompt.validate(text)
                    guard let context = self.context else { throw PipelineError.modelLoad }
                    let started = ProcessInfo.processInfo.systemUptime
                    func fits(_ request: (prefix: String, text: String, suffix: String)) -> Bool {
                        let count = ot_mt_count(context, request.prefix, request.text, request.suffix)
                        guard count > 0 && count <= 1536 else { return false }
                        // Conservative reserve includes the literal instTrans constraints.
                        let sourceCount = ot_mt_count(context, "", request.text, "")
                        return TranslationPreflight.fits(promptTokens: Int(count), sourceTokens: Int(sourceCount))
                    }
                    // Select quality preparation only for the whole input, never a fragment
                    // split out of quoted text or a table. Fall back to the existing planner.
                    let qualityEnabled = UserDefaults.standard.boolPreference("indexConditionalQuality", fallback: true)
                    var whole = IndexQualityPreparation.prepare(text.trimmingCharacters(in: .whitespacesAndNewlines),
                        model: self.model, source: source, target: target, enabled: qualityEnabled)
                    if let candidate = whole, !fits(candidate.request) { whole = nil }
                    let pieces: [String]
                    if whole != nil {
                        pieces = [text]
                    } else {
                        pieces = try TranslationPreflight.splitPreservingWhitespace(text) { input in
                            fits(self.model.request(text: input, source: source, target: target))
                        }
                    }
                    var translated: [String] = []; var first: Double?; var joiner = TranslationJoiner()
                    var work = TranslationWork(pieces: pieces)
                    progress(work.progress)
                    while let part = work.current {
                        let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        if input.isEmpty { joiner.skip(part); work.completeCurrent(); progress(work.progress); continue }
                        var output = [CChar](repeating: 0, count: 65_536); var tokenSeconds = -1.0
                        let callStart = ProcessInfo.processInfo.systemUptime
                        TranslationMemoryTrace.record("translate.start", model: self.model)
                        let request = whole?.request ?? self.model.request(text: input, source: source, target: target)
                        let done = joiner.text, separator = joiner.separator(before: part)
                        let watcher = partial.map { report in
                            PartialWatcher(context: context) {
                                report(TranslationJoiner.preview($0, after: done, separator: separator))
                            }
                        }
                        let code = ot_mt_run(context, request.prefix, request.text, request.suffix, flag.pointer, &output, output.count, &tokenSeconds)
                        watcher?.stop()
                        TranslationMemoryTrace.record("translate.complete", model: self.model, seconds: ProcessInfo.processInfo.systemUptime - callStart, code: code)
                        if code == 2 { throw CancellationError() }
                        if code == 1 {
                            // Do not reapply whole-input preparation after a limit split.
                            whole = nil
                            try work.splitCurrent(); progress(work.progress); continue
                        }
                        guard code == 0 else { throw PipelineError.inference }
                        if first == nil && tokenSeconds >= 0 { first = callStart - started + tokenSeconds }
                        let result = String(cString: output).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw PipelineError.inference }
                        joiner.append(result, for: part)
                        translated.append(result); work.completeCurrent(); progress(work.progress)
                    }
                    guard !translated.isEmpty else { throw PipelineError.noSpeech }
                    continuation.resume(returning: TranslationResult(text: joiner.text, firstTokenSeconds: first,
                        processingSeconds: ProcessInfo.processInfo.systemUptime - started, fragments: translated.count))
                } catch { continuation.resume(throwing: error) }
            } }
        } onCancel: { flag.cancel() }
    }
    func unload() async {
        cancel()
        await withCheckedContinuation { c in queue.async { if let p = self.context { ot_mt_free(p); self.context = nil; TranslationMemoryTrace.record("unload.complete", model: self.model) }; c.resume() } }
    }
    deinit { if let context { ot_mt_free(context) } }
}
