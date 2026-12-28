import AppIntents
import Foundation
import OfflineCore
import UniformTypeIdentifiers

/// The shortcut records one clip and owns the clipboard action. No capture
/// session, cloud fallback, translation, model download or history entry here.
struct RussianDictation: AppIntent {
    /// One limit for Kat-chat capture and audio supplied by Shortcuts (including Kat-RU).
    static let maximumSeconds = 10 * 60

    static var title: LocalizedStringResource = "Русская диктовка без перевода"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Аудиофайл", supportedContentTypes: [.audio],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var audio: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        try Task.checkCancellation()
        guard case .recording(let recording) = try await IncomingKind.recording.readFile(audio)
        else { throw IncomingFailure.unsupported }
        let text = try await ScreenPreview.run {
            try await Self.recognize(recording)
        }
        return .result(value: text)
    }

    // Read the same saved preference as the Models screen, even during a cold
    // background start. Do not initialize the conversation session or wait for
    // its download coordinator to restore transient installedURL properties.
    static func selectedModel(root: URL = ModelDownloader.root) async throws -> (backend: any ASRBackend, url: URL, id: String) {
        let preference = RecognitionPreference.restoredSelection(
            UserDefaults.standard.string(forKey: "recognitionPreference"), includeExperimental: true)
        let packages = PackageStore(root: root.appendingPathComponent("RecognitionPackages", isDirectory: true))
        func installed(_ id: String) async throws -> URL? {
            guard let package = await RecognitionPackages.definitions.first(where: { $0.id == id })
            else { return nil }
            return try await packages.readyDirectory(for: package.manifest)
        }
        // Automatic favours the smaller CPU model for a short background job.
        // An explicit choice is strict. Only Automatic may try the other pack.
        if preference == .tinyASR || preference == .automatic {
            #if KAT_TINYASR
            if let directory = try await installed(TinyASRPack.east.id) {
                return (TinySpeechBackend(), directory, TinyASRPack.east.id)
            }
            #endif
            if preference == .tinyASR { throw RecognitionError.downloadRequired }
        }
        if preference == .whisper || preference == .automatic {
            let store = ModelStore(root: root.appendingPathComponent("Models", isDirectory: true))
            guard let file = try await store.installedURL(for: .turbo)
            else { throw RecognitionError.downloadRequired }
            // The shortcut can run behind another app. Avoid submitting Metal
            // command buffers from this background process.
            return (WhisperBackend(useGPU: false), file, ModelDescriptor.turbo.id)
        }
        if preference == .ultra, RecognitionCatalog.prefersUltra(.russian) {
            guard let directory = try await installed(RecognitionCatalog.ultraID)
            else { throw RecognitionError.downloadRequired }
            return (CoreMLRecognitionBackend(), directory, RecognitionCatalog.ultraID)
        }
        throw PipelineError.recognitionUnavailable
    }

    private static func recognize(_ recording: SharedRecording) async throws -> String {
        try await recognize(AudioFileImport.read(recording.url, maximumSeconds: Double(maximumSeconds)))
    }

    static func recognize(_ clip: CapturedAudio) async throws -> String {
        try Task.checkCancellation()
        guard clip.samples.contains(where: { $0 != 0 }) else { throw PipelineError.noSpeech }
        let (backend, url, _) = try await selectedModel()
        do {
            try await backend.load(modelURL: url)
            let text = try await transcribe(clip, using: backend)
            await backend.unload()
            return text
        } catch {
            await backend.unload()
            throw error
        }
    }

    static func transcribe(_ clip: CapturedAudio, using backend: any ASRBackend) async throws -> String {
        let result = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await backend.transcribe(clip, language: .russian)
        } onCancel: { backend.cancel() }
        try Task.checkCancellation()
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { throw PipelineError.noSpeech }
        return text
    }
}
