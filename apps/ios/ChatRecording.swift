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
        let result = try await chooseReply(outcome.original, prepared: outcome)
        return .result(value: Optional(result))
    }

    @available(iOS 26.0, *)
    @MainActor private func record() async throws -> RecordedReply? {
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
        return .result(view: ChatDraftView(draft: live.draft, stopped: live.stopped, until: live.until,
                                           translation: live.translation, target: live.target))
    }
}

/// Render speech as text in the snippet. Shortcuts flattens line breaks in
/// IntentDialog, and its system action titles have room for just one line.
@available(iOS 26.0, *)
struct ChatDraftView: View {
    let draft: String
    let stopped: Bool
    let until: Date?
    var translation = ""
    var target = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: stopped ? "checkmark.circle.fill" : "waveform")
                    .foregroundStyle(stopped ? Color.green : Color.red)
                    .accessibilityHidden(true)
                Text(verbatim: stopped ? L10n.text("Запись завершена") : L10n.text("Диктовка на русском"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if !stopped, let until {
                    Text(timerInterval: until.addingTimeInterval(-Double(RussianDictation.maximumSeconds))...until, countsDown: true)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 64)
                }
            }
            if draft.isEmpty {
                Text(verbatim: stopped ? L10n.text("Распознаю речь…") : L10n.text("Слушаю…"))
                    .foregroundStyle(.secondary)
            } else {
                draftLine("RU", text: draft, translated: false)
                if !translation.isEmpty {
                    Divider()
                    draftLine(target, text: translation, translated: true)
                }
            }
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private func draftLine(_ code: String, text: String, translated: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(verbatim: code)
                .font(.caption.bold())
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(minWidth: 34)
                .background((translated ? Color.teal : Color.secondary).opacity(0.20),
                            in: RoundedRectangle(cornerRadius: 7))
                .fixedSize()
            Text(verbatim: String(text.suffix(280)))
                .lineLimit(translation.isEmpty ? 4 : 3)
                .truncationMode(.head)
                .privacySensitive()
        }
        .accessibilityElement(children: .combine)
    }
}

@available(iOS 26.0, *)
struct ChatReplyView: View {
    let original: String
    let translation: String?
    let target: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("RU", text: original, translated: false)
            Divider()
            if let translation {
                row(target, text: translation, translated: true)
            } else {
                Text(verbatim: L10n.text("Перевод недоступен. Можно скопировать русский текст."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private func row(_ language: String, text: String, translated: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text(verbatim: language)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(minWidth: 36)
                .background((translated ? Color.teal : Color.secondary).opacity(0.20),
                            in: RoundedRectangle(cornerRadius: 7))
                .fixedSize(horizontal: true, vertical: false)
            Text(verbatim: text)
                .font(.body.weight(translated ? .medium : .regular))
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .privacySensitive()
        }
        .accessibilityElement(children: .combine)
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
    @MainActor func chooseReply(_ original: String, prepared: RecordedReply? = nil) async throws -> String {
        try Task.checkCancellation()
        let reply = ChatTranslateReply()
        reply.text = original
        let translated: String?
        do {
            if let ready = prepared?.translated {
                translated = ready
            } else {
                translated = try await reply.perform().value
            }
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
        let current = try? ChatTranslateReply.destination(AppModel.savedLanguages())
        let target = prepared?.translated != nil ? prepared?.target : current
        let code = target?.rawValue.uppercased() ?? L10n.text("Перевод")
        let copy = L10n.text("Копировать")
        let ru = IntentChoiceOption(title: "\(copy) RU")
        let other = IntentChoiceOption(title: "\(copy) \(code)")
        let available = translated?.isEmpty == false
        let options: [IntentChoiceOption] = available ? [ru, other, .cancel] : [ru, .cancel]
        // The snippet may truncate a long preview. Return the complete text
        // only after the user picks a language, never on cancellation.
        let preview = ChatReplyView(original: original, translation: available ? translated : nil, target: code)
        // Shortcuts on iOS 27.2 can leave a view-only choice waiting without a banner.
        let choice = try await requestChoice(
            between: options, dialog: IntentDialog("Выберите текст"), view: preview
        )
        try Task.checkCancellation()
        if choice == other, let translated, available { return translated }
        guard choice == ru else { throw CancellationError() }
        return original
    }
}

@available(iOS 26.0, *)
@MainActor final class ChatRecording {
    static private(set) var current: ChatRecording?
    let id = UUID().uuidString
    private let stream = ChatDictationStream()
    var draft: String { stream.draft }
    var translation: String { String(stream.translated.suffix(280)) }
    var target: String { stream.target?.rawValue.uppercased() ?? "" }
    private(set) var showingDraft = false
    private(set) var stopped = false
    private var cancelled = false
    private var starting = true
    private var capture: AudioQueueCapture?
    private var sink: RecordingSink?
    private var activity: Activity<ChatRecordingAttributes>?
    var until: Date? { activity?.attributes.until }
    private var expiry: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var sessionActive = false
    private var promptTask: Task<Void, Never>?
    private var promptResult: CheckedContinuation<Void, Error>?
    private var previewTask: Task<Void, Never>?
    #if targetEnvironment(simulator)
    private var replay: Task<Void, Never>?
    private var firstTranslation: Double?
    private var pollStarted: Double?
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
            try? await Task.sleep(for: .seconds(RussianDictation.maximumSeconds))
            guard !Task.isCancelled, let live else { return }
            live.reachedLimit()
        }
        return live
    }

    /// The time limit is a Stop, never a request to discard ten minutes of
    /// speech. Resolve before dismissing the prompt so it cannot win the race.
    /// The separate language choice is still required before anything is copied.
    private func reachedLimit() {
        guard !cancelled && showingDraft else { return }
        stop()
        let confirmation = promptTask
        resolve(.success(()))
        confirmation?.cancel()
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
        let sink = RecordingSink(detector: detector, maxSeconds: RussianDictation.maximumSeconds, onLimit: {}) { [weak self] in
            Task { @MainActor in self?.cancel() }
        }
        self.sink = sink
        #if targetEnvironment(simulator)
        // The lab injects synthetic audio through the same PCM/VAD path.
        let test = URL.documentsDirectory.appendingPathComponent("kat-stop-fixture.wav")
        guard FileManager.default.fileExists(atPath: test.path) else { throw Self.busy }
        let audio = try AudioFileImport.read(test, maximumSeconds: Double(RussianDictation.maximumSeconds))
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                   channels: 1, interleaved: true)!
        let pace = max(8, Int(ProcessInfo.processInfo.environment["KAT_LIVE_PACE_MS"] ?? "") ?? 128)
        replay = Task { [weak self] in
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
                try? await Task.sleep(for: .milliseconds(pace))
            }
            if !Task.isCancelled, audio.samples.count == RussianDictation.maximumSeconds * 16_000 {
                self?.reachedLimit()
            }
        }
        #else
        let limit = Date().addingTimeInterval(Double(RussianDictation.maximumSeconds))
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
            guard let self else { return }
            do {
                while !self.stopped && !Task.isCancelled {
                    let more = try await self.stream.advance(sink) {
                        #if targetEnvironment(simulator)
                        if !self.translation.isEmpty && self.firstTranslation == nil {
                            self.firstTranslation = ProcessInfo.processInfo.systemUptime
                        }
                        #endif
                        if self.showingDraft { ChatDraftSnippet.reload() }
                    }
                    if !more && !self.stopped {
                        #if targetEnvironment(simulator)
                        self.pollStarted = ProcessInfo.processInfo.systemUptime
                        defer { self.pollStarted = nil }
                        #endif
                        // Stop wakes the poller. Do not unload a warm recognizer
                        // just because its idle timer was cancelled.
                        try? await Task.sleep(for: .milliseconds(450))
                    }
                }
            } catch {
                // Leave the cursor on the first unprocessed sample. Finish can
                // retry it after capture is closed without replaying prior text.
                await self.stream.unload()
            }
        }
    }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        // Join only committed work. A draft or a pending poll must not
        // delay the final pass over the microphone's remaining samples.
        if !stream.committing { previewTask?.cancel() }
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
    }

    func cancel() {
        cancelled = true
        previewTask?.cancel()
        promptTask?.cancel()
        resolve(.failure(CancellationError()))
        if !starting { stop() }
    }

    func finish() async throws -> RecordedReply {
        showingDraft = false
        stop()
        let worker = previewTask
        await withTaskCancellationHandler {
            await worker?.value
        } onCancel: { worker?.cancel() }
        try Task.checkCancellation()
        guard !cancelled, let sink else { throw CancellationError() }
        let audio = try await sink.finish()
        return try await stream.finish(audio)
    }

    #if targetEnvironment(simulator)
    private enum ReplayError: Error {
        case noFinalTranslation(parts: Int, samples: Int)
        case noTranslationBeforeStop(parts: Int, samples: Int, finalParts: Int, finalSamples: Int)
    }

    /// Replay synthetic PCM through the real recorder without reading the mic
    /// or touching the pasteboard. Only the simulator fixture can call this.
    static func testLive() async throws -> String {
        guard let live = try await begin(), let replay = live.replay else { throw Self.busy }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let mode = ProcessInfo.processInfo.environment["KAT_LIVE_MODE"] ?? ""
            let stats = try await ScreenPreview.withExclusiveModels {
                try await live.waitForStop {
                    if mode == "cancel" {
                        try await Task.sleep(for: .seconds(2))
                        throw CancellationError()
                    }
                    await replay.value
                    if mode == "idle" {
                        // Catch a fresh poll so its natural expiry cannot pass the test.
                        let deadline = ProcessInfo.processInfo.systemUptime + 30
                        while ProcessInfo.processInfo.systemUptime < deadline {
                            if let began = live.pollStarted,
                               ProcessInfo.processInfo.systemUptime - began < 0.1 { return }
                            try await Task.sleep(for: .milliseconds(10))
                        }
                        throw PipelineError.inference
                    }
                    // A limit must release the waiter independently of a tap.
                    if mode == "limit" { throw PipelineError.inference }
                }
                let first = live.firstTranslation
                let before = live.stream.cursor
                let count = live.stream.parts
                let stop = ProcessInfo.processInfo.systemUptime
                if mode == "idle" {
                    // Measure only the join. The last phrase may require slower ASR.
                    live.stop()
                    guard live.previewTask?.isCancelled == true else { throw PipelineError.inference }
                    await live.previewTask?.value
                    guard ProcessInfo.processInfo.systemUptime - stop < 0.3 else { throw PipelineError.inference }
                }
                let reply = try await live.finish()
                let elapsed = ProcessInfo.processInfo.systemUptime - stop
                guard let english = reply.translated, !english.isEmpty else {
                    throw ReplayError.noFinalTranslation(parts: live.stream.parts, samples: live.stream.cursor)
                }
                guard let first, count > 0, before > 0, first < stop else {
                    throw ReplayError.noTranslationBeforeStop(parts: count, samples: before,
                        finalParts: live.stream.parts, finalSamples: live.stream.cursor)
                }
                return "earlyTranslation=\(first - start) stopAt=\(stop - start) stopWait=\(elapsed) " +
                       "before=\(before) samples=\(live.stream.cursor) beforeParts=\(count) parts=\(live.stream.parts)\n" +
                       "source \(reply.original)\noutput \(english)"
            }
            await live.close()
            return stats
        } catch {
            await live.close()
            if error is CancellationError, ProcessInfo.processInfo.environment["KAT_LIVE_MODE"] == "cancel",
               current == nil { return "cancelled without reply" }
            throw error
        }
    }
    #endif

    func close() async {
        cancel()
        await previewTask?.value
        await stream.unload()
        previewTask = nil
        sink = nil
        if Self.current === self { Self.current = nil }
    }
}
