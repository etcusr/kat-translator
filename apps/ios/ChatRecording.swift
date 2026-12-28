import ActivityKit
import AppIntents
import AVFoundation
import OfflineCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A cancelled prompt must never start another capture or touch the clipboard.
/// Only a failure before recording starts returns no value to Shortcuts.
struct ChatRecordReply: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Записать ответ в чате"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String?> {
        try Task.checkCancellation()
        guard #available(iOS 26.0, *) else { return .result(value: nil as String?) }
        let outcome = try await ScreenPreview.withExclusiveModels {
            try await record()
        }
        guard let outcome else { return .result(value: nil as String?) }
        let result = try await chooseReply(outcome)
        return .result(value: Optional(result))
    }

    @available(iOS 26.0, *)
    @MainActor private func record() async throws -> String? {
        guard let recording = try await ChatRecording.begin() else { return nil }
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                let stop: LocalizedStringResource = "Стоп"
                let cancel: LocalizedStringResource = "Отмена"
                let snippet = ChatDraftSnippet(session: recording.id)
                try await recording.waitForStop {
                    try await requestConfirmation(
                        actionName: .custom(acceptLabel: stop, acceptAlternatives: [],
                                            denyLabel: cancel, denyAlternatives: []),
                        snippetIntent: snippet)
                }
                let final = try await ScreenPreview.leased { try await recording.finish() }
                await recording.close()
                return final
            } catch {
                await recording.close()
                throw error
            }
        } onCancel: { Task { @MainActor in recording.cancel() } }
    }
}

@available(iOS 26.0, *)
struct ChatDraftSnippet: SnippetIntent {
    static var title: LocalizedStringResource = "Черновик ответа"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "Запись") var session: String
    init() {}
    init(session: String) { self.session = session }

    @MainActor func perform() async throws -> some IntentResult & ShowsSnippetView {
        guard let live = ChatRecording.current, live.id == session, live.showingDraft else {
            throw CancellationError()
        }
        let message = live.stopped ? L10n.text("Запись завершена") : L10n.text("Диктовка до одной минуты")
        let draft = live.draft.isEmpty ? "…" : live.draft
        return .result(view: VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: live.stopped ? "checkmark.circle" : "waveform")
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Text(verbatim: draft).font(.body).lineLimit(3, reservesSpace: true)
                .truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading).privacySensitive()
        }.padding(12))
    }
}

/// Shortcuts can supply its own audio if Kat cannot record in the background.
/// In this case only the finished recording is available for a preview.
struct ChatRecordedReply: AppIntent {
    static var title: LocalizedStringResource = "Выбрать ответ из записи"
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }
    @Parameter(title: "Аудиофайл", supportedContentTypes: [.audio],
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var audio: IntentFile

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        try Task.checkCancellation()
        let dictation = RussianDictation()
        dictation.audio = audio
        guard let text = try await dictation.perform().value, !text.isEmpty else { throw PipelineError.noSpeech }
        return .result(value: try await chooseReply(text))
    }
}

private extension AppIntent {
    /// Never interpret an interrupted translation or a dismissed sheet as a
    /// request to copy. A missing translation pack still leaves Russian usable.
    @MainActor func chooseReply(_ original: String) async throws -> String {
        try Task.checkCancellation()
        let reply = ChatTranslateReply()
        reply.text = original
        let translated: String?
        do {
            translated = try await reply.perform().value
        } catch is CancellationError {
            throw CancellationError()
        } catch PipelineError.cancelled {
            throw CancellationError()
        } catch {
            translated = nil
        }
        try Task.checkCancellation()
        guard #available(iOS 26.0, *) else {
            guard let translated, !translated.isEmpty else { throw PipelineError.inference }
            return translated
        }
        let target = try? ChatTranslateReply.destination(AppModel.savedLanguages())
        let code = target?.rawValue.uppercased() ?? L10n.text("Перевод")
        let prompt: LocalizedStringResource = "Нажмите на текст, чтобы скопировать"
        let unavailable: LocalizedStringResource = "Перевод недоступен. Можно скопировать русский текст."
        // Shortcuts renders each action on one line. Keep short replies
        // directly tappable, but show longer text above compact copy buttons.
        let detailed = max(original.count, translated?.count ?? 0) > 31
        let copy = L10n.text("Копировать")
        let ru = IntentChoiceOption(title: detailed ? "\(copy) RU" : "RU · \(original)")
        let other = IntentChoiceOption(title: detailed ? "\(copy) \(code)" : "\(code) · \(translated ?? "")")
        let available = translated?.isEmpty == false
        let options: [IntentChoiceOption] = available ? [ru, other, .cancel] : [ru, .cancel]
        let dialog: IntentDialog
        if detailed {
            // The one-line option labels truncate long messages. Put the
            // preview in the prompt and always return the complete string.
            func excerpt(_ text: String) -> String {
                text.count <= 210 ? text : String(text.prefix(209)) + "…"
            }
            if let translated, available {
                dialog = IntentDialog("RU · \(excerpt(original))\n\n\(code) · \(excerpt(translated))")
            } else {
                dialog = IntentDialog("\(String(localized: unavailable))\n\nRU · \(excerpt(original))")
            }
        } else {
            dialog = IntentDialog(available ? prompt : unavailable)
        }
        let choice = try await requestChoice(between: options, dialog: dialog)
        try Task.checkCancellation()
        if choice == other, let translated, available { return translated }
        guard choice == ru else { throw CancellationError() }
        return original
    }
}

@available(iOS 26.0, *)
@MainActor private final class ChatRecording {
    static private(set) var current: ChatRecording?
    let id = UUID().uuidString
    private(set) var draft = ""
    private(set) var showingDraft = false
    private(set) var stopped = false
    private var cancelled = false
    private var starting = true
    private var capture: AudioQueueCapture?
    private var sink: RecordingSink?
    private var activity: Activity<ChatRecordingAttributes>?
    private var expiry: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var sessionActive = false
    private var promptTask: Task<Void, Never>?
    private var promptResult: CheckedContinuation<Void, Error>?
    private var previewTask: Task<Void, Never>?
    private var recognizer: (any ASRBackend)?
    #if targetEnvironment(simulator)
    private var replay: Task<Void, Never>?
    #endif

    static func begin() async throws -> ChatRecording? {
        guard current == nil else { throw Self.busy }
        if let model = (UIApplication.shared.delegate as? AppDelegate)?.model,
           model.recorder.isRecording || model.recorder.starting { throw Self.busy }
        guard !UserDefaults.standard.bool(forKey: "chatSystemRecorder") else { return nil }
        let live = ChatRecording()
        current = live
        do {
            try await live.start()
        } catch {
            live.starting = false
            let cancelled = live.cancelled
            await live.close()
            try Task.checkCancellation()
            if cancelled || error is CancellationError { throw CancellationError() }
            return nil
        }
        live.starting = false
        guard !live.cancelled, !Task.isCancelled else {
            await live.close()
            throw CancellationError()
        }
        live.expiry = Task { [weak live] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, let live else { return }
            live.stop()
            guard live.showingDraft else { return }
            ChatDraftSnippet.reload()
            // Bound retained audio and model residency even if the sheet vanishes.
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled, live.showingDraft { live.cancel() }
        }
        return live
    }

    private static var busy: NSError {
        NSError(domain: "KatChat", code: 1, userInfo: [NSLocalizedDescriptionKey:
            L10n.text("Микрофон занят. Завершите звонок или голосовой сеанс и повторите запись.")])
    }

    private func start() async throws {
        #if !targetEnvironment(simulator)
        guard AVAudioApplication.shared.recordPermission == .granted,
              ActivityAuthorizationInfo().areActivitiesEnabled else { throw Self.busy }
        #endif
        guard let vad = Bundle.main.url(forResource: "silero_vad", withExtension: "onnx") else {
            throw PipelineError.modelLoad
        }
        let detector = try await Task.detached { try SpeechActivityDetector(modelURL: vad, silenceSeconds: 30) }.value
        try Task.checkCancellation()
        // Pauses do not stop manual dictation. The independent timer bounds
        // microphone use and RecordingSink independently caps retained PCM.
        let sink = RecordingSink(detector: detector, maxSeconds: 60, onLimit: {}) { [weak self] in
            Task { @MainActor in self?.cancel() }
        }
        self.sink = sink
        #if targetEnvironment(simulator)
        // The lab injects synthetic audio through the same PCM/VAD path.
        let test = URL.documentsDirectory.appendingPathComponent("kat-stop-fixture.wav")
        guard FileManager.default.fileExists(atPath: test.path) else { throw Self.busy }
        let audio = try AudioFileImport.read(test, maximumSeconds: 60)
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                   channels: 1, interleaved: true)!
        replay = Task {
            for i in stride(from: 0, to: audio.samples.count, by: 2048) {
                guard !Task.isCancelled else { return }
                let samples = audio.samples[i..<min(i + 2048, audio.samples.count)]
                do {
                    let pcm = try samples.withUnsafeBytes { bytes in
                        try AudioQueueCapture.copyPCM(bytes.baseAddress!, byteCount: bytes.count,
                                                      capacity: bytes.count, format: format)
                    }
                    sink.append(pcm)
                } catch { sink.onFailure(); return }
                try? await Task.sleep(for: .milliseconds(128))
            }
        }
        #else
        let limit = Date().addingTimeInterval(60)
        let live = try Activity<ChatRecordingAttributes>.request(
            attributes: ChatRecordingAttributes(until: limit),
            content: ActivityContent(state: .init(), staleDate: limit), pushType: nil)
        activity = live
        monitor = Task { [weak self] in
            for await state in live.activityStateUpdates {
                guard !Task.isCancelled else { return }
                if state == .ended || state == .dismissed {
                    self?.cancel()
                    return
                }
            }
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
        try session.setActive(true)
        sessionActive = true
        // The queue's format belongs to this input device. Discard rather
        // than silently using a partial recording when the route changes.
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session,
                                                                      queue: .main) { [weak self] event in
                if name == AVAudioSession.routeChangeNotification {
                    let raw = (event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
                    guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                          [.oldDeviceUnavailable, .newDeviceAvailable, .noSuitableRouteForCategory].contains(reason)
                    else { return }
                }
                Task { @MainActor in self?.cancel() }
            })
        }
        guard session.sampleRate > 0, session.inputNumberOfChannels > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: session.sampleRate,
                  channels: AVAudioChannelCount(session.inputNumberOfChannels), interleaved: true)
        else { throw AudioError.invalidFormat }
        let queue = AudioQueueCapture(format: format, receive: { sink.append($0) }, failure: sink.onFailure)
        capture = queue
        try Task.checkCancellation()
        try await queue.start()
        #endif
    }

    // A phone call or loss of the activity may end capture without the
    // system returning a decision. Resume exactly once on either event.
    func waitForStop(_ show: @escaping @MainActor () async throws -> Void) async throws {
        guard !cancelled else { throw CancellationError() }
        showingDraft = true
        preview()
        try await withCheckedThrowingContinuation { result in
            promptResult = result
            promptTask = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    try await show()
                    self?.resolve(.success(()))
                } catch {
                    self?.resolve(.failure(error))
                }
            }
        }
        try Task.checkCancellation()
    }

    private func resolve(_ result: Result<Void, Error>) {
        showingDraft = false
        expiry?.cancel()
        let continuation = promptResult
        promptResult = nil
        promptTask = nil
        continuation?.resume(with: result)
    }

    private func preview() {
        guard let sink else { return }
        previewTask = Task { [weak self] in
            do {
                guard let self else { return }
                let (backend, url, _) = try await RussianDictation.selectedModel()
                try Task.checkCancellation()
                do {
                    try await backend.load(modelURL: url)
                } catch {
                    await backend.unload()
                    return
                }
                self.recognizer = backend
                var last = 0
                while !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(850))
                    let end = min(await sink.speechEnd(), 60 * 16_000)
                    guard end >= 9_600, end > last else { continue }
                    last = end
                    let part = try await sink.snapshot(max(0, end - 8 * 16_000)..<end)
                    let result: ASRResult
                    do {
                        result = try await backend.transcribe(part, language: .russian)
                    } catch PipelineError.noSpeech, WhisperError.noSpeech {
                        continue
                    }
                    try Task.checkCancellation()
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if self.showingDraft, !text.isEmpty, text != self.draft {
                        self.draft = text
                        ChatDraftSnippet.reload()
                    }
                }
            } catch {
                // A failed preview must not prevent a full pass after Stop.
            }
        }
    }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        monitor?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        sink?.setPaused(true)
        #if targetEnvironment(simulator)
        replay?.cancel()
        #endif
        capture?.stop()
        capture = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
        if let activity {
            self.activity = nil
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        previewTask?.cancel()
        recognizer?.cancel()
    }

    func cancel() {
        cancelled = true
        promptTask?.cancel()
        resolve(.failure(CancellationError()))
        if !starting { stop() }
    }

    func finish() async throws -> String {
        showingDraft = false
        stop()
        await previewTask?.value
        guard !cancelled, let sink else { throw CancellationError() }
        let clip = try await sink.finish()
        try Task.checkCancellation()
        if let recognizer {
            return try await RussianDictation.transcribe(clip, using: recognizer)
        }
        return try await RussianDictation.recognize(clip)
    }

    func close() async {
        cancel()
        await previewTask?.value
        if let recognizer { await recognizer.unload() }
        recognizer = nil
        sink = nil
        draft = ""
        if Self.current === self { Self.current = nil }
    }
}
