import Foundation
import OfflineCore
final class MLXTranslationFlag: @unchecked Sendable {
    let pointer: UnsafeMutableRawPointer
    init() throws { guard let p = kat_mlx_flag_create() else { throw PipelineError.modelLoad }; pointer = p }
    private let lock = NSLock()
    private var cancelledValue = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelledValue }
    func cancel() { lock.lock(); cancelledValue = true; lock.unlock(); kat_mlx_flag_cancel(pointer) }
    deinit { kat_mlx_flag_free(pointer) }
}
// The bridge delivers callbacks synchronously on the engine queue.
final class MLXPartialReporter {
    private var lastPiece: String?
    private let completed: String
    private let report: @Sendable (String) -> Void
    private let separator: String
    init(completed: String, separator: String = " ", report: @escaping @Sendable (String) -> Void) {
        self.completed = completed; self.separator = separator; self.report = report
    }
    func receive(_ text: String) {
        lastPiece = text
        report(TranslationJoiner.preview(text, after: completed, separator: separator))
    }
    func finish(_ text: String) {
        // MLX generally streams the final tokens before returning. Only fill a
        // missing or corrected ending, without comparing the entire document.
        if lastPiece?.utf8.elementsEqual(text.utf8) != true { receive(text) }
    }
}
enum MLXTranslationPlan {
    // The target-only template can treat Finnish sentence-initial nouns
    // as names or echo Ukrainian input when Russian is requested.
    // Use the same source-aware prompt for budgeting and decoding.
    static func request(_ text: String, source: SpeechLanguage, target: SpeechLanguage)
        -> (prefix: String, text: String, suffix: String) {
        let model = TranslationModel.index9B
        if (source == .lang_fi && target == .english) || (source == .lang_uk && target == .russian) {
            return ("<|im_start|>user\nTranslate the following text from \(source.englishName) into \(target.englishName). Choose word meanings according to context. Output only the translation, without explanations.\n\n",
                    text, model.suffix)
        }
        return model.request(text: text, source: source, target: target)
    }

    static func prepare(_ text: String, source: SpeechLanguage, target: SpeechLanguage,
                        candidate: IndexQualityPreparation.Prepared?, smallChunks: Bool,
                        cancelled: () -> Bool, count: (String, String, String) -> Int) throws
        -> (whole: IndexQualityPreparation.Prepared?, pieces: [String]) {
        // For short input the chunk planner and preflight count the same source.
        // Reuse only the last exact byte sequence within this request.
        var last: (text: String, count: Int)?
        var failed = false
        func sourceTokens(_ input: String) -> Int {
            if failed || cancelled() { return 0 }
            if let last, last.text.utf8.elementsEqual(input.utf8) { return last.count }
            let value = count("", input, "")
            if value <= 0 { failed = true }
            last = (input, value)
            return value
        }
        func check() throws {
            if cancelled() { throw CancellationError() }
            if failed { throw PipelineError.inference }
        }
        func fits(_ request: (prefix: String, text: String, suffix: String)) -> Bool {
            // The recursive splitter takes a nonthrowing predicate. Stop descending
            // on cancellation or tokenizer error and propagate it before generation.
            if cancelled() || failed { return true }
            let prompt = count(request.prefix, request.text, request.suffix)
            if prompt <= 0 { failed = true; return true }
            if cancelled() { return true }
            guard prompt <= 1536 else { return false }
            let tokens = sourceTokens(request.text)
            if cancelled() || failed { return true }
            return TranslationPreflight.fits(promptTokens: prompt, sourceTokens: tokens)
        }
        // Never reapply whole-input preparation to a split fragment.
        if let candidate, fits(candidate.request) {
            try check()
            return (candidate, [text])
        }
        try check()
        let planned = smallChunks
            ? try TranslationChunks.plan(text, count: sourceTokens, cancelled: cancelled) : [text]
        var pieces: [String] = []
        for piece in planned {
            try check()
            pieces += try TranslationPreflight.splitPreservingWhitespace(piece) {
                fits(request($0, source: source, target: target))
            }
        }
        try check()
        return (nil, pieces)
    }
}
private enum MacGlossaryError: LocalizedError {
    case preparation
    var errorDescription: String? { L10n.text("Не удалось подготовить экспериментальный словарь. Отключите его в настройках и повторите перевод.") }
}
enum MacTranslationOptions {
    static func glossaryEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.boolPreference("macExperimentalTranslationGlossary", fallback: false)
    }
    static func chunksEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.boolPreference("macExperimentalTranslationChunks", fallback: true)
    }
}
final class MLXTranslationBackend: TranslationBackend, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.translation", qos: .userInitiated)
    private var context: UnsafeMutableRawPointer?
    private let model: TranslationModel = .index9B
    private var glossaryDocument: (UUID, Bool)? // Accessed only on the serial engine queue.
    private let lock = NSLock()
    private var flag: MLXTranslationFlag?
    private let chunkingEnabled: @Sendable () -> Bool
    private let glossaryEnabled: @Sendable () -> Bool
    init(glossaryEnabled: @escaping @Sendable () -> Bool = { MacTranslationOptions.glossaryEnabled() }, chunkingEnabled: @escaping @Sendable () -> Bool = { MacTranslationOptions.chunksEnabled() }) {
        self.chunkingEnabled = chunkingEnabled; self.glossaryEnabled = glossaryEnabled
    }
    func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    func load(modelURL: URL, model: TranslationModel) async throws {
        guard model == .index9B else { throw PipelineError.modelLoad }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in queue.async {
            if let old = self.context { kat_mlx_free(old); self.context = nil }
            self.glossaryDocument = nil
            TranslationMemoryTrace.record("load.start", model: model)
            let start = ProcessInfo.processInfo.systemUptime
            guard let resources = Bundle.main.resourceURL else { c.resume(throwing: PipelineError.modelLoad); return }
            self.context = kat_mlx_load(resources.path, modelURL.path)
            TranslationMemoryTrace.record(self.context == nil ? "load.failed" : "load.complete", model: model, seconds: ProcessInfo.processInfo.systemUptime - start)
            if self.context == nil { c.resume(throwing: PipelineError.modelLoad) } else { c.resume() }
        } }
    }
    private func setFlag(_ flag: MLXTranslationFlag?) { lock.lock(); defer { lock.unlock() }; self.flag = flag }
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
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: progress, partial: Optional(partial), document: document)
    }
    private func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                           partial: (@Sendable (String) -> Void)?, document: TranslationDocument? = nil) async throws -> TranslationResult {
        try Task.checkCancellation()
        guard TranslationLanguage.details(source).connected(to: model), TranslationLanguage.details(target).connected(to: model) else { throw PipelineError.modelLanguageUnavailable }
        try TranslationPrompt.validate(text)
        let useSmallChunks = chunkingEnabled()
        let requestedGlossary = glossaryEnabled() && source == .russian && target == .english
        let sharedDocument = document
        let document = document ?? TranslationDocument(text: text)
        try TranslationPrompt.validate(document.text)
        let flag = try MLXTranslationFlag(); setFlag(flag); defer { setFlag(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in self.queue.async {
                do {
                    guard let context = self.context else { throw PipelineError.modelLoad }
                    let started = ProcessInfo.processInfo.systemUptime
                    // Keep the choice stable across a single image, but never enable it
                    // merely because a caller supplies document context.
                    if sharedDocument == nil || self.glossaryDocument?.0 != document.id {
                        self.glossaryDocument = (document.id, requestedGlossary)
                    }
                    let useGlossary = self.glossaryDocument?.1 == true && source == .russian && target == .english
                    if useGlossary { progress(TranslationWork(pieces: [text]).progress) }
                    let prepared = kat_mlx_prepare_glossary(context, useGlossary ? document.text : "", useGlossary ? document.id.uuidString : "", flag.pointer)
                    if prepared == 2 { throw CancellationError() }
                    guard prepared == 0 else { throw MacGlossaryError.preparation }
                    let qualityEnabled = UserDefaults.standard.boolPreference("indexConditionalQuality", fallback: true)
                    let candidate = IndexQualityPreparation.prepare(text.trimmingCharacters(in: .whitespacesAndNewlines),
                        model: self.model, source: source, target: target, enabled: qualityEnabled && !useGlossary)
                    let plan = try MLXTranslationPlan.prepare(text, source: source, target: target,
                        candidate: candidate, smallChunks: useSmallChunks, cancelled: { flag.isCancelled },
                        count: { Int(kat_mlx_count(context, $0, $1, $2)) })
                    var whole = plan.whole
                    var fragments = 0, first: Double?
                    var joiner = TranslationJoiner()
                    var work = TranslationWork(pieces: plan.pieces)
                    progress(work.progress)
                    while let part = work.current {
                        if flag.isCancelled { throw CancellationError() }
                        let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        if input.isEmpty { joiner.skip(part); work.completeCurrent(); progress(work.progress); continue }
                        var output = [CChar](repeating: 0, count: 65_536); var tokenSeconds = -1.0
                        let callStart = ProcessInfo.processInfo.systemUptime
                        TranslationMemoryTrace.record("translate.start", model: self.model)
                        let request = whole?.request ?? MLXTranslationPlan.request(input, source: source, target: target)
                        let done = joiner.text, separator = joiner.separator(before: part)
                        let code: Int32
                        let reporter = partial.map { MLXPartialReporter(completed: done, separator: separator, report: $0) }
                        if let reporter {
                            code = withExtendedLifetime(reporter) {
                                kat_mlx_run_stream(context, request.prefix, request.text, request.suffix,
                                    flag.pointer, &output, output.count, &tokenSeconds, { text, user in
                                        guard let text, let user else { return }
                                        Unmanaged<MLXPartialReporter>.fromOpaque(user).takeUnretainedValue()
                                            .receive(String(cString: text))
                                    }, Unmanaged.passUnretained(reporter).toOpaque())
                            }
                        } else {
                            code = kat_mlx_run(context, request.prefix, request.text, request.suffix, flag.pointer, &output, output.count, &tokenSeconds)
                        }
                        TranslationMemoryTrace.record("translate.complete", model: self.model, seconds: ProcessInfo.processInfo.systemUptime - callStart, code: code)
                        if code == 2 { throw CancellationError() }
                        if code == 1 {
                            // Do not reapply whole-input preparation after a limit split.
                            whole = nil
                            partial?(done)
                            try work.splitCurrent(); progress(work.progress); continue
                        }
                        guard code == 0 else { throw PipelineError.inference }
                        if first == nil && tokenSeconds >= 0 { first = callStart - started + tokenSeconds }
                        let result = String(cString: output).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !result.isEmpty else { throw PipelineError.inference }
                        joiner.append(result, for: part)
                        fragments += 1; work.completeCurrent(); progress(work.progress)
                        if flag.isCancelled { throw CancellationError() }
                        if useSmallChunks { reporter?.finish(result) }
                    }
                    if flag.isCancelled { throw CancellationError() }
                    guard fragments > 0 else { throw PipelineError.noSpeech }
                    continuation.resume(returning: TranslationResult(text: joiner.text, firstTokenSeconds: first,
                        processingSeconds: ProcessInfo.processInfo.systemUptime - started, fragments: fragments))
                } catch { continuation.resume(throwing: error) }
            } }
        } onCancel: { flag.cancel() }
    }
    func unload() async {
        cancel()
        await withCheckedContinuation { c in queue.async { if let p = self.context { kat_mlx_free(p); self.context = nil; TranslationMemoryTrace.record("unload.complete", model: self.model) }; c.resume() } }
    }
    deinit { if let context { kat_mlx_free(context) } }
}
