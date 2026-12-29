import AppIntents
import OfflineCore
import UIKit
import UniformTypeIdentifiers

/// The route is a visual hint only. No app, recipient, or input field is identified.
struct ChatKeyboardVisible: AppIntent {
    static var title: LocalizedStringResource = "Видна ли клавиатура на снимке"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Снимок экрана", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        try Task.checkCancellation()
        let input = try await IncomingKind.screen.readFile(screenshot)
        guard case .screen(let image) = input else { throw IncomingFailure.unsupported }
        let visible = ChatKeyboardDetector.isVisible(image)
        try Task.checkCancellation()
        return .result(value: visible)
    }
}

/// Shortcuts supplies text (typed or dictated). The intent never reads or writes
/// the clipboard, requests the microphone, chooses a recipient or sends anything.
struct ChatTranslateReply: AppIntent {
    static var title: LocalizedStringResource = "Перевести ответ с русского"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Текст", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw PipelineError.noSpeech }
        guard !input.utf8.contains(0) else { throw PipelineError.unsupportedText }
        // A ten-minute Russian transcript can easily exceed 4 KiB. VoxNexus
        // splits long inputs at model boundaries and rejoins the translations.
        guard input.utf8.count <= 64 * 1024 else { throw PipelineError.tooLong }
        let output = try await ScreenPreview.run {
            try await Self.translate([input], languages: AppModel.savedLanguages())
        }
        return .result(value: output)
    }

    static func destination(_ languages: LanguageSelection) throws -> SpeechLanguage {
        let target = languages.runtimeTarget == .russian ? languages.runtimeSource : languages.runtimeTarget
        guard let target, target != .russian,
              TranslationModel.voxNexus.supports(source: .russian, target: target) else {
            throw PipelineError.modelLanguageUnavailable
        }
        return target
    }

    @MainActor static func translate(_ phrases: [String], languages: LanguageSelection) async throws -> String {
        try Task.checkCancellation()
        let target = try destination(languages)
        let pack = PackageDownloadCoordinator.shared.vox
        guard CompactPack.voxAvailable, let url = try await pack.store.installedURL(for: pack.model) else {
            throw PipelineError.modelLoad
        }
        let backend = VoxTranslationBackend(useMetal: false)
        do {
            let output = try await withTaskCancellationHandler {
                try await backend.load(modelURL: url)
                var result = ""
                for text in phrases {
                    try Task.checkCancellation()
                    let answer = try await backend.translate(text: text, source: .russian, target: target).text
                    let phrase = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !phrase.isEmpty else { throw PipelineError.inference }
                    if !result.isEmpty { result.append(" ") }
                    result.append(phrase)
                }
                try Task.checkCancellation()
                return result
            } onCancel: { backend.cancel() }
            await backend.unload()
            return output
        } catch {
            await backend.unload()
            throw error
        }
    }
}
