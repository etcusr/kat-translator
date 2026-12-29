import Foundation

/// Retain weights between requests, release them while idle, and transparently reload.
/// Explicit unload forgets the selection. A serial lease prevents idle expiry, model
/// switching and concurrent callers from freeing an engine while it is in use.
public final class RetainedTranslationBackend: TranslationBackend, @unchecked Sendable {
    private let base: any TranslationBackend
    private let state: State
    public init(base: any TranslationBackend, idleSeconds: Double = 300) {
        self.base = base; state = State(base: base, idleSeconds: idleSeconds)
    }
    public func setIdleTimeout(_ seconds: Double) async { await state.configure(seconds) }
    /// Drop only unused native weights. Keep the route for the next request.
    public func releaseIdleMemory() async { await state.releaseIdleMemory() }
    public func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    public func load(modelURL: URL, model: TranslationModel) async throws { try await state.load(modelURL, model) }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in })
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await state.translate(text, source, target, progress, nil)
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                          partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await state.translate(text, source, target, progress, partial)
    }
    public func translateProvisional(text: String, source: SpeechLanguage, target: SpeechLanguage,
                                    progress: @escaping @Sendable (TranslationProgress) -> Void,
                                    partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await state.translate(text, source, target, progress, partial, provisional: true)
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await state.translate(text, source, target, progress, partial, document: document)
    }
    public func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                               progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                               completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        try await state.translateReady(texts, source, target, progress, completed)
    }
    public func cancel() { base.cancel() }
    public func unload() async { base.cancel(); await state.unload() }

    private actor State {
        let base: any TranslationBackend
        var selected: (URL, TranslationModel)?
        var loaded = false, busy = false
        struct Waiter {
            let id: UUID
            let continuation: CheckedContinuation<Bool, Never>
        }
        var waiters: [Waiter] = []
        var timer: Task<Void, Never>?
        var epoch = 0
        var trimWhenIdle = false
        var seconds: Double
        init(base: any TranslationBackend, idleSeconds: Double) {
            self.base = base; seconds = Self.valid(idleSeconds)
        }
        static func valid(_ value: Double) -> Double { value.isFinite && value > 0 ? min(3600, value) : 300 }
        func stopTimer() { epoch += 1; timer?.cancel(); timer = nil }
        func schedule() {
            stopTimer()
            guard !busy else { return }
            guard loaded else { trimWhenIdle = false; return }
            // Let adjacent paragraphs or queued requests use the same weights.
            // A pressure event during inference shortens only this residency.
            let ticket = epoch, delay = trimWhenIdle ? min(2, seconds) : seconds
            timer = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
                await self?.expire(ticket)
            }
        }
        func configure(_ value: Double) {
            let value = Self.valid(value)
            guard value != seconds else { return }
            seconds = value; schedule()
        }
        // A cancelled request must not wait for a long inference to finish,
        // nor cancel the inference that currently owns the engine. Unloading
        // is mandatory, including when its caller has already been cancelled.
        func acquire(cancellable: Bool = true) async -> Bool {
            if !busy {
                busy = true
                stopTimer()
                return true
            }
            let id = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if cancellable && Task.isCancelled {
                        continuation.resume(returning: false)
                    } else {
                        waiters.append(Waiter(id: id, continuation: continuation))
                    }
                }
            } onCancel: {
                if cancellable { Task { await self.removeWaiter(id) } }
            }
        }
        func removeWaiter(_ id: UUID) {
            // If release won the race, the caller owns the lease and will
            // observe cancellation after installing its release defer.
            guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
            waiters.remove(at: index).continuation.resume(returning: false)
        }
        func release() {
            if !waiters.isEmpty { waiters.removeFirst().continuation.resume(returning: true) }
            else { busy = false; schedule() }
        }
        func releaseIdleMemory() async {
            if busy { trimWhenIdle = true; return }
            await expire(epoch)
        }
        func expire(_ ticket: Int) async {
            // No await between checking and taking the lease.
            guard ticket == epoch, !busy, loaded else { return }
            busy = true; stopTimer(); trimWhenIdle = false
            await base.unload(); loaded = false
            release()
        }
        func load(_ url: URL, _ model: TranslationModel) async throws {
            guard await acquire() else { throw CancellationError() }
            defer { release() }
            try Task.checkCancellation()
            if let selected, selected.0 == url, selected.1 == model, loaded { return }
            if loaded { await base.unload(); loaded = false }
            selected = nil
            try Task.checkCancellation()
            do {
                try await base.load(modelURL: url, model: model)
                // A native model loader can finish despite cancellation.
                // Discard the abandoned selection before handing on the lease.
                try Task.checkCancellation()
            } catch {
                await base.unload()
                throw error
            }
            selected = (url, model); loaded = true
        }
        func translate(_ text: String, _ source: SpeechLanguage, _ target: SpeechLanguage,
                       _ progress: @escaping @Sendable (TranslationProgress) -> Void,
                       _ partial: (@Sendable (String) -> Void)?, document: TranslationDocument? = nil, provisional: Bool = false) async throws -> TranslationResult {
            guard await acquire() else { throw CancellationError() }
            defer { release() }
            try Task.checkCancellation()
            guard let selected else { throw PipelineError.modelLoad }
            return try await withTaskCancellationHandler {
                if !loaded {
                    do { try await base.load(modelURL: selected.0, model: selected.1); loaded = true }
                    catch { await base.unload(); throw error }
                }
                try Task.checkCancellation()
                if let document {
                    return try await base.translate(text: text, source: source, target: target, document: document, progress: progress, partial: partial ?? { _ in })
                }
                if provisional, let partial { return try await base.translateProvisional(text: text, source: source, target: target, progress: progress, partial: partial) }
                if let partial { return try await base.translate(text: text, source: source, target: target, progress: progress, partial: partial) }
                return try await base.translate(text: text, source: source, target: target, progress: progress)
            } onCancel: { base.cancel() }
        }
        func translateReady(_ texts: [String], _ source: SpeechLanguage, _ target: SpeechLanguage,
                            _ progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                            _ completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
            guard await acquire() else { throw CancellationError() }
            defer { release() }
            try Task.checkCancellation()
            guard let selected else { throw PipelineError.modelLoad }
            return try await withTaskCancellationHandler {
                if !loaded {
                    do { try await base.load(modelURL: selected.0, model: selected.1); loaded = true }
                    catch { await base.unload(); throw error }
                }
                try Task.checkCancellation()
                return try await base.translateReady(texts: texts, source: source, target: target, progress: progress, completed: completed)
            } onCancel: { base.cancel() }
        }
        func unload() async {
            _ = await acquire(cancellable: false)
            defer { release() }
            await base.unload(); loaded = false; selected = nil; trimWhenIdle = false
        }
        deinit { timer?.cancel() }
    }
}
