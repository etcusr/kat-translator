import Foundation
import OfflineCore

/// Model choice selects one engine; switching always releases every native context first.
/// Index 9B uses MLX on Mac and GGUF/Metal on iPhone.
final class RoutedTranslationBackend: TranslationBackend, @unchecked Sendable {
    private let llama: any TranslationBackend
    private let vox: any TranslationBackend
    private let lock = NSLock()
    private var model: TranslationModel = .index9B
    #if os(macOS)
    private var residencyObserver: NSObjectProtocol?
    private var pressureMonitor: DispatchSourceMemoryPressure?
    private static var idleSeconds: Double {
        let saved = UserDefaults.standard.object(forKey: "macTranslationIdleMinutes") as? Double ?? 5
        return (saved.isFinite ? min(60, max(1, saved)) : 5) * 60
    }
    #endif
    #if os(macOS)
    private static func indexBackend() -> any TranslationBackend { MLXTranslationBackend() }
    #else
    private static func indexBackend() -> any TranslationBackend { LlamaTranslationBackend() }
    #endif
    init(llama: (any TranslationBackend)? = nil) {
        #if os(macOS)
        self.llama = RetainedTranslationBackend(base: llama ?? Self.indexBackend(), idleSeconds: Self.idleSeconds)
        vox = RetainedTranslationBackend(base: VoxTranslationBackend(), idleSeconds: Self.idleSeconds)
        let monitor = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        monitor.setEventHandler { [weak self] in
            guard let self else { return }
            Task { await self.releaseIdleMemory() }
        }
        pressureMonitor = monitor
        monitor.activate()
        residencyObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            let seconds = Self.idleSeconds
            Task { for backend in [self.llama, self.vox] {
                await (backend as? RetainedTranslationBackend)?.setIdleTimeout(seconds)
            } }
        }
        #else
        self.llama = llama ?? Self.indexBackend()
        #if targetEnvironment(simulator)
        // The simulator's Metal backend can load the GGUF but fail every inference.
        vox = VoxTranslationBackend(useMetal: false)
        #else
        vox = VoxTranslationBackend()
        #endif
        #endif
    }
    deinit {
        #if os(macOS)
        pressureMonitor?.cancel()
        if let residencyObserver { NotificationCenter.default.removeObserver(residencyObserver) }
        #endif
    }

    #if os(macOS)
    func releaseIdleMemory() async {
        for backend in [llama, vox] {
            await (backend as? RetainedTranslationBackend)?.releaseIdleMemory()
        }
    }
    #endif

    private var active: any TranslationBackend {
        lock.lock(); defer { lock.unlock() }
        switch model {
        case .voxNexus: return vox
        default: return llama
        }
    }
    private func select(_ value: TranslationModel) { lock.lock(); defer { lock.unlock() }; model = value }
    func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    func load(modelURL: URL, model: TranslationModel) async throws {
        guard TranslationModel.selectable.contains(model) else { throw PipelineError.modelLoad }
        await unload()
        select(model)
        try await active.load(modelURL: modelURL, model: model)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await active.translate(text: text, source: source, target: target)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await active.translate(text: text, source: source, target: target, progress: progress)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await active.translate(text: text, source: source, target: target, progress: progress, partial: partial)
    }
    func translateProvisional(text: String, source: SpeechLanguage, target: SpeechLanguage,
                              progress: @escaping @Sendable (TranslationProgress) -> Void,
                              partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await active.translateProvisional(text: text, source: source, target: target, progress: progress, partial: partial)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await active.translate(text: text, source: source, target: target, document: document, progress: progress, partial: partial)
    }
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        try await active.translateReady(texts: texts, source: source, target: target, progress: progress, completed: completed)
    }
    func cancel() { vox.cancel(); llama.cancel() }
    func unload() async { cancel(); await vox.unload(); await llama.unload() }
}
