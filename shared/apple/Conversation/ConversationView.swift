import SwiftUI
import Combine
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import OfflineCore
#if os(macOS)
/// The editor can change again before language identification finishes.
/// Submitting a translation never waits for this display-only hint.
struct MacDraftLanguageRequest: Equatable, Sendable {
    let text: String
    let languages: LanguageSelection

    init?(_ text: String, languages: LanguageSelection) {
        guard !text.isEmpty, languages.pair != nil || languages.automaticActive(in: .text) else { return nil }
        self.text = text
        self.languages = languages
    }

    nonisolated func detect() async throws -> SpeechLanguage? {
        try await Task.sleep(for: .milliseconds(140))
        try Task.checkCancellation()
        let result: SpeechLanguage?
        if let pair = languages.pair { result = pair.detect(text) }
        else { result = TextLanguageDetection.detect(text) }
        try Task.checkCancellation()
        return result
    }
}

extension ConversationPipeline {
    /// An edited draft invalidates the previous result and its shareable audio,
    /// while preserving the original in history and leaving other tabs alone.
    func invalidateEditedMacText(_ draft: String) {
        guard !isBusy, !textFields.displayedTranslation.isEmpty || textFields.error != nil,
              textFields.sourceText.trimmingCharacters(in: .whitespacesAndNewlines) !=
                draft.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        clearFields(in: .text)
    }
}
#endif

#if os(iOS)
struct AdditionalTranslationOptions<Content: View>: View {
    @State private var expanded = false
    let activeTwoWay: Bool
    let activeSpeech: Bool
    let activeQuality: Bool
    let activeTone: TranslationTone?
    @ViewBuilder let content: () -> Content

    init(activeTwoWay: Bool = false, activeSpeech: Bool = false, activeQuality: Bool = false, activeTone: TranslationTone? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.activeTwoWay = activeTwoWay
        self.activeSpeech = activeSpeech
        self.activeQuality = activeQuality
        self.activeTone = activeTone
        self.content = content
    }

    private var activeNames: [String] {
        var names: [String] = []
        if activeTwoWay { names.append(L10n.text("Перевод в обе стороны")) }
        if activeSpeech { names.append(L10n.text("Автоматически озвучивать")) }
        if activeQuality { names.append(L10n.text("Более точный перевод")) }
        if let activeTone { names.append(L10n.text("Стиль перевода") + " · " + activeTone.label) }
        return names
    }

    private var disclosureValue: String {
        if expanded { return L10n.text("Развёрнуто") }
        let base = L10n.text("Свёрнуто")
        guard !activeNames.isEmpty else { return base }
        return base + " · " + L10n.text("Включено: \(activeNames.joined(separator: ", "))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack {
                    Text(L10n.text("Дополнительно")).fixedSize(horizontal:false,vertical:true).layoutPriority(1)
                    Spacer(minLength: 8)
                    if !expanded {
                        HStack(spacing: 6) {
                            if activeTwoWay { Image(systemName: "arrow.left.arrow.right") }
                            if activeSpeech { Image(systemName: "speaker.wave.2") }
                            if activeQuality { Image(systemName: "checkmark.seal") }
                            if activeTone != nil { Image(systemName: "textformat") }
                        }
                        .font(.caption)
                        .foregroundStyle(KatTheme.accent)
                        .accessibilityHidden(true)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .font(AppPlatform.settingsRowFont)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(disclosureValue)
            .accessibilityIdentifier("translation.additional")
            if expanded { content() }
        }
    }
}
#endif
private enum TranslatorInput: String, CaseIterable { case voice, text, camera }
private enum ReadingField { case voiceOriginal, voiceTranslation, textOriginal, textTranslation
    #if os(macOS)
    case imageTranslation
    #endif
    var original: Bool { self == .voiceOriginal || self == .textOriginal }
}
struct ConversationView: View {
    @ObservedObject private var account = ChatAccount.shared
    @ObservedObject private var planRouter = ChatAccount.shared.router
    @ObservedObject var model: AppModel
    @ObservedObject var session: ConversationPipeline
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var packages: PackageDownloadCoordinator
    @ObservedObject var history: HistoryModel
    #if os(macOS)
    @ObservedObject private var imageModel: CameraModel
    @ObservedObject private var imageTranslation: ImageTranslationSession
    @ObservedObject private var integration: MacIntegration
    @ObservedObject private var macTextInbox = MacTextIntentInbox.shared
    @State private var macTextConfirmation: UUID?
    @State private var showMacTextConfirmation = false
    #endif
    @AppStorage("recordingMode") private var recordingMode: RecordingMode = .toggle
    @AppStorage("automaticSpeechVoice") private var automaticSpeechVoice = true
    @AppStorage("automaticSpeechText") private var automaticSpeechText = false
    #if os(iOS)
    @AppStorage(TranslationTone.preferenceKey) private var translationTone = TranslationTone.natural
    #endif
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false
    @State private var input: TranslatorInput = .voice
    @State private var previousInput: TranslatorInput = .voice
    @State private var settingsPage: SettingsPage?
    @State private var modelsFocus: PackageShortcut?
    @State private var showHistory = false
    @State private var showAudioImporter = false
    @State private var audioImportRetry: AudioFileDirectionRetry?
    @State private var showSettings = false
    @State private var showMetrics = false
    @State private var typedText = ""
    @State private var identifiedSource: SpeechLanguage?
    @State private var desktopEditorHeight: CGFloat = 340
    #if os(iOS)
    @State private var editingText = false
    #else
    @FocusState private var editingText: Bool
    #endif
    @State private var speakingField: String?
    @State private var showReport = false
    @State private var originalExpanded = AppPlatform.expandOriginal
    @State private var voiceResultRevealed = false
    @State private var voiceHeaderHeight: CGFloat = 220
    @State private var voiceReadingScroll = VoiceReadingScrollPresentation()
    @State private var voiceLanguageCaptionsHidden = false
    @State private var readingField: ReadingField?
    init(model: AppModel) {
        self.model = model; session = model.session; recorder = model.recorder; packages = model.packages; history = model.history
        #if os(macOS)
        imageModel = model.camera; imageTranslation = model.camera.translation; integration = model.integration
        #endif
    }
    private let accent = KatTheme.accent
    @ObservedObject private var directionRequest = LanguageDirectionRequest.shared
    @ObservedObject private var latestSpeechRequest = LatestTranslationSpeechRequest.shared
    #if os(iOS)
    @ObservedObject private var inbox = TranslationInbox.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var importID: UUID?
    @State private var activationRevision = 0
    @State private var incomingTextConfirmation: UUID?
    @State private var showIncomingTextConfirmation = false


    private var deliverableID: UUID? {
        guard scenePhase == .active, model.acceptsExternalInput, !model.showLanguageSetup,
              !speechBusy, !showAudioImporter, !model.isShuttingDown else { return nil }
        return inbox.pending?.id
    }

    private var directionSwapReady: Bool {
        directionRequest.pending && scenePhase == .active && model.acceptsExternalInput &&
            !model.showLanguageSetup && !speechBusy && !showAudioImporter && !model.isShuttingDown &&
            !model.usingCamera && input != .camera && inbox.pending == nil && incomingTextConfirmation == nil
    }

    private var latestSpeechDeliverableID: UUID? {
        guard scenePhase == .active, model.acceptsExternalInput, !model.showLanguageSetup,
              !speechBusy, !showAudioImporter, !model.isShuttingDown, !model.usingCamera,
              input != .camera, inbox.pending == nil, incomingTextConfirmation == nil,
              !directionRequest.pending, !showSettings, !showHistory, !showReport else { return nil }
        return latestSpeechRequest.pending
    }

    private func routeIncoming(_ id: UUID?) {
        // Keep the confirmation tied to its exact request. A newer intent will
        // be routed when this prompt closes, not approved by the earlier prompt.
        guard incomingTextConfirmation == nil, let id, let item = inbox.pending, item.id == id else { return }
        editingText = false
        readingField = nil
        showSettings = false
        showHistory = false
        showReport = false
        showMetrics = false
        model.showTextAfterSetup = false
        importID = id
        activationRevision &+= 1
        switch item.content {
        case .screen: input = .camera
        case .recording: input = .voice
        case .text: input = .text
        }
    }

    private func acceptIncoming(_ id: UUID) async {
        guard deliverableID == id else { return }
        if model.usingCamera { await model.closeCamera() }
        // Keep ownership in the inbox across interruptions and camera teardown.
        guard !Task.isCancelled, deliverableID == id, let item = inbox.pending else { return }
        switch item.content {
        case .screen(let image):
            guard input == .camera, inbox.take(id) != nil else { return }
            model.camera.stageScreen(image)
            await model.openCamera()
        case .recording(let recording):
            guard input == .voice, inbox.take(id) != nil else { return }
            model.camera.discardScreen()
            await model.importSharedRecording(recording)
        case .text(let text):
            guard input == .text else { return }
            if text != typedText && (!typedText.isEmpty || !session.textFields.displayedTranslation.isEmpty) {
                incomingTextConfirmation = id
                showIncomingTextConfirmation = true
                return
            }
            await acceptIncomingText(id)
        }
    }

    private func acceptIncomingText(_ id: UUID) async {
        guard deliverableID == id, input == .text, let item = inbox.pending,
              item.id == id, case .text(let text) = item.content, inbox.take(id) != nil else { return }
        if typedText != text {
            session.clearFields(in: .text)
            typedText = text
            model.textLanguageChoice = nil
            model.message = nil
            speakingField = nil
        }
        // Do not infer consent to send text or start speech. The normal Text
        // action remains the sole explicit translation request.
        await model.synchronizeRecognition()
    }

    #if targetEnvironment(simulator) && KAT_TEXT_INTENT_TEST
    private func submitFixtureText(_ text: String) {
        Task {
            var intent = OpenKatText()
            intent.text = text
            do { _ = try await intent.perform() }
            catch { model.message = error.localizedDescription }
        }
    }
    #endif

    private func finishIncomingText(replace: Bool) async {
        let id = incomingTextConfirmation
        incomingTextConfirmation = nil
        showIncomingTextConfirmation = false
        if let id {
            if replace, deliverableID == id { await acceptIncomingText(id) }
            else if !replace { _ = inbox.take(id) }
        }
        if let next = deliverableID, next != id { routeIncoming(next) }
    }
    #endif

    #if os(macOS)
    private var macIntentWorkspaceReady: Bool {
        model.acceptsExternalInput && !model.isShuttingDown && !model.showLanguageSetup &&
            !configurationBusy && !model.externalOperation && !showAudioImporter &&
            !showSettings && !showHistory && !showReport && readingField == nil
    }
    private var macTextDeliverableID: UUID? {
        macIntentWorkspaceReady ? macTextInbox.pending?.id : nil
    }
    private var directionSwapReady: Bool {
        directionRequest.pending && macIntentWorkspaceReady && input != .camera &&
            macTextInbox.pending == nil && macTextConfirmation == nil
    }
    private var latestSpeechDeliverableID: UUID? {
        guard macIntentWorkspaceReady, input != .camera, macTextInbox.pending == nil,
              macTextConfirmation == nil, !directionRequest.pending else { return nil }
        return latestSpeechRequest.pending
    }

    private func routeMacTextIntent(_ id: UUID?) {
        guard macTextConfirmation == nil, let id, let item = macTextInbox.pending,
              item.id == id, macTextDeliverableID == id else { return }
        if item.needsReplacement(draft: typedText, translation: session.textFields.displayedTranslation) {
            macTextConfirmation = id
            showMacTextConfirmation = true
        } else {
            acceptMacTextIntent(id)
        }
    }

    private func acceptMacTextIntent(_ id: UUID) {
        guard macTextDeliverableID == id, let item = macTextInbox.take(id) else { return }
        readingField = nil
        editingText = false
        input = .text
        if typedText != item.text {
            session.clearFields(in: .text)
            typedText = item.text
            model.textLanguageChoice = nil
            model.message = nil
            speakingField = nil
        }
        // The text is only a draft. Translate must still be pressed by the user.
    }

    private func finishMacTextIntent(replace: Bool) {
        let id = macTextConfirmation
        macTextConfirmation = nil
        showMacTextConfirmation = false
        if let id {
            if replace, macTextDeliverableID == id { acceptMacTextIntent(id) }
            else if !replace { _ = macTextInbox.take(id) }
        }
        if let next = macTextDeliverableID, next != id { routeMacTextIntent(next) }
    }
    #endif

    private func applyRequestedDirectionSwap() {
        guard directionSwapReady, directionRequest.consume() else { return }
        var selection = model.languages
        let offersTwoWay = model.offersTwoWay(selection, mode: input == .voice ? .voice : .text)
        selection.reverse()
        if offersTwoWay { selection.twoWay = false }
        // Exactly the same direction choice as the arrows in LanguagePairPicker.
        model.languages = selection
    }

    private func routeLatestSpeech() {
        guard let id = latestSpeechDeliverableID else { return }
        guard let mode = session.latestCompletedTranslationMode else {
            if latestSpeechRequest.consume(id) {
                model.message = L10n.text("В текущем сеансе нет готового перевода для озвучивания.")
            }
            return
        }
        let desired: TranslatorInput = mode == .voice ? .voice : .text
        if input != desired {
            input = desired
            return
        }
        guard model.inputMode == mode else { return }
        Task { @MainActor in
            // Let the selected workspace finish its own mode transition first.
            await Task.yield()
            guard latestSpeechDeliverableID == id, model.inputMode == mode,
                  session.latestCompletedTranslationMode == mode else { return }
            let result = session.fields(for: mode)
            guard let language = result.resolvedTarget, latestSpeechRequest.consume(id) else { return }
            guard packages.canSpeak(language) else {
                model.message = L10n.text("Скачайте голос для этого языка в настройках. Текстовый перевод доступен.")
                return
            }
            if mode == .text { speakingField = "target" }
            await model.readText(result.translatedText, language: language, isTranslation: true, mode: mode)
            if mode == .text { speakingField = nil }
        }
    }

    private var cameraActivationID: String {
        #if os(macOS)
        input.rawValue + "-" + String(model.screenImageRequestID) + "-" + String(integration.textRequestID)
        #else
        input.rawValue + String(activationRevision)
        #endif
    }
    private var externalTextBusy: Bool {
        #if os(macOS)
        integration.working
        #else
        false
        #endif
    }
    private var speechBusy: Bool { externalTextBusy || session.isBusy || recorder.isRecording || recorder.starting || model.preparingRecording || model.importingAudio || model.finishing || model.changingTranslation }
    private var busy: Bool { speechBusy || model.usingCamera }
    private var configurationBusy: Bool {
        #if os(macOS)
        // The Image tab stays open while idle. Lock configuration only during work.
        speechBusy || imageModel.opening || imageModel.recognizing || imageTranslation.working
        #else
        busy
        #endif
    }
    // Model preparation is shared by Voice/Text and may continue while navigating.
    // Only an active recording/translation or a model change locks the mode picker.
    private var desktopModeSwitchDisabled: Bool {
        externalTextBusy || recorder.isRecording || recorder.starting || model.preparingRecording || model.importingAudio || model.finishing || model.changingTranslation || (session.isBusy && session.isReady && !session.isPreparingRecognition)
    }
    private var showInlineTranslationProgress: Bool {
        session.usesPartialTranslationPresentation && ((input == .text && session.activeMode == .text) || (input == .voice && session.activeMode == .voice))
    }
    private var showWizard: Bool {
        !showInlineTranslationProgress && session.isReady && !session.isPreparingRecognition && (externalTextBusy || session.isBusy || model.finishing || model.importingAudio) && (!session.isSpeaking || session.isWaitingForSpeech) && (!recorder.isRecording || model.finishing) && !recorder.starting && !model.preparingRecording
    }
    private var showProcessingOverlay: Bool {
        input != .camera && session.activeMode != .quick && showWizard && !session.isSpeaking
    }
    private var preparingModels: Bool {
        !packages.restored || (!session.isReady && busy && !model.preparingRecording && !(input == .text && planRouter.enabled))
    }
    #if targetEnvironment(simulator) && KAT_VOICE_SCROLL_FIXTURE
    // Synthetic UI test only: keep speech recognition and models out of frame pacing checks.
    private static let voiceScrollFixture: ConversationFields = {
        var value = ConversationFields()
        value.sourceText = (1...14).map { "Original paragraph \($0). A walk through the city and a visit to the museum." }.joined(separator: "\n\n") + "\nORIGINAL-END"
        value.translatedText = (1...14).map { "Translated paragraph \($0). The museum opens in the morning and the library closes in the evening." }.joined(separator: "\n\n") + "\nTRANSLATION-END"
        value.resolvedSource = .english
        value.resolvedTarget = .english
        return value
    }()
    #endif
    private var fields: ConversationFields {
        #if targetEnvironment(simulator) && KAT_VOICE_SCROLL_FIXTURE
        if input == .voice && ProcessInfo.processInfo.environment["KAT_VOICE_SCROLL_FIXTURE"] == "1" {
            return Self.voiceScrollFixture
        }
        #endif
        return session.fields(for: input == .text ? .text : .voice)
    }
    private var textTarget: SpeechLanguage? {
        textSource.flatMap { model.languages.pair?.other(than: $0) } ?? model.languages.runtimeTarget
    }
    private var textSource: SpeechLanguage? {
        model.languages.pair != nil || model.languages.automaticActive(in: .text) ? identifiedSource : model.languages.runtimeSource
    }
    #if os(iOS)
    private struct DraftRequest: Equatable, Sendable {
        let text: String
        let languages: LanguageSelection

        // Stay off the UI actor even on the first fastText model load.
        nonisolated func detect() async throws -> SpeechLanguage? {
            try await Task.sleep(for: .milliseconds(140))
            try Task.checkCancellation()
            if let pair = languages.pair { return pair.detect(text) }
            return TextLanguageDetection.detect(text)
        }
    }
    private var draftRequest: DraftRequest? {
        guard !typedText.isEmpty, model.languages.pair != nil || model.languages.automaticActive(in: .text) else { return nil }
        return DraftRequest(text: typedText, languages: model.languages)
    }
    #elseif os(macOS)
    private var draftRequest: MacDraftLanguageRequest? {
        MacDraftLanguageRequest(typedText, languages: model.languages)
    }
    #else
    private func identifyDraft() {
        if let pair = model.languages.pair { identifiedSource = pair.detect(typedText) }
        else if model.languages.automaticActive(in: .text) { identifiedSource = TextLanguageDetection.detect(typedText) }
        else { identifiedSource = nil }
    }
    #endif
    private var status: String {
        if model.importingAudio && !session.isBusy { return L10n.text("Читаю аудиофайл…") }
        if model.finishing && recorder.isRecording { return L10n.text("Завершаю запись…") }
        if model.preparingRecording { return L10n.text("Включаю микрофон…") }
        if recorder.isRecording { return recorder.isPaused ? L10n.text("Запись на паузе") : L10n.text("Слушаю…") }
        if recorder.starting { return L10n.text("Включаю микрофон…") }
        if session.isSpeechPaused { return L10n.text("Озвучка на паузе") }
        if !session.stage.isEmpty { return session.stage }
        return session.isReady ? L10n.text("Готов к переводу") : L10n.text("Подготовим перевод")
    }
    private var preparingOnScreen: Bool { input != .camera && preparingModels && !showProcessingOverlay }

    var body: some View {
        conversation
            .allowsHitTesting(!preparingOnScreen)
            .accessibilityHidden(preparingOnScreen)
            .overlay {
                if preparingOnScreen {
                    GeometryReader { area in
                        ScrollView {
                            ModelPreparationView(checking: !packages.restored,
                                status: !packages.restored ? L10n.text("Проверяю модели…") : status,
                                canCancel: session.isBusy || model.importingAudio || externalTextBusy,
                                cancel: model.cancel, availableSize: area.size)
                                .frame(maxWidth: .infinity, minHeight: area.size.height)
                        }
                        .scrollContentBackground(.hidden)
                        .background(Color.black.ignoresSafeArea())
                        .environment(\.locale, L10n.locale).preferredColorScheme(.dark)
                    }.transition(.opacity)
                }
            }
    }

    private var conversation: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if os(macOS)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        desktopOptions().fixedSize()
                        Spacer(minLength: 0)
                        desktopModePicker
                        Spacer(minLength: 0)
                        desktopOptions().fixedSize().hidden().accessibilityHidden(true)
                    }
                    VStack(spacing: 10) {
                        desktopModePicker
                        desktopOptions(horizontal: true)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12)
                if let message = integration.message {
                    VStack(alignment: .leading, spacing: 8) {
                        if message == L10n.text("Сначала скачайте модель перевода в разделе «Модели».") {
                            PackageHintButton(text: message, shortcut: .translation, packages: packages, open: openModels)
                                .accessibilityIdentifier("integration.message")
                        } else { Text(message).foregroundStyle(.orange).textSelection(.enabled).accessibilityIdentifier("integration.message") }
                        if let label = integration.selectionAccessLabel {
                            HStack {
                                Button(label, action: integration.requestAccessibility)
                                    .accessibilityIdentifier("integration.selection.requestApp")
                                Button(L10n.text("Быстрый перевод"), action: integration.openQuickInput)
                                    .accessibilityIdentifier("integration.selection.quickInput")
                            }
                        }
                        if integration.needsScreenCapture { Button(L10n.text("Разрешить запись экрана…"), action: integration.requestScreenCapture) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                }
                #else
                Picker(L10n.text("Способ перевода"), selection: $input) {
                    Text(L10n.text("Голос")).tag(TranslatorInput.voice)
                    Text(L10n.text("Текст")).tag(TranslatorInput.text)
                    Text(AppPlatform.imageModeTitle).tag(TranslatorInput.camera)
                }.pickerStyle(.segmented).katModePicker().disabled(desktopModeSwitchDisabled).padding(.horizontal, 20).padding(.vertical, 10)
                #if targetEnvironment(simulator) && KAT_TEXT_INTENT_TEST
                if ProcessInfo.processInfo.environment["KAT_TEXT_INTENT_TEST"] == "1" {
                    HStack {
                        Button("Fixture one") { submitFixtureText("Good morning") }.accessibilityIdentifier("fixture.text.one")
                        Button("Fixture two") { submitFixtureText("Second message") }.accessibilityIdentifier("fixture.text.two")
                        Button("Fixture empty") { submitFixtureText("  ") }.accessibilityIdentifier("fixture.text.empty")
                    }
                } else if ProcessInfo.processInfo.environment["KAT_DIRECTION_INTENT_TEST"] == "1" {
                    Button("Fixture swap") {
                        Task { _ = try? await ReverseKatDirection().perform() }
                    }.accessibilityIdentifier("fixture.direction.swap")
                } else if ProcessInfo.processInfo.environment["KAT_SPEECH_INTENT_TEST"] == "1" {
                    Button("Fixture speak") {
                        Task { _ = try? await SpeakLatestKatTranslation().perform() }
                    }.accessibilityIdentifier("fixture.speech.latest")
                }
                #endif
                #endif
                ChatPlanSwitch(voice: input == .voice)
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 20).padding(.bottom, 6)
                    .disabled(configurationBusy)
                if showTechnicalInfo {
                    Text(L10n.text("Модель: ") + ((input == .voice ? model.onlineVoice : planRouter.enabled) ? "ChatGPT" : model.pairTranslation.title))
                        .font(AppPlatform.secondaryFont).foregroundStyle(.secondary).accessibilityIdentifier("model.current")
                }
                if showInlineTranslationProgress {
                    HStack(spacing: 16) {
                        if let progress = session.translationProgress {
                            TranslationProgressPanel(progress: progress)
                        } else {
                            ProgressView().controlSize(.small)
                            Text(status).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                            Spacer()
                        }
                        Button(L10n.text("Отмена"), action: model.cancel)
                            .accessibilityIdentifier("translation.inline.cancel")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                }
                if input == .camera {
                    #if os(macOS)
                    CameraView(app: model, expandTranslation: { readingField = .imageTranslation }, openModels: openModels).withClose { input = previousInput }
                    #else
                    Color.black
                    #endif
                } else if preparingModels {
                    Color.black
                } else {
                if input == .voice { voiceWorkspace }
                else { translationScrollContent }
                }
                #if os(iOS)
                // While processing, keep the short Cancel action reachable. At
                // accessibility sizes the idle footer belongs to the scroll view:
                // a multiline model preparation card otherwise consumes the workspace.
                if textSize.isAccessibilitySize && busy { textFooter }
                #endif
            }.background(KatTheme.background)
                .environment(\.locale, L10n.locale)
                #if os(iOS)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !textSize.isAccessibilitySize { textFooter }
                }
                #endif
                .navigationTitle("Kat translator").katInlineTitle()
                .toolbar {
                    if showTechnicalInfo {
                        Button { showReport = true } label: { Image(systemName: "chart.bar.xaxis").katToolbarIcon() }
                            .accessibilityLabel(L10n.text("Отчёт и измерения"))
                            .accessibilityIdentifier("toolbar.diagnostics")
                    }
                    Button { showHistory = true } label: { Image(systemName: "clock").katToolbarIcon() }.accessibilityLabel(L10n.text("История переводов")).accessibilityIdentifier("toolbar.history").disabled(speechBusy)
                    Button { settingsPage = nil; modelsFocus = nil; showSettings = true } label: { Image(systemName: "gearshape").katToolbarIcon() }.accessibilityLabel(L10n.text("Настройки")).accessibilityIdentifier("settings.open").disabled(configurationBusy)
                }
                .onChange(of: planRouter.access) { _, _ in
                    Task { await model.translationAccessChanged() }
                }
                .onChange(of: model.voiceIssueShortcut) { before, after in
                    guard case .recognition = before, after == nil, input == .voice else { return }
                    Task { await model.translationAccessChanged() }
                }
                #if os(iOS)
                .onChange(of: model.needsPairTranslation) { missing, needed in
                    guard missing, !needed, !model.onlineVoice else { return }
                    Task {
                        if input == .camera {
                            guard !planRouter.enabled, !model.camera.active, !model.camera.opening else { return }
                            await model.applyAutoTranslation()
                            guard input == .camera, !planRouter.enabled, AppPlatform.isActive else { return }
                            await model.openCamera()
                        } else {
                            await model.translationAccessChanged()
                        }
                    }
                }
                #endif
                .onChange(of: input) { old, new in
                    if new == .camera { previousInput = old }
                    model.selectInputMode(new == .camera ? nil : (new == .voice ? .voice : .text))
                }
                .onChange(of: directionSwapReady, initial: true) { _, ready in
                    if ready { applyRequestedDirectionSwap() }
                }
                .onChange(of: latestSpeechDeliverableID, initial: true) { _, _ in routeLatestSpeech() }
                .onChange(of: input) { _, _ in routeLatestSpeech() }
                .onChange(of: model.inputMode) { _, _ in routeLatestSpeech() }
                #if os(iOS)
                .onChange(of: deliverableID, initial: true) { _, id in routeIncoming(id) }
                .alert(L10n.text("Заменить текущий текст?"), isPresented: $showIncomingTextConfirmation) {
                    Button(L10n.text("Отмена"), role: .cancel) { Task { await finishIncomingText(replace: false) } }
                    Button(L10n.text("Заменить")) { Task { await finishIncomingText(replace: true) } }
                } message: {
                    Text(L10n.text("В Kat уже есть текст. Открыть переданный из «Команд» вместо него?"))
                }
                .onChange(of: inbox.error) { _, message in
                    if let message { model.message = message }
                }
                .onReceive(ConversationRequest.shared.$pending.compactMap { $0 }) { request in
                    // Defer consumption until @Published has committed its new value.
                    Task { @MainActor in
                        guard ConversationRequest.shared.consume(request), !speechBusy, !showAudioImporter else { return }
                        editingText = false
                        readingField = nil
                        showSettings = false
                        showHistory = false
                        showReport = false
                        showMetrics = false
                        model.showTextAfterSetup = false
                        previousInput = .voice
                        input = .voice
                        model.openConversation()
                        if !model.usingCamera && !model.showLanguageSetup {
                            await model.synchronizeRecognition()
                            await model.loadAutomaticallyIfNeeded()
                        }
                    }
                }
                .katFullScreenCover(isPresented: Binding(get: { input == .camera }, set: {
                    if !$0 && input == .camera { input = previousInput }
                }), onDismiss: {
                    // A full-screen presentation can suspend the underlying view's
                    // task. Resume teardown once the view is visible again.
                    if input != .camera && model.usingCamera { activationRevision &+= 1 }
                }) {
                    CameraView(app: model).withClose { input = previousInput }.equatable()
                }
                #endif
                .task(id: cameraActivationID) {
                    model.selectInputMode(input == .camera ? nil : (input == .voice ? .voice : .text))
                    #if os(macOS)
                    if integration.working {
                        if input == .text { await model.synchronizeRecognition(); integration.activateRequestedText() }
                        return
                    }
                    if model.importingScreenImage {
                        if input == .camera { model.activateRequestedScreenImage() }
                        return
                    }
                    #else
                    if let id = importID, inbox.pending?.id == id {
                        await acceptIncoming(id)
                        return
                    }
                    #endif
                    if input == .camera { await model.openCamera() }
                    else {
                        await model.closeCamera(resumingConversation: true)
                        guard !Task.isCancelled else { return }
                        await model.synchronizeRecognition()
                        await model.loadAutomaticallyIfNeeded()
                    }
                }
                .sheet(isPresented: $showReport) {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                ResourceDiagnosticsView()
                                #if os(macOS)
                                DiagnosticsCard(L10n.text("Измерения")) { measurementValues }
                                #else
                                Divider(); metrics
                                #endif
                            }.frame(maxWidth: 900, alignment: .leading).padding(20).frame(maxWidth: .infinity)
                        }.katDesktopPanelSurface().katPanelTypography()
                            .navigationTitle(L10n.text("Диагностика"))
                            .katDoneToolbar { showReport = false }
                    }.katSheetClose(identifier: "diagnostics.close") { showReport = false }
                }
                .sheet(isPresented: $showSettings, onDismiss: {
                    Task { await model.history.refresh(); await resumeImageAfterConfiguration() }
                }) { SettingsView(model: model, initialPage: settingsPage, focus: modelsFocus) }
                .sheet(isPresented: $showHistory) { HistoryView(history: history) }
                .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                    let retry = audioImportRetry
                    audioImportRetry = nil
                    switch result {
                    case .success(let urls):
                        if let url = urls.first { Task { await model.importAudioFile(url, retry: retry) } }
                    case .failure(let error):
                        if (error as NSError).code != NSUserCancelledError { model.message = AudioFileImportError.unreadable.localizedDescription }
                    }
                }
                .katFullScreenCover(isPresented: $model.showLanguageSetup, onDismiss: {
                    if model.showTextAfterSetup {
                        model.showTextAfterSetup = false
                        input = .text
                        model.selectInputMode(.text)
                    }
                    Task { await model.resumeAutomaticPreparation() }
                }) { LanguageSetupView(model: model) }
                .onChange(of: packages.downloadingAll) { _, downloading in
                    if !downloading { Task { await model.resumeAutomaticPreparation() } }
                }
                .onChange(of: model.pairTranslationReady) { before, after in
                    guard !before, after, input != .camera else { return }
                    Task { await model.resumeAutomaticPreparation() }
                }
                .onOpenURL { url in
                    if url.scheme == "kattranslator", url.host == "downloads" {
                        #if os(iOS)
                        guard input != .camera else { return }
                        #endif
                        modelsFocus = nil; settingsPage = .downloads; showSettings = true
                    }
                }
        }.preferredColorScheme(.dark).tint(accent).katDesktopControls()
        .onChange(of: typedText) { _, text in
            if model.textLanguageChoice != text { model.textLanguageChoice = nil }
            #if os(iOS)
            identifiedSource = nil
            // The previous translation, its speech and its share actions no
            // longer describe the draft. Keep the Voice tab and history intact.
            if !session.isBusy, !session.textFields.displayedTranslation.isEmpty,
               text != session.textFields.sourceText {
                session.clearFields(in: .text)
            }
            #elseif os(macOS)
            identifiedSource = nil
            session.invalidateEditedMacText(text)
            #else
            identifyDraft()
            #endif
        }
        #if os(iOS) || os(macOS)
        .onChange(of: model.languages) { _, _ in identifiedSource = nil }
        #if os(iOS)
        // The pair is shared with Voice. Recheck on return to Text and
        // after any pending model preparation, without cancelling a turn.
        .onChange(of: input == .text && !session.isBusy ? model.languages : nil) { _, selection in
            guard let selection else { return }
            let result = session.textFields
            if !result.displayedTranslation.isEmpty,
               !selection.matchesTextResult(source: result.resolvedSource, target: result.resolvedTarget) {
                session.clearFields(in: .text)
            }
        }
        #endif
        .task(id: draftRequest) { [request = draftRequest] in
            guard let request, let language = try? await request.detect(),
                  !Task.isCancelled, request == draftRequest, identifiedSource == nil else { return }
            identifiedSource = language
        }
        #else
        .onChange(of: model.languages) { _, _ in identifyDraft() }
        #endif
        .disabled(showProcessingOverlay)
        .accessibilityHidden(showProcessingOverlay)
        .overlay {
            if showProcessingOverlay {
                ProcessingOverlay(status: status, progress: session.translationProgress, cancel: model.cancel)
            }
        }
        #if os(macOS)
        .disabled(model.externalOperation && !integration.working)
        .onChange(of: macTextDeliverableID, initial: true) { _, id in routeMacTextIntent(id) }
        .alert(L10n.text("Заменить текущий текст?"), isPresented: $showMacTextConfirmation) {
            Button(L10n.text("Отмена"), role: .cancel) { finishMacTextIntent(replace: false) }
            Button(L10n.text("Заменить")) { finishMacTextIntent(replace: true) }
        } message: {
            Text(L10n.text("В Kat уже есть текст. Открыть переданный из «Команд» вместо него?"))
        }
        .onChange(of: integration.textRequestID, initial: true) { _, value in
            if value > 0 && integration.working {
                typedText = integration.text; input = .text; readingField = nil; editingText = false
                showSettings = false; showHistory = false; showReport = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            integration.refreshPermissions()
        }
        .onChange(of: model.screenImageRequestID, initial: true) { _, value in
            if value > 0 && model.importingScreenImage && input != .camera {
                input = .camera
            }
        }
        #endif
        .onChange(of: showProcessingOverlay) { _, visible in
            if visible { editingText = false }
        }
        .onChange(of: showInlineTranslationProgress) { _, visible in
            if visible { editingText = false }
        }
        .katTextReader(isPresented: Binding(get: { readingField != nil }, set: { if !$0 { readingField = nil } })) {
            TextReadingView(text: readingText, original: readingField?.original == true) { readingField = nil }
        }
        #if os(macOS)
        .onGeometryChange(for: CGFloat.self) { max(300, $0.size.height - 390) } action: { desktopEditorHeight = $0 }
        #endif
    }
    /// A package hint leads to its card in Models; configuration stays locked while work is running.
    private func openModels(_ shortcut: PackageShortcut) {
        guard !configurationBusy else { return }
        modelsFocus = shortcut; settingsPage = .models; showSettings = true
    }
    private var shownIssue: String? { input == .voice ? model.voiceLanguageIssue : (planRouter.enabled ? nil : model.languageIssue) }
    private var targetVoiceMissing: Bool {
        let target = model.languages.runtimeTarget ?? .english
        return target.hasVoice && !packages.canSpeak(target)
    }
    private func resumeImageAfterConfiguration() async {
        #if os(macOS)
        // Selecting/removing a model closes its Image runtime. Rebind the current
        // selection without clearing the visible image or loading it eagerly.
        if input == .camera { await model.openCamera() }
        #endif
        if input != .camera {
            await model.synchronizeRecognition()
            await model.loadAutomaticallyIfNeeded()
        }
    }
    private var automaticSpeechAvailable: Bool {
        #if targetEnvironment(simulator) && KAT_TYPOGRAPHY_TEST
        // A disposable rendering-only fixture: show the row without installing a
        // voice or starting any audio, rather than skipping it in the layout test.
        if ProcessInfo.processInfo.environment["KAT_TYPOGRAPHY_TEST"] == "1" { return true }
        #endif
        return packages.canSpeak(model.languages.runtimeTarget ?? .english)
    }
    private var automaticSpeechControl: some View {
        Toggle(L10n.text("Автоматически озвучивать"), isOn: input == .voice ? $automaticSpeechVoice : $automaticSpeechText).font(AppPlatform.settingsRowFont)
            .disabled(busy || !automaticSpeechAvailable)
            .accessibilityIdentifier("language.automaticSpeech")
    }
    private var qualitySwitch: TranslationQualitySwitch {
        #if os(macOS)
        let desktop = true
        let mobileEligible = false
        #else
        let desktop = false
        let mobileEligible = DeviceProbe.accuracySwitchEligible
        #endif
        let target = model.languages.runtimeTarget
        let source = model.languages.automaticRequested ? nil : model.languages.runtimeSource
        func ready(_ choice: TranslationModel) -> Bool {
            guard packages.restored, packages.accepts(choice), let target else { return false }
            return packages.readyURL(for: choice, source: source, target: target) != nil
        }
        return TranslationQualitySwitch(desktop: desktop, mobileProbePassed: mobileEligible,
            indexSelected: packages.selectedTranslation == .index9B,
            indexReady: ready(.index9B), compactReady: ready(.voxNexus),
            online: planRouter.access == .online, busy: configurationBusy || model.isShuttingDown)
    }
    private var qualitySwitchControl: some View {
        Toggle(L10n.text("Более точный перевод"), isOn: Binding(
            get: { qualitySwitch.checked },
            set: { enabled in
                guard qualitySwitch.enabled, enabled != qualitySwitch.checked else { return }
                Task {
                    guard qualitySwitch.enabled else { return }
                    await model.selectTranslation(enabled ? .index9B : .voxNexus)
                    await resumeImageAfterConfiguration()
                }
            }))
            .font(AppPlatform.settingsRowFont)
            .disabled(!qualitySwitch.enabled)
            .accessibilityIdentifier("translation.highAccuracy")
    }
    #if os(macOS)
    @ViewBuilder private func desktopOptions(horizontal: Bool = false) -> some View {
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        layout {
            if input != .camera { automaticSpeechControl }
            let directionMode: TranslationInput = input == .camera ? .camera : (input == .voice ? .voice : .text)
            if (input != .camera || !imageModel.detectsForPrimary),
               model.offersTwoWay(model.languages, mode: directionMode) {
                Toggle(L10n.text("Перевод в обе стороны"), isOn: $model.languages.twoWay).font(AppPlatform.settingsRowFont)
                    .accessibilityIdentifier("language.twoWay")
                    .disabled(input == .camera ? (imageModel.opening || imageModel.recognizing || imageTranslation.working) : busy)
            }
            qualitySwitchControl
        }.toggleStyle(.checkbox).controlSize(.regular).font(AppPlatform.settingsRowFont)
    }
    @ViewBuilder private var desktopVoiceDownloads: some View {
        let missing = [model.languages.pair?.first, model.languages.runtimeTarget].compactMap { $0 }
            .filter { $0.hasVoice && !packages.canSpeak($0) }
        if !missing.isEmpty {
            HStack(spacing: 12) {
                ForEach(missing, id: \.rawValue) { language in
                    let name = TranslationLanguage.name(language.rawValue)
                    InlineDownload(packages: packages, files: packages.files(for: .voice(language)),
                        title: L10n.text("Скачать голос") + " · " + name,
                        id: "download.voice." + language.rawValue, progressTitle: name,
                        automaticRequired: (input == .voice ? automaticSpeechVoice : automaticSpeechText) &&
                            (model.languages.twoWay || language == model.languages.runtimeTarget)) {
                            packages.start(.voice(language))
                        }.frame(maxWidth: 340)
                }
            }.frame(maxWidth: .infinity)
        }
    }
    private var desktopModePicker: some View {
        HStack(spacing: 4) {
            ForEach(TranslatorInput.allCases, id: \.self) { value in
                Button { input = value } label: {
                    Text(value == .voice ? L10n.text("Голос") : value == .text ? L10n.text("Текст") : AppPlatform.imageModeTitle)
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 42)
                .foregroundStyle(input == value ? Color.black : Color.primary)
                .background(input == value ? KatTheme.accent : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(input == value ? .isSelected : [])
                    .accessibilityIdentifier("mode." + value.rawValue)
            }
        }.padding(4).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            .frame(width: 460).disabled(desktopModeSwitchDisabled)
    }
    #endif
    #if os(iOS)
    @ViewBuilder private var voiceDownloads: some View {
        if !model.onlineVoice && (model.needsPairTranslation || model.languageIssue != nil),
           let source = model.languages.runtimeSource, let target = model.languages.runtimeTarget {
            PairTranslationDownload(packages: packages, source: source, target: target) {
                model.showLanguageSetup = true
            }
        }
        if let shortcut = model.reverseRecognitionShortcut, shortcut != model.voiceIssueShortcut {
            PackageDownloadButton(packages: packages, shortcut: shortcut,
                title: L10n.text("Скачать распознавание речи") + " · " + TranslationLanguage.name(model.languages.targetID),
                id: "download.recognition.reverse")
        }
        if case .recognition(let kind) = model.voiceIssueShortcut, !packages.files(for: .recognition(kind)).isEmpty {
            PackageDownloadButton(packages: packages, shortcut: .recognition(kind),
                                  title: L10n.text("Скачать распознавание речи"), id: "download.recognition")
        } else if let issue = model.voiceLanguageIssue, model.voiceIssueShortcut != .translation {
            Text(issue).font(.caption).foregroundStyle(.orange)
        }
    }
    #endif

    #if os(iOS)
    // Keep required packages and active downloads visible. A translation
    // without automatic playback does not need two voice downloads up front.
    private var optionalTextVoices: Bool {
        guard input == .text, !automaticSpeechText else { return false }
        let reverse = model.languages.pair?.first
        let missingReverse = reverse.map { $0.hasVoice && !packages.canSpeak($0) } ?? false
        guard targetVoiceMissing || missingReverse else { return false }
        if let reverse, packages.downloadProgress(for: .voice(reverse)) != nil { return false }
        if let target = model.languages.runtimeTarget, packages.downloadProgress(for: .voice(target)) != nil { return false }
        return true
    }

    @ViewBuilder private var voicePackageButtons: some View {
        if let first = model.languages.pair?.first, first.hasVoice, !packages.canSpeak(first) {
            PackageDownloadButton(packages: packages, shortcut: .voice(first),
                title: L10n.text("Скачать голос") + " · " + TranslationLanguage.name(first.rawValue),
                id: "download.voice.reverse", automaticRequired: model.languages.twoWay && (input == .voice ? automaticSpeechVoice : automaticSpeechText))
        }
        if targetVoiceMissing, let target = model.languages.runtimeTarget {
            PackageDownloadButton(packages: packages, shortcut: .voice(target),
                title: L10n.text("Скачать голос") + " · " + TranslationLanguage.name(target.rawValue),
                id: "download.voice", automaticRequired: input == .voice ? automaticSpeechVoice : automaticSpeechText)
        }
    }
    #endif

    private var languageControls: some View {
        Group {
                    #if os(macOS)
                    LanguagePairPicker(selection: $model.languages, mode: input == .voice ? .voice : .text, model: packages.selectedTranslation, app: model, packages: packages, compact: true, showsDetails: false, detectedSource: input == .text ? textSource : nil, showsTwoWayToggle: false).disabled(busy)
                    #else
                    LanguagePairPicker(selection: $model.languages, mode: input == .voice ? .voice : .text, model: packages.selectedTranslation, app: model, packages: packages, compact: true, showsCaptions: input != .voice || !voiceLanguageCaptionsHidden, detectedSource: input == .text ? textSource : nil, showsTwoWayToggle: false).disabled(busy)
                    #endif
                    if !busy, input == .text, let pair = model.languages.pair, model.textLanguageChoice == typedText {
                        DirectionChoice(pair: pair) { language in
                            identifiedSource = language
                            Task { await model.translateText(typedText, forceSource: language) }
                        }
                    }
                    if !busy, input == .voice, let pair = session.directionRetry {
                        DirectionChoice(pair: pair) { language in
                            Task {
                                await session.retryDirection(language)
                                await model.history.refresh()
                                #if os(iOS)
                                await model.synchronizeRecognition()
                                #endif
                            }
                        }
                    }
                    if input == .text && planRouter.enabled && !account.signInRequired && !planRouter.needsRetry {
                        Text(planRouter.access.title + " · " + (planRouter.notice ?? "ChatGPT"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    #if os(iOS)
                    let optionalTextVoices = self.optionalTextVoices
                    if model.offersTwoWay(model.languages, mode: input == .voice ? .voice : .text)
                        || automaticSpeechAvailable || optionalTextVoices
                        || planRouter.access == .online || qualitySwitch.visible {
                        AdditionalTranslationOptions(
                            activeTwoWay: model.offersTwoWay(model.languages, mode: input == .voice ? .voice : .text) && model.languages.twoWay,
                            activeSpeech: automaticSpeechAvailable
                                && (input == .voice ? automaticSpeechVoice : automaticSpeechText),
                            activeQuality: qualitySwitch.visible && qualitySwitch.checked,
                            activeTone: planRouter.access == .online && translationTone != .natural ? translationTone : nil
                        ) {
                            if model.offersTwoWay(model.languages, mode: input == .voice ? .voice : .text) {
                                Toggle(L10n.text("Перевод в обе стороны"), isOn: $model.languages.twoWay)
                                    .font(AppPlatform.settingsRowFont)
                                    .disabled(busy)
                                    .accessibilityIdentifier("language.twoWay")
                            }
                            if automaticSpeechAvailable {
                                automaticSpeechControl
                            }
                            if optionalTextVoices { voicePackageButtons }
                            if qualitySwitch.visible { qualitySwitchControl }
                            if planRouter.access == .online {
                                TonePicker().disabled(busy)
                            }
                        }
                    }
                    if input == .voice {
                        voiceDownloads
                    } else if let issue = shownIssue {
                        Text(issue).font(.caption).foregroundStyle(.orange)
                    }
                    #else
                    if let issue = shownIssue {
                        if let shortcut = input == .voice ? model.voiceIssueShortcut : PackageShortcut.translation {
                            PackageHintButton(text: issue, shortcut: shortcut, packages: packages, open: openModels).font(.caption)
                        } else { Text(issue).font(.caption).foregroundStyle(.orange) }
                    }
                    if input == .voice, let shortcut = model.reverseRecognitionShortcut, shortcut != model.voiceIssueShortcut {
                        PackageHintButton(text: L10n.text("Скачать распознавание речи") + " · " + TranslationLanguage.name(model.languages.targetID),
                            shortcut: shortcut, packages: packages, open: openModels).font(.caption)
                    }
                    if input == .text && !showInlineTranslationProgress { textPrimaryButton.frame(maxWidth: .infinity) }
                    if input == .text && session.isBusy && !showProcessingOverlay && !showInlineTranslationProgress {
                        HStack(spacing: 12) {
                            if let progress = session.translationProgress { TranslationProgressPanel(progress: progress) }
                            else { Text(status).font(AppPlatform.panelCaption).foregroundStyle(.secondary) }
                        }
                    }
                    desktopVoiceDownloads
                    #endif
                    #if os(iOS)
                    if !optionalTextVoices { voicePackageButtons }
                    #endif
                    CancelDownloadBatchButton(model: model, packages: packages)
                    if !targetVoiceMissing && !packages.canSpeak(model.languages.runtimeTarget ?? .english) {
                        Text(L10n.text("Для этого языка пока доступен перевод без озвучки.")).font(.caption).foregroundStyle(.secondary)
                    }
        }
    }
    private var notices: some View {
        Group {
                    if fields.partialTranslation != nil {
                        Text(L10n.text("Перевод ещё не завершён")).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("translation.partial.notice")
                    }
                    // Wait for ASR to identify the spoken language. An unsupported utterance
                    // must not block recording the next one in a language Vox can translate.
                    if packages.routesByPair, input == .voice, model.languages.automaticRequested || model.languages.pair != nil,
                       !model.needsPairTranslation, !busy, fields.error != nil,
                       let source = fields.resolvedSource, let target = fields.resolvedTarget,
                       target == model.languages.runtimeTarget || target == model.languages.pair?.first,
                       packages.resolvedTranslation(source: source, target: target) == nil {
                        PairTranslationDownload(packages: packages, source: source, target: target) {
                            model.showLanguageSetup = true
                        }
                    }
                    // The language-control hint above already shows (and acts on) the same missing package.
                    if let message = model.message ?? fields.error, message != shownIssue {
                        Label(message, systemImage: "info.circle").font(.subheadline).foregroundStyle(.orange)
                    } else if input == .voice, recorder.isRecording, let hint = model.previewHint {
                        RecordingPreviewHintView(hint: hint, dismiss: model.dismissPreviewHint)
                            .onAppear { model.previewHintShown() }
                    }
                    if let notice = fields.speechNotice, notice != L10n.text("Скачайте голос в настройках, чтобы озвучить перевод.") {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                    }
                    if input == .text { reviewNotices }
                    if let warning = fields.archiveWarning { Text(warning).font(.caption).foregroundStyle(.orange) }
        }
    }
    @ViewBuilder private var reviewNotices: some View {
        if !fields.review.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(fields.review, id: \.rawValue) { item in
                    Label(item.message, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.orange)
                        .accessibilityIdentifier("translation.review." + item.rawValue)
                }
                if (input == .voice ? automaticSpeechVoice : automaticSpeechText),
                   let target = fields.resolvedTarget, packages.canSpeak(target) {
                    Text(L10n.text("Нажмите на динамик, чтобы прослушать.")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var showingVoicePreview: Bool { session.isRecordingPreview && session.activeMode == .voice }
    private var voiceResults: some View {
        Group {
                        if showingVoicePreview, !fields.translatedText.isEmpty {
                            Text(L10n.text("Предварительный перевод")).font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("recording.preview")
                        }
                        if !fields.displayedTranslation.isEmpty {
                            voiceTranslationCard.id("voice.result")
                        }
                        if !fields.sourceText.isEmpty || session.hasOriginalRecording {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 2) {
                                    Button { originalExpanded.toggle() } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: originalExpanded ? "chevron.down" : "chevron.right")
                                            Text(L10n.text("Оригинал") + (fields.resolvedSource.map { " · " + TranslationLanguage.shortCode($0.rawValue) } ?? ""))
                                                .lineLimit(1).minimumScaleFactor(0.85)
                                        }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                        .accessibilityLabel(originalExpanded ? L10n.text("Свернуть") : L10n.text("Показать полностью"))
                                        .accessibilityIdentifier("voice.original.disclosure")
                                    ExpandTextButton(enabled: !fields.sourceText.isEmpty, identifier: "voice.original.expand") { readingField = .voiceOriginal }
                                    if session.hasOriginalRecording && !(AppModel.desktopSegments && showingVoicePreview) {
                                        Button {
                                            if session.isPlayingOriginalRecording { session.cancel() }
                                            else {
                                                history.stopPlayback(); model.voicePreview.stop()
                                                Task { await session.playOriginalRecording() }
                                            }
                                        } label: {
                                            Image(systemName: session.isPlayingOriginalRecording ? "stop.fill" : "play.fill")
                                                .frame(width: 36, height: 44)
                                        }.disabled(speechBusy && !session.isPlayingOriginalRecording)
                                            .accessibilityLabel(session.isPlayingOriginalRecording ? L10n.text("Остановить запись оригинала") : L10n.text("Воспроизвести запись оригинала"))
                                            .accessibilityIdentifier("voice.original.playback")
                                    }
                                    CopyTextButton(text: fields.sourceText, title: L10n.text("Скопировать оригинал"), iconSize: 36)
                                        .accessibilityIdentifier("voice.copy.original")
                                    if session.hasOriginalRecording && !(AppModel.desktopSegments && showingVoicePreview) {
                                        VoiceAudioShareButton(session: session)
                                            .disabled(speechBusy && !session.isPlayingOriginalRecording)
                                            .accessibilityIdentifier("voice.original.shareAudio")
                                    }
                                    Button(action: clearFields) { Image(systemName: AppPlatform.clearSymbol).frame(width: AppPlatform.clearControlSize, height: AppPlatform.clearControlSize) }.katCloseControl()
                                        .accessibilityLabel(L10n.text("Очистить оригинал"))
                                        .accessibilityIdentifier("voice.original.clear")
                                }.katDesktopIconFont()
                                if originalExpanded {
                                    Text(fields.sourceText).font(AppPlatform.voiceTextFont).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .accessibilityIdentifier("voice.original.text")
                                }
                                TextCharacterCount(text: fields.sourceText, identifier: "voice.original.count")
                            }.padding(16).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                        }
        }
    }
    private var translationScrollContent: some View {
                ScrollViewReader { scroll in
                ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    languageControls
                    if input == .text {
                        #if os(iOS)
                        if #available(iOS 18.4, *), typedText.isEmpty, fields.displayedTranslation.isEmpty,
                           !editingText, !busy, inbox.pending == nil, !model.showLanguageSetup {
                            SystemTranslationOffer()
                        }
                        #endif
                        TextTranslationFields(session: session, input: $typedText, output: fields.displayedTranslation,
                            source: textSource,
                            target: fields.resolvedTarget ?? textTarget ?? .english,
                            busy: busy, canSpeakSource: textSource.map { packages.canSpeak($0) } ?? false, canSpeakTarget: packages.canSpeak(fields.resolvedTarget ?? textTarget ?? .english), speakingField: speakingField ?? (session.isSpeaking ? "target" : nil),
                            paused: session.isSpeechPaused, speed: session.playbackSpeed,
                            pauseResume: session.toggleSpeechPause, selectSpeed: session.setPlaybackSpeed,
                            editing: $editingText,
                            clearSource: clearFields,
                            clearTarget: clearTextTranslation,
                            speak: { text, language, field in
                                editingText = false; speakingField = field
                                Task { await model.readText(text, language: language, isTranslation: field == "target"); speakingField = nil }
                            }, stop: { model.cancel() },
                            expandSource: { editingText = false; readingField = .textOriginal },
                            expandTarget: { editingText = false; readingField = .textTranslation }, editorHeight: desktopEditorHeight,
                            timing: showTechnicalInfo ? fields.timing : nil,
                            provisional: fields.isProvisionalText,
                            submit: { if !busy { performTextPrimaryAction() } })
                    }
                    notices
                    if input == .voice { voiceResults }
                    #if os(iOS)
                    if textSize.isAccessibilitySize && !busy {
                        textFooter.padding(.horizontal, -20)
                    }
                    #endif

                }.padding(20)
                }.scrollDismissesKeyboard(.interactively)
                    #if os(iOS)
                    // Vox returns a completed result directly. Scroll once on the first
                    // visible text, including when a streaming engine emits a partial.
                    .onChange(of: !fields.displayedTranslation.isEmpty) { _, visible in
                        if input == .text && visible && !editingText {
                            scroll.scrollTo("text.result", anchor: .top)
                        }
                    }
                    #endif
                    .onChange(of: fields.translatedText) { _, text in
                        originalExpanded = AppPlatform.expandOriginal
                        if input == .voice, !text.isEmpty {
                            withAnimation { scroll.scrollTo("voice.result", anchor: .top) }
                        }
                    }
                    .onChange(of: fields.sourceText) { _, _ in originalExpanded = AppPlatform.expandOriginal }
                    .onChange(of: recorder.isRecording) { _, recording in if recording { originalExpanded = AppPlatform.expandOriginal } }
                    .onChange(of: input) { _, _ in originalExpanded = AppPlatform.expandOriginal }
                }
    }
    private var voiceShowsResults: Bool {
        VoiceResultVisibility.shouldShow(hasOriginal: !fields.sourceText.isEmpty || session.hasOriginalRecording, hasTranslation: !fields.displayedTranslation.isEmpty,
            capturing: recorder.isRecording || recorder.starting || model.preparingRecording || model.importingAudio,
            finishing: model.finishing, processing: session.isBusy && session.activeMode == .voice,
            preview: showingVoicePreview, alreadyShown: voiceResultRevealed)
    }
    private var voiceWorkspace: some View {
        GeometryReader { area in
            let recordingActive = recorder.isRecording || recorder.starting || model.preparingRecording
            let playbackInCard = !recordingActive && voiceShowsResults && (session.isBusy || model.finishing)
            let hideMicrophone = !recordingActive && (showProcessingOverlay || playbackInCard || (voiceShowsResults && voiceReadingScroll.isHidden))
            #if os(iOS)
            // Keep the main action reachable even with large text or a connection notice.
            let needsDownload = (!model.onlineVoice && model.needsPairTranslation) || model.voiceLanguageIssue != nil
            let headerHeight = min(max(0, area.size.height - (needsDownload ? 0 : 132)), voiceHeaderHeight)
            #else
            let headerHeight = min(area.size.height, voiceHeaderHeight)
            #endif
            let actionHeight = voiceShowsResults ? min(area.size.height, recordingActive ? 160 : 80) : max(0, area.size.height - headerHeight)
            ZStack(alignment: .bottom) {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 16) {
                                languageControls
                                notices
                            }.padding(20)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { voiceHeaderHeight = $0 }
                            if voiceShowsResults {
                                VStack(alignment: .leading, spacing: 20) { voiceResults }
                                    .padding(.horizontal, 20).padding(.top, 4)
                                    // End padding lets the last line scroll above the floating mic.
                                    // It does not reserve a fixed strip across the reading viewport.
                                    .padding(.bottom, recordingActive ? 176 : 96)
                            }
                        }
                    }.frame(height: voiceShowsResults ? area.size.height : headerHeight)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .accessibilityIdentifier("voice.reading")
                        .onScrollGeometryChange(for: Bool.self) { geometry in
                            geometry.contentOffset.y + geometry.contentInsets.top > 1
                        } action: { _, scrolled in
                            // Also covers programmatic reveal; manual-scrolling state alone misses it.
                            voiceLanguageCaptionsHidden = scrolled
                        }
                        .onScrollPhaseChange { _, phase in
                            voiceReadingScroll.setInteracting(phase == .interacting || phase == .decelerating)
                        }
                        .onScrollGeometryChange(for: Double.self) { geometry in
                            Double(geometry.contentOffset.y + geometry.contentInsets.top)
                        } action: { _, offset in
                            voiceReadingScroll.update(offset: offset, hasResults: voiceShowsResults)
                        }
                        .onChange(of: voiceShowsResults, initial: true) { _, visible in
                            if visible && !voiceResultRevealed {
                                originalExpanded = true
                                voiceResultRevealed = true
                                voiceReadingScroll.reset()
                                scroll.scrollTo("voice.result", anchor: .top)
                            }
                        }
                }
                // Keep the same recording control alive during the transition from
                // result to recording, including an already-held microphone gesture.
                ScrollView {
                    voiceAction(compact: voiceShowsResults, availableSize: area.size)
                        .frame(maxWidth: .infinity).frame(minHeight: actionHeight)
                }.frame(height: actionHeight)
                    .scrollDisabled(voiceShowsResults)
                    .background {
                        if voiceShowsResults {
                            LinearGradient(colors: [.clear, KatTheme.background, KatTheme.background], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .opacity(hideMicrophone ? 0 : 1)
                    .offset(y: hideMicrophone ? 16 : 0)
                    .allowsHitTesting(!hideMicrophone).accessibilityHidden(hideMicrophone)
                    .animation(.easeOut(duration: 0.18), value: hideMicrophone)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: fields.sourceText) { _, text in
                if text.isEmpty && !session.hasOriginalRecording { voiceResultRevealed = false; originalExpanded = AppPlatform.expandOriginal }
            }
            .onChange(of: recorder.starting || recorder.isRecording || model.preparingRecording || model.importingAudio) { _, active in
                if active { voiceResultRevealed = false; voiceReadingScroll.reset() }
            }
    }
    private func voiceAction(compact: Bool, availableSize: CGSize) -> some View {
        VoiceStageControls(model: model, recordingMode: recordingMode, status: status,
                         showWizard: showWizard && !voiceResultRevealed && !showProcessingOverlay, compact: compact, availableSize: availableSize, showModels: { modelsFocus = nil; settingsPage = .models; showSettings = true }, importAudio: { audioImportRetry = nil; showAudioImporter = true })
    }
    private func clearTextTranslation() {
        #if os(macOS)
        session.clearFields(in: .text)
        model.message = nil
        speakingField = nil
        #else
        clearFields()
        #endif
    }
    private func clearFields() {
        model.cancel()
        session.clearFields(in: input == .text ? .text : .voice)
        if input == .text { typedText = "" }
        model.message = nil; speakingField = nil
    }
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var textSize
    @ViewBuilder private var textFooter: some View {
        if input == .text && !preparingModels && !showProcessingOverlay && !showInlineTranslationProgress {
            VStack(spacing: 0) {
                if let progress = session.translationProgress, session.activeMode == .text {
                    TranslationProgressPanel(progress: progress)
                }
                textControls
            }
            .background(KatTheme.background)
            .overlay(alignment: .top) { Divider() }
        }
    }
    #endif
    private var textControls: some View {
        HStack(spacing: 12) {
            if busy && session.translationProgress == nil { Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            Spacer(minLength: 0)
            #if os(iOS)
            if editingText {
                Button { editingText = false } label: { Image(systemName: "keyboard.chevron.compact.down").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Скрыть клавиатуру"))
            }
            #endif
            #if os(iOS)
            if !planRouter.enabled && !busy,
               let source = packages.routesByPair ? textSource ?? model.languages.runtimeSource : model.languages.runtimeSource,
               let target = textTarget,
               model.needsPairTranslation || model.languageIssue != nil ||
                 (packages.routesByPair && textSource != nil && packages.resolvedTranslation(source: source, target: target) == nil) {
                PairTranslationDownload(packages: packages, source: source, target: target) {
                    editingText = false
                    model.showLanguageSetup = true
                }
            } else {
                textPrimaryButton
            }
            #else
            if !planRouter.enabled && !busy,
               let source = packages.routesByPair ? textSource ?? model.languages.runtimeSource : model.languages.runtimeSource,
               let target = textTarget,
               model.needsPairTranslation || (packages.routesByPair && packages.resolvedTranslation(source: source, target: target) == nil) {
                PairTranslationDownload(packages: packages, source: source, target: target) {
                    openModels(.translation)
                }
            } else {
                textPrimaryButton
            }
            #endif
        }.padding(.horizontal, 20).padding(.vertical, 8)
    }
    private var textPrimaryTitle: String {
        if busy { return L10n.text("Отменить") }
        if !planRouter.enabled && !model.pairTranslationReady { return L10n.text("Скачать модели") }
        return L10n.text("Перевести")
    }
    private var textPrimaryDisabled: Bool {
        if busy { return false }
        if planRouter.enabled { return account.onlineBlocked || typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if model.languageIssue != nil { return true }
        return model.pairTranslationReady && typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var textPrimaryButton: some View {
            Button(textPrimaryTitle, action: performTextPrimaryAction)
                #if os(iOS)
                .buttonStyle(TextTranslateButtonStyle())
                #else
                .katPrimaryAction().foregroundStyle(.black)
                #endif
                .fontWeight(.semibold)
                .disabled(textPrimaryDisabled)
                .accessibilityIdentifier("text.translate")
    }
    private func performTextPrimaryAction() {
        guard !textPrimaryDisabled else { return }
        editingText = false
        if busy { model.cancel(); return }
        if !planRouter.enabled && !model.pairTranslationReady { modelsFocus = nil; settingsPage = .models; showSettings = true; return }
        let text = typedText
        Task { await model.translateText(text) }
    }
    private var metrics: some View {
        DisclosureGroup(L10n.text("Измерения"), isExpanded: $showMetrics) {
            measurementValues.padding(.top, 12)
        }.font(.subheadline)
    }
    private var measurementValues: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let load = session.preparationSeconds { DiagnosticsValueRow(L10n.text("Предварительная подготовка"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, load)) }
            if let sample = session.samples.last {
                if let value = sample.asrLoadSeconds { DiagnosticsValueRow(L10n.text("Загрузка распознавания"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, value)) }
                if let engine = sample.recognitionModelID { DiagnosticsValueRow(L10n.text("Распознавание речи"), value: recognitionName(engine)) }
                if let value = sample.asrSeconds { DiagnosticsValueRow(L10n.text("Распознавание"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, value)) }
                if let value = sample.mtLoadSeconds { DiagnosticsValueRow(L10n.text("Загрузка модели перевода"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, value)) }
                if let value = sample.mtSeconds { DiagnosticsValueRow(L10n.text("Перевод"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, value)) }
                DiagnosticsValueRow(L10n.text("Создание озвучки"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, sample.ttsSeconds))
                if let value = sample.playbackScheduledSeconds { DiagnosticsValueRow(L10n.text("До запуска озвучки"), value: String(format: L10n.text("%.2f с"), locale: L10n.locale, value)) }
                Text(L10n.text("Запуск озвучки измеряется программно; физическая задержка динамика отдельно не измерена.")).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            #if os(macOS)
            Text(L10n.text("Здесь показаны голосовые и текстовые переводы за текущий запуск приложения. Переводы изображений в эти замеры не входят."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            #endif
            Text(L10n.text("Замеров: \(session.samples.count)")).font(AppPlatform.panelCaption)
            Button(L10n.text("Подготовить отчёт")) { model.export() }.disabled(session.samples.isEmpty)
            if let url = model.exportURL { ShareLink(L10n.text("Поделиться отчётом"), item: url) }
            Text(L10n.text("В отчёте только показатели и версии, без голоса и текста.")).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).font(AppPlatform.panelBody)
    }
    private func recognitionName(_ id: String) -> String {
        switch id {
        case RecognitionCatalog.ultraID: "Parakeet Ultra"
        case LanguageSetup.omnilingualID: "Meta Omnilingual"
        case ModelDescriptor.turbo.id: "Whisper"
        default: id
        }
    }
    private var readingText: String {
        switch readingField {
        case .voiceOriginal: return session.voiceFields.sourceText
        case .voiceTranslation: return session.voiceFields.translatedText
        case .textOriginal: return typedText
        case .textTranslation: return session.fields(for: .text).translatedText
        #if os(macOS)
        case .imageTranslation: return imageModel.translatedText
        #endif
        case nil: return ""
        }
    }
    private var voiceTranslationCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 2) {
                Text(fields.resolvedTarget.map { TranslationLanguage.shortCode($0.rawValue) } ?? L10n.text("Перевод"))
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
                    .monospaced().accessibilityLabel(fields.resolvedTarget.map { TranslationLanguage.name($0.rawValue) } ?? L10n.text("Перевод"))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(-1)
                ExpandTextButton(enabled: !fields.translatedText.isEmpty, identifier: "voice.translation.expand") { readingField = .voiceTranslation }
                PlaybackSpeedButton(speed: session.playbackSpeed, select: session.setPlaybackSpeed, identifier: "voice.playback.speed")
                if session.isSpeaking && !session.isPlayingOriginalRecording {
                    Button { session.toggleSpeechPause() } label: {
                        Image(systemName: session.isSpeechPaused ? "play.fill" : "pause.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel(session.isSpeechPaused ? L10n.text("Продолжить озвучку") : L10n.text("Приостановить озвучку"))
                        .accessibilityIdentifier("voice.playback.pauseResume")
                }
                Button {
                    if session.isBusy || model.finishing { model.cancel() }
                    else {
                        Task {
                            await history.applyRecordingSettings()
                            await session.updateVoices(packages.selectedVoiceDirectories, modelIDs: packages.selectedVoiceModelIDs)
                            await session.replay(mode: .voice)
                            await history.refresh()
                        }
                    }
                } label: {
                    Image(systemName: session.isSpeaking ? "speaker.slash.fill" : session.isBusy ? "stop.fill" : "speaker.wave.2")
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(session.isSpeaking ? L10n.text("Остановить озвучку") : session.isBusy ? L10n.text("Отменить") : L10n.text("Озвучить перевод"))
                    .accessibilityIdentifier("voice.playback.startStop")
                    .disabled(session.isPlayingOriginalRecording || (!session.isBusy && !model.finishing && !packages.canSpeak(fields.resolvedTarget ?? .english)))
                CopyTextButton(text: fields.translatedText, title: L10n.text("Скопировать перевод"))
                    .accessibilityIdentifier("voice.copy.target")
                #if os(macOS)
                MacShareButton(text: fields.translatedText).disabled(busy)
                    .accessibilityIdentifier("voice.share.text")
                #endif
                #if os(iOS)
                VoiceAudioShareButton(session: session, original: false)
                    .disabled(busy || !session.hasVoiceTranslationSpeech)
                    .accessibilityIdentifier("voice.translation.shareAudio")
                #endif
                Button(action: clearFields) { Image(systemName: AppPlatform.clearSymbol).frame(width: AppPlatform.clearControlSize, height: AppPlatform.clearControlSize) }.katCloseControl()
                    .accessibilityLabel(L10n.text("Очистить перевод"))
            }.katDesktopIconFont()
            if showTechnicalInfo, let timing = fields.timing {
                TranslationTimingView(timing: timing, identifier: "voice.timing")
            }
            if session.isBusy {
                Text(status).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("voice.result.status")
            }
            reviewNotices
            if !busy, let alternate = session.alternateVoiceSource, alternate == fields.resolvedTarget {
                Button {
                    Task {
                        await model.history.applyRecordingSettings()
                        await session.correctDirection(speak: automaticSpeechVoice)
                        await model.history.refresh()
                    }
                } label: {
                    Label(L10n.text("Сменить направление") + " · " + TranslationLanguage.name(alternate.rawValue),
                          systemImage: "arrow.left.arrow.right")
                        .font(.subheadline).frame(minHeight: 40)
                }
                .accessibilityHint(L10n.text("Повторить перевод этой записи на другом языке"))
                .accessibilityIdentifier("voice.correctDirection")
            } else if !busy, let retry = model.fileDirectionRetry {
                Button {
                    audioImportRetry = retry
                    showAudioImporter = true
                } label: {
                    Label(L10n.text("Повторить из файла") + " · " + TranslationLanguage.name(retry.source.rawValue),
                          systemImage: "doc.badge.arrow.up")
                        .font(.subheadline).frame(minHeight: 40)
                }
                .accessibilityHint(L10n.text("Выберите аудиофайл для перевода с указанного исходного языка"))
                .accessibilityIdentifier("voice.retryAudioFile")
            }
            Text(fields.displayedTranslation).font(AppPlatform.voiceTextFont).textSelection(.enabled)
                .frame(minHeight: AppPlatform.voiceResultMinimumHeight, alignment: .topLeading)
                .accessibilityIdentifier("voice.translation.text")
            if !busy, let language = fields.resolvedTarget, !fields.translatedText.isEmpty {
                PronunciationButton(text: fields.translatedText, language: language)
            }
            #if os(iOS)
            if let language = fields.resolvedTarget, language.hasVoice, !packages.canSpeak(language),
               language != model.languages.runtimeTarget {
                PackageDownloadButton(packages: packages, shortcut: .voice(language),
                                      title: L10n.text("Скачать голос") + " · " + TranslationLanguage.name(language.rawValue),
                                      id: "download.resultVoice", automaticRequired: automaticSpeechVoice)
            }
            #endif
            TextCharacterCount(text: fields.displayedTranslation, identifier: "voice.translation.count")
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 20))
    }

}

#if os(iOS)
/// Keep the label readable on the black screen even when there is no text yet.
private struct TextTranslateButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 24)
            .frame(minWidth: 112, minHeight: 44)
            .foregroundStyle(isEnabled ? Color.black : KatTheme.accent.opacity(0.65))
            .background(isEnabled ? KatTheme.accent : KatTheme.accent.opacity(0.12), in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
#endif

struct TranslationProgressPanel: View {
    let progress: TranslationProgress
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.text("Перевожу часть \(min(progress.completedParts + 1, progress.totalParts)) из \(progress.totalParts)"))
                Spacer()
                Text("\(Int(progress.fraction * 100)) %").monospacedDigit()
            }.font(.caption)
            ProgressView(value: progress.fraction)
                .accessibilityLabel(L10n.text("Прогресс перевода"))
                .accessibilityValue(L10n.text("\(Int(progress.fraction * 100)) процентов"))
                .accessibilityIdentifier("translation.progress")
            Text(L10n.text("Обработано \(progress.completedCharacters) из \(progress.totalCharacters) символов оригинала"))
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(.horizontal, 20).padding(.vertical, 12)
            #if os(macOS)
            .background(.ultraThinMaterial)
            #endif
    }
}

struct RecordingPreviewHintView: View {
    let hint: RecordingPreviewHint
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Text(hint == .thermal
                 ? L10n.text("Устройство нагрелось. Перевод начнётся после записи.")
                 : L10n.text("Перевод появится после остановки записи."))
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("Закрыть"))
            .accessibilityIdentifier("voice.previewHint.dismiss")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.previewHint")
    }
}
