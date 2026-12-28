import AppIntents
import OfflineCore
import UIKit
import UniformTypeIdentifiers

/// A background shortcut has no camera scene, no permission UI, no network,
/// and no access to the foreground translator's model context. Return only
/// flattened pixels to the next action (Quick Look), never a saved photo.
struct QuickScreenTranslation: AppIntent {
    static var title: LocalizedStringResource = "Перевести снимок без открытия Kat"
    static var description = IntentDescription("Локальный перевод через VoxNexus. После этого действия добавьте «Быстрый просмотр».")
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Снимок экрана", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Перевести \(\.$screenshot) без открытия Kat") }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let bytes = try await ScreenPreview.translate(screenshot)
        return .result(value: IntentFile(data: bytes, filename: "Kat.png", type: .png))
    }
}

private enum PreviewError: LocalizedError {
    case busy, noText, noModel, unreadable
    var errorDescription: String? {
        switch self {
        case .busy: return L10n.text("Дождитесь перевода предыдущего снимка.")
        case .noText: return L10n.text("На снимке не найден текст.")
        case .noModel: return L10n.text("Для быстрого просмотра нужен VoxNexus. Откройте снимок в Kat, чтобы выбрать другой переводчик.")
        case .unreadable: return L10n.text("Не удалось перевести снимок. Попробуйте открыть его в Kat.")
        }
    }
}

/// Release the short execution grant on every exit, including an expired
/// request. A Shortcut can also provide time independently of this grant.
@MainActor private final class PreviewLease {
    private var id = UIBackgroundTaskIdentifier.invalid

    func start(onExpiration: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: "Kat screen preview") { [weak self] in
            onExpiration()
            self?.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

@MainActor enum ScreenPreview {
    private static var inProgress = false

    static func translate(_ file: IntentFile) async throws -> Data {
        try await run { try await render(file) }
    }

    // Share the background grant and serialize model loading across both routes.
    static func withExclusiveModels<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard !inProgress else { throw PreviewError.busy }
        inProgress = true
        defer { inProgress = false }
        return try await operation()
    }

    static func run<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
        try await withExclusiveModels { try await leased(operation) }
    }

    static func leased<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> T) async throws -> T {
        let work = Task { try await operation() }
        let lease = PreviewLease()
        lease.start { work.cancel() }
        defer { lease.end() }
        return try await withTaskCancellationHandler {
            let bytes = try await work.value
            try Task.checkCancellation()
            return bytes
        } onCancel: { work.cancel() }
    }

    private static func render(_ file: IntentFile) async throws -> Data {
        try Task.checkCancellation()
        let languages = AppModel.savedLanguages()
        let input = try await IncomingKind.screen.readFile(file)
        guard case .screen(let image) = input else { throw IncomingFailure.unsupported }
        let pair = languages.pair
        let detect = pair != nil || languages.automaticActive(in: .camera)
        let hint = detect ? nil : languages.runtimeSource
        guard hint.map(HybridOCR.supports) ?? true else { throw PreviewError.unreadable }
        let observation = try await HybridOCR().recognize(image, source: hint, forceOpen: false,
            modelURL: nil, mergeParagraphs: true, cpuOnly: true)
        try Task.checkCancellation()
        guard !observation.blocks.isEmpty else { throw PreviewError.noText }
        let text = observation.blocks.map(\.text).joined(separator: "\n")
        let detected = pair == nil ? TextLanguageDetection.detect(text) : pair?.detect(text)
        guard let source = hint ?? detected, let target = pair?.other(than: source) ?? languages.runtimeTarget,
              source != target else { throw PipelineError.textNeedsLanguage }
        guard TranslationModel.voxNexus.supports(source: source, target: target),
              CompactPack.voxAvailable else { throw PreviewError.noModel }
        let pack = PackageDownloadCoordinator.shared.vox
        guard let url = try await pack.store.installedURL(for: pack.model) else { throw PreviewError.noModel }
        try Task.checkCancellation()
        let backend = VoxTranslationBackend(useMetal: false)
        let session = ImageTranslationSession(backend: backend)
        await withTaskCancellationHandler {
            await session.prepare(url, model: .voxNexus)
            if session.ready, !Task.isCancelled {
                session.submit(observation.blocks, source: source, target: target)
                await session.waitForIdle()
            }
        } onCancel: {
            backend.cancel()
            Task { @MainActor in await session.close() }
        }
        let blocks = session.translated
        let complete = session.complete
        await session.close()
        try Task.checkCancellation()
        guard complete, !blocks.isEmpty else { throw PreviewError.unreadable }
        return try await Task.detached(priority: .userInitiated) {
            let size = CGSize(width: image.width, height: image.height)
            let overlay = CameraOverlay.render(size: size, blocks: blocks, screenshot: image)
            guard let png = CameraOverlay.composite(image, overlay: overlay).pngData() else {
                throw PreviewError.unreadable
            }
            return png
        }.value
    }
}
