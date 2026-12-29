import AppKit
import AVFoundation
import SwiftUI
import ApplicationServices
import Carbon
import OSLog
import Security
import Combine
import OfflineCore

/// A distinct recorder for the compact window. Keep the primary recorder's
/// callbacks, workspace state and original audio isolated. Tests substitute
/// a synthetic recorder and authorization instead of touching a microphone.
@MainActor protocol MacQuickAudioCapture: AnyObject {
    var isRecording: Bool { get }
    var elapsedPublisher: AnyPublisher<Double, Never> { get }
    var onLimit: (() -> Void)? { get set }
    var onInterruption: ((String) -> Void)? { get set }
    var onBoundary: ((Int, Bool) -> Void)? { get set }
    var previewSnapshot: RecordingPreviewCoordinator.Snapshot? { get }
    var finalSpeechEnd: Int { get }
    func start(silenceSeconds: Double, limitMinutes: Double) async throws
    func stop() async throws -> CapturedAudio
    func cancel()
}
// Captures that only deliver a finished clip still use the after-stop path.
extension MacQuickAudioCapture {
    var onBoundary: ((Int, Bool) -> Void)? { get { nil } set {} }
    var previewSnapshot: RecordingPreviewCoordinator.Snapshot? { nil }
    var finalSpeechEnd: Int { 0 }
}
extension AudioRecorder: MacQuickAudioCapture {
    var elapsedPublisher: AnyPublisher<Double, Never> { $elapsed.eraseToAnyPublisher() }
}

@MainActor final class MacIntegration: NSObject, ObservableObject {
    private weak var model: AppModel?
    private let hotkeys = MacGlobalHotkeys()
    private var task: Task<Void, Never>?
    private var quickPanel: MacQuickTranslationPanel?
    let quickPreferences: MacQuickWindowPreferences
    private(set) var quickResult: MacQuickTranslationState?
    var quickWorking: Bool {
        guard let result = quickResult else { return false }
        return result.loading || result.microphonePhase != .idle
    }
    struct QuickMicrophoneAccess {
        var status: @MainActor () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
        var request: @MainActor () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
        var openSettings: @MainActor () -> Bool = { HotkeySettingsView.openPrivacy("Privacy_Microphone") }
    }
    var quickMicrophoneAccess = QuickMicrophoneAccess()
    var quickRecorderFactory: @MainActor () -> any MacQuickAudioCapture = { AudioRecorder() }
    private var quickRecorder: (any MacQuickAudioCapture)?
    private var quickElapsed: AnyCancellable?
    private var quickPreviewTask: Task<Void, Never>?
    private var quickPendingBoundary: (end: Int, quiet: Bool)?
    private struct QuickVoiceContext {
        let source: SpeechLanguage?
        let target: SpeechLanguage
        let microphone: MicrophoneTranslation?
        let pasteboardRevision: Int
    }
    private var quickVoiceContext: QuickVoiceContext?
    private var activationObserver: NSObjectProtocol?
    private var lastExternalApp: NSRunningApplication?
    private var capture: ScreenRegionCapture?
    struct ScreenAccess {
        var granted: @MainActor () -> Bool = { CGPreflightScreenCaptureAccess() }
        var request: @MainActor () async -> Bool = { await ScreenRegionCapture.requestPermission() }
        var openSettings: @MainActor () -> Void = { HotkeySettingsView.openPrivacy("Privacy_ScreenCapture") }
    }
    private let screenAccess: ScreenAccess
    private var permissionTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private var selectionOriginPID: pid_t?
    private var expectingSettings = false
    private var selectionGuide: MacSelectionGuide?
    // Suppress repeated prompts after a denial. Never cache an authorization decision.
    private var requestedThisRun = Set<String>()
    @Published private(set) var text = ""
    @Published var message: String?
    @Published private(set) var working = false
    @Published private(set) var textRequestID = 0
    private var pendingText = false
    @Published private(set) var needsAccessibility = false
    @Published private(set) var needsScreenCapture = false
    private var showingPermissionMessage = false
    // Keep the exact originating process, never the app that becomes active later.
    private var pendingSelection: MacSelectionTarget?
    var selectionAccessLabel: String? {
        guard needsAccessibility, pendingSelection != nil else { return nil }
        return L10n.text("Открыть настройки доступа…")
    }
    var showMain: (() -> Void)?
    var showSettings: (() -> Void)?
    init(model: AppModel, screenAccess: ScreenAccess = ScreenAccess(),
         quickPreferences: MacQuickWindowPreferences? = nil) {
        self.model = model
        self.screenAccess = screenAccess
        self.quickPreferences = quickPreferences ?? MacQuickWindowPreferences()
        super.init()
    }
    func start() {
        guard activationObserver == nil else { return }
        hotkeys.invoke = { [weak self] action in self?.perform(action) }; hotkeys.start()
        NSApp.servicesProvider = self; NSUpdateDynamicServices()
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in
                guard let self else { return }
                if let origin = self.selectionOriginPID, app.activationPolicy == .regular,
                   origin != app.processIdentifier {
                    if self.expectingSettings && app.bundleIdentifier == MacSelectionAccess.settingsBundleID { return }
                    self.stopWaitingForSelection()
                }
                if app.activationPolicy == .regular { self.lastExternalApp = app }
            }
        }
    }
    func stop() {
        hotkeys.stop(); cancel(); capture?.cancel(); capture = nil
        stopWaitingForSelection()
        requestedThisRun.removeAll()
        clearPermissionNotice()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }; activationObserver = nil
        NSApp.servicesProvider = nil
    }
    var unavailable: Bool {
        guard let model else { return true }
        return task != nil || selectionTask != nil || capture != nil || permissionTask != nil || model.isShuttingDown || model.externalOperation || (model.session.isBusy && !model.session.isPreparingRecognition) || model.recorder.isRecording || model.recorder.starting || model.preparingRecording || model.finishing || model.importingAudio || model.changingTranslation || model.camera.opening || model.camera.recognizing || model.camera.translation.working
    }
    func perform(_ action: MacShortcutAction) {
        switch action {
        case .selectedText: selectedText()
        case .screenRegion: captureRegion()
        default: break
        }
    }
    private func stopWaitingForSelection() {
        selectionTask?.cancel()
        selectionTask = nil
        selectionOriginPID = nil
        finishSelectionGuide()
    }
    private func finishSelectionGuide() {
        expectingSettings = false
        selectionGuide?.dismiss()
        selectionGuide = nil
    }
    func selectedText() {
        guard !MacSelectionAccess.usesSelectionService else { openQuickInput(); return }
        let front = NSWorkspace.shared.frontmostApplication
        // A second press in Settings must never retarget the request to Settings.
        if expectingSettings, let origin = selectionOriginPID,
           MacSelectionAccess.isGuideRepeat(source: origin, active: front?.processIdentifier,
                bundleID: front?.bundleIdentifier, regular: front?.activationPolicy == .regular) {
            MacSelectedText.trace("guide-repeat")
            return
        }
        MacSelectedText.trace("shortcut")
        stopWaitingForSelection()
        guard !unavailable else { NSSound.beep(); return }
        let app = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastExternalApp : front
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { openQuickInput(); return }
        guard !IsSecureEventInputEnabled() else { NSSound.beep(); return }
        let invokedFromKat = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        guard let target = MacSelectionTarget(app) else { openQuickInput(); return }
        beginSelection(target, invokedFromKat: invokedFromKat)
    }
    private func beginSelection(_ target: MacSelectionTarget, invokedFromKat: Bool, reopenGuide: Bool = false) {
        let app = target.app
        let point = !invokedFromKat && MacSelectedText.isTelegram(target.bundleID) ? CGEvent(source: nil)?.location : nil
        let allowPrompt = MacSelectionAccess.canPrompt && !requestedThisRun.contains(target.bundleID)
        let guideAllowed = reopenGuide || (allowPrompt && !invokedFromKat &&
            !UserDefaults.standard.bool(forKey: MacSelectionAccess.guideShownKey))
        selectionOriginPID = app.processIdentifier
        expectingSettings = guideAllowed
        let guide = MacSelectionAccess.Guidance(
            show: { [weak self] open in
                guard let self, target.isCurrent, !Task.isCancelled else { return false }
                let panel = MacSelectionGuide(
                    target: target.name,
                    cancel: { [weak self] in self?.stopWaitingForSelection() },
                    openQuickInput: { [weak self] in self?.openQuickInput() })
                self.selectionGuide = panel
                guard panel.present(openSettings: open) else { return false }
                UserDefaults.standard.set(true, forKey: MacSelectionAccess.guideShownKey)
                MacSelectedText.trace("settings")
                return true
            },
            granted: { [weak self] in
                guard let self, target.isCurrent, !Task.isCancelled,
                      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == MacSelectionAccess.settingsBundleID else { return }
                self.selectionGuide?.showGranted()
                // Request normal activation once. If macOS keeps Settings in front,
                // the same request can finish when the user returns to the source.
                MacSelectionAccess.returnToSource(target.app)
            })
        selectionTask = Task { [weak self] in
            let context: () -> MacSelectionAccess.Focus = {
                guard target.isCurrent else { return .changed }
                let front = NSWorkspace.shared.frontmostApplication
                if front == app { return IsSecureEventInputEnabled() ? .changed : .source }
                if guideAllowed, front?.bundleIdentifier == MacSelectionAccess.settingsBundleID {
                    return IsSecureEventInputEnabled() ? .systemPanel : .settings
                }
                if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                    if reopenGuide { return .katMenu }
                    return invokedFromKat && !IsSecureEventInputEnabled() ? .katMenu : .changed
                }
                return front?.activationPolicy == .regular ? .changed : .systemPanel
            }
            let check: (Bool) -> Bool = { [weak self] prompt in
                if prompt { self?.requestedThisRun.insert(target.bundleID) }
                return target.check(prompt: prompt)
            }
            let result: MacSelectionAccess.Decision
            if reopenGuide {
                result = await MacSelectionAccess.followSettings(guide, open: true, context: context, check: check)
            } else {
                result = await MacSelectionAccess.resolve(
                    allowPrompt: allowPrompt, context: context, check: check, guide: guideAllowed ? guide : nil)
            }
            guard !Task.isCancelled else { return }
            self?.finishSelectionGuide()
            var text: String?
            if result == .ready {
                // Some web views populate their focused element after the first AX request.
                // Keep the task cancellable until the last read finishes.
                text = await MacSelectedText.resolve(
                    isCurrent: {
                        guard target.isCurrent, !IsSecureEventInputEnabled() else { return false }
                        let active = NSWorkspace.shared.frontmostApplication
                        return active == app || (invokedFromKat && active?.processIdentifier == ProcessInfo.processInfo.processIdentifier)
                    },
                    read: { MacSelectedText.read(from: app, hitPoint: point) }
                )
                // A custom message view may implement Copy without exposing a
                // selected AX range. Only the original foreground client is eligible.
                if text == nil, !invokedFromKat, MacSelectedText.isTelegram(target.bundleID) {
                    text = await MacSelectedText.copyTelegramSelection(in: target)
                }
            } else {
                text = nil
            }
            guard !Task.isCancelled, let self else { return }
            self.selectionTask = nil
            self.selectionOriginPID = nil
            guard !self.unavailable else { return }
            switch result {
            case .changed:
                return
            case .unavailable:
                if MacSelectionAccess.canPrompt && target.isCurrent {
                    self.showPermissionWarning(.selection, target: target)
                } else { self.selectionMissing(inEditor: !invokedFromKat) }
            case .ready:
                guard target.isCurrent, !IsSecureEventInputEnabled() else { return }
                let active = NSWorkspace.shared.frontmostApplication
                guard !Task.isCancelled, target.isCurrent,
                      active == app || (invokedFromKat && active?.processIdentifier == ProcessInfo.processInfo.processIdentifier)
                else { return }
                if let text {
                    self.acceptSelection(text)
                } else if !invokedFromKat && MacSelectedText.askForSelection(in: target) {
                    MacSelectedText.trace("service-requested")
                } else {
                    MacSelectedText.trace("missing")
                    self.openQuickInput()
                }
            }
        }
    }
    func selectionMissing(inEditor: Bool = false) {
        // A failed global shortcut must not open a window over the source app.
        if inEditor { clearPermissionNotice(); return }
        showMessage(L10n.text("Выделенный текст недоступен.") + "\n" + HotkeySettingsView.selectionFallback(settings: .shared))
    }
    @objc func translateSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        // A new Services request supersedes a pending shortcut, even for an empty selection.
        stopWaitingForSelection()
        // Skip a lazy sender while busy. Providing data can itself reenter AppKit.
        let text = unavailable ? nil : MacSelectionPayload.read(pasteboard)
        guard !unavailable else { error.pointee = busyMessage as NSString; return }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = L10n.text("Выделенный текст недоступен.") as NSString; return
        }
        MacSelectedText.trace("service-received")
        acceptSelection(text)
    }

    /// The selection service and global shortcut share this path. A quick turn
    /// does not switch the selected tab, clear the normal result or open Kat.
    func acceptSelection(_ source: String) {
        stopWaitingForSelection()
        guard !unavailable, let model else { NSSound.beep(); return }
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        dismissQuickResult()
        clearPermissionNotice()
        text = source
        let result = makeQuickState(source: source, manual: false, model: model)
        presentQuickResult(result, pipeline: model.session)
        startQuickTranslation(result)
    }

    /// Explicit empty-input mode never attempts to copy the source application.
    func openQuickInput() {
        stopWaitingForSelection()
        guard !unavailable, let model else { NSSound.beep(); return }
        clearPermissionNotice()
        // A second empty request can come from the shortcut or a delayed
        // fallback. Do not lose edits or the editor's undo stack.
        if let result = quickResult, result.manual, !result.draft.isEmpty,
           !result.readyForFields || result.error != nil {
            quickPanel?.bringForward()
            return
        }
        dismissQuickResult()
        let result = makeQuickState(source: "", manual: true, model: model)
        presentQuickResult(result, pipeline: model.session)
    }

    private func makeQuickState(source: String, manual: Bool, model: AppModel) -> MacQuickTranslationState {
        let selection = quickPreferences.selection(fallback: model.languages, selectedText: !manual)
        let packages = model.packages
        let online = model.chatAccount.router.enabled || model.onlineVoice
        let index = LanguagePickerCatalogCache.index(model: packages.selectedTranslation,
            automatic: packages.autoTranslation || packages.prefersVox || online, online: online,
            interfaceLanguage: L10n.language)
        return MacQuickTranslationState(source: source, manual: manual, selection: selection,
            automaticSpeech: quickPreferences.automaticSpeech(fallback: UserDefaults.standard.boolPreference("automaticSpeechVoice", fallback: true)),
            languageIndex: index)
    }

    func chooseQuickLanguage(_ side: LanguageSide, id: String) {
        guard let result = quickResult, !result.loading, result.microphonePhase == .idle, !unavailable else { return }
        var selection = result.selection
        selection.twoWay = false
        if side == .source && id == "auto" { selection.automaticRequested = true }
        else {
            guard result.languageIndex.rows.contains(where: { $0.id == id }) else { return }
            if side == .source { selection.selectSource(id) } else { selection.selectTarget(id) }
        }
        applyQuickSelection(selection, to: result)
    }

    func swapQuickLanguages() {
        guard let result = quickResult, !result.loading, result.microphonePhase == .idle, !unavailable else { return }
        let fields = model?.session.quickFields
        let detected = fields?.isCompletedTranslation == true ? fields?.resolvedSource : nil
        applyQuickSelection(result.reversedSelection(detected: detected), to: result)
    }

    private func applyQuickSelection(_ selection: LanguageSelection, to result: MacQuickTranslationState) {
        result.languageSide = nil
        guard selection.isAvailable, selection != result.selection else { return }
        result.selection = selection
        quickPreferences.save(selection)
        result.choices = []; result.error = nil; result.microphoneRecovery = nil
        result.copied = false; result.readyForFields = false
        if !result.manual { startQuickTranslation(result) }
    }

    func toggleQuickSpeech() {
        guard let result = quickResult, let model,
              !result.loading || model.session.quickFields.isCompletedTranslation else { return }
        result.automaticSpeech.toggle()
        quickPreferences.saveAutomaticSpeech(result.automaticSpeech)
        if !result.automaticSpeech, result.readyForFields, model.session.quickFields.isCompletedTranslation,
           model.session.isSpeaking || model.session.isWaitingForSpeech {
            // The final text and manual clipboard copy have already committed.
            model.session.cancel()
        }
    }

    private func presentQuickResult(_ result: MacQuickTranslationState, pipeline: ConversationPipeline) {
        quickResult = result
        if !KatMacApp.isHostingTests {
            let panel = MacQuickTranslationPanel(
                state: result, pipeline: pipeline,
                close: { [weak self] in self?.dismissQuickResult() },
                choose: { [weak self] language in self?.startQuickTranslation(result, source: language) },
                submit: { [weak self] in self?.submitQuickInput() },
                copy: { [weak self] in self?.copyQuickResult() },
                microphone: { [weak self] in self?.toggleQuickMicrophone() },
                recover: { [weak self] in self?.recoverQuickMicrophone() },
                selectLanguage: { [weak self] side, id in self?.chooseQuickLanguage(side, id: id) },
                swapLanguages: { [weak self] in self?.swapQuickLanguages() },
                toggleSpeech: { [weak self] in self?.toggleQuickSpeech() },
                preferences: quickPreferences)
            quickPanel = panel
            panel.present()
        }
    }

    func submitQuickInput() {
        guard let result = quickResult, result.manual, !unavailable else { return }
        let source = result.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        result.source = source
        startQuickTranslation(result)
    }

    func toggleQuickMicrophone() {
        guard let result = quickResult, result.manual else { return }
        if result.microphonePhase == .recording { finishQuickRecording(result); return }
        guard result.microphonePhase == .idle, !result.loading, !unavailable, let model else { return }
        startQuickRecording(result, model: model)
    }

    private func recoverQuickMicrophone() {
        guard let result = quickResult, let model, !unavailable else { return }
        switch result.microphoneRecovery {
        case .permission:
            _ = quickMicrophoneAccess.openSettings()
        case .settings:
            dismissQuickResult()
            showSettings?()
        case .consent:
            // Same explicit consent as in the main Voice tab; no automatic
            // approval or sending anything until the user taps this button.
            guard model.onlineVoice else { result.microphoneRecovery = nil; result.error = nil; return }
            model.chatAccount.approveVoice()
            result.microphoneRecovery = nil; result.error = nil
            toggleQuickMicrophone()
        case nil: break
        }
    }

    private func startQuickRecording(_ result: MacQuickTranslationState, model: AppModel) {
        RecordingStopTrace.mark("quick.start")
        let pasteboardRevision = quickPasteboardRevision()
        result.microphonePhase = .starting
        result.microphoneElapsed = 0
        result.error = nil; result.microphoneRecovery = nil; result.choices = []
        result.readyForFields = false; result.copied = false
        model.externalOperation = true
        let recorder = quickRecorderFactory()
        quickRecorder = recorder
        task = Task { [weak self, result, recorder] in
            guard let self else { return }
            var started = false
            defer {
                result.requestingMicrophonePermission = false
                self.task = nil
                if !started {
                    recorder.cancel()
                    self.clearQuickCapture(result, model: model)
                }
            }
            guard await model.prepareQuickWorkspace() else {
                if !Task.isCancelled { result.error = self.busyMessage }
                return
            }
            RecordingStopTrace.mark("quick.workspaceReady")
            await model.packages.restore()
            RecordingStopTrace.mark("quick.packagesReady")
            guard self.quickResult === result, !Task.isCancelled, !model.isShuttingDown else { return }
            let account = model.chatAccount
            let online = model.onlineVoice
            if online && !account.voiceApproved {
                result.error = L10n.text("В ChatGPT отправляется только текст речи.")
                result.microphoneRecovery = .consent; return
            }
            if online && !account.connected {
                result.error = L10n.text("Войдите через ChatGPT.")
                result.microphoneRecovery = .settings; return
            }
            if let issue = model.quickVoiceIssue(result.selection) {
                result.error = issue; result.microphoneRecovery = .settings; return
            }
            if !online && !model.quickTranslationReady(result.selection) {
                result.error = L10n.text("Сначала скачайте модель перевода в разделе «Модели».")
                result.microphoneRecovery = .settings; return
            }
            guard let target = result.selection.runtimeTarget else {
                result.error = PipelineError.modelLanguageUnavailable.localizedDescription; return
            }
            let microphone = online ? MicrophoneTranslation(router: account.router) : nil
            guard !online || microphone != nil else { return }
            self.quickVoiceContext = QuickVoiceContext(source: model.quickMicrophoneSource(result.selection), target: target,
                microphone: microphone, pasteboardRevision: pasteboardRevision)
            RecordingStopTrace.mark("quick.validationReady")
            let status = self.quickMicrophoneAccess.status()
            var allowed = status == .authorized
            if status == .notDetermined {
                // AppKit global click-away must not close the panel while the
                // system microphone permission dialog is being answered.
                result.requestingMicrophonePermission = true
                allowed = await self.quickMicrophoneAccess.request()
                result.requestingMicrophonePermission = false
            }
            guard self.quickResult === result, !Task.isCancelled, !model.isShuttingDown,
                  online == model.onlineVoice, microphone?.isCurrent != false else { return }
            guard allowed else {
                result.error = L10n.text("Разрешите доступ к микрофону в настройках macOS.")
                result.microphoneRecovery = .permission; return
            }
            RecordingStopTrace.mark("quick.permissionReady")
            model.history.stopPlayback(); model.voicePreview.stop()
            recorder.onLimit = { [weak self, weak result, weak recorder] in
                guard let self, let result, let recorder, self.quickRecorder === recorder else { return }
                self.finishQuickRecording(result)
            }
            recorder.onInterruption = { [weak self, weak result, weak recorder] error in
                guard let self, let result, self.quickResult === result, let recorder, self.quickRecorder === recorder else { return }
                result.error = error
                self.quickPreviewTask?.cancel()
                recorder.cancel()
                if self.task == nil { self.clearQuickCapture(result, model: model) }
                else { self.task?.cancel() }
            }
            self.quickElapsed = recorder.elapsedPublisher.sink { [weak result] elapsed in result?.microphoneElapsed = elapsed }
            let silence = UserDefaults.standard.object(forKey: "recordingSilenceSeconds") == nil
                ? SilenceMonitor.defaultTimeout : UserDefaults.standard.double(forKey: "recordingSilenceSeconds")
            let limit = UserDefaults.standard.object(forKey: "recordingLimitMinutes") as? Double ?? RecordingPolicy.defaultMinutes
            do {
                RecordingStopTrace.mark("quick.recorderBegin")
                try await recorder.start(silenceSeconds: silence, limitMinutes: limit)
                guard self.quickResult === result, recorder.isRecording, !Task.isCancelled, !model.isShuttingDown else { return }
                started = true
                result.microphonePhase = .recording
                self.startQuickPreview(result, recorder: recorder, model: model)
                RecordingStopTrace.mark("quick.recordingVisible")
            } catch is CancellationError {} catch {
                if self.quickResult === result { result.error = error.localizedDescription }
            }
        }
    }

    // Loading a recognizer must never hold the task that enables the Stop
    // button. Coalesce boundaries until the selected models are ready.
    private func startQuickPreview(_ result: MacQuickTranslationState, recorder: any MacQuickAudioCapture, model: AppModel) {
        guard let context = quickVoiceContext, context.microphone == nil, let snapshot = recorder.previewSnapshot else { return }
        recorder.onBoundary = { [weak self, weak result, weak recorder] end, quiet in
            guard let self, let result, self.quickResult === result, result.microphonePhase == .recording,
                  let recorder, self.quickRecorder === recorder else { return }
            if result.readyForFields { self.offerQuickBoundary(end, quiet: quiet) }
            else { self.quickPendingBoundary = (end, quiet) }
        }
        quickPreviewTask = Task { [weak self, weak recorder] in
            guard !Task.isCancelled, let recorder, self?.quickRecorder === recorder,
                  self?.quickResult === result, result.microphonePhase == .recording else { return }
            let started = await model.beginQuickRecordingPreview(source: context.source, target: context.target,
                selection: result.selection, snapshot: snapshot)
            guard !Task.isCancelled, let self, self.quickRecorder === recorder, self.quickResult === result else { return }
            defer { self.quickPendingBoundary = nil }
            guard started else { recorder.onBoundary = nil; return }
            result.readyForFields = true
            if let pending = self.quickPendingBoundary, result.microphonePhase == .recording {
                self.offerQuickBoundary(pending.end, quiet: pending.quiet)
            }
        }
    }

    private func offerQuickBoundary(_ end: Int, quiet: Bool) {
        guard let session = model?.session, session.isRecordingPreview, session.activeMode == .quick else { return }
        if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) {
            session.suspendRecordingPreview(reason: "thermal")
        } else {
            session.offerRecordingBoundary(end, endsInSilence: quiet)
        }
    }

    private func finishQuickRecording(_ result: MacQuickTranslationState) {
        guard quickResult === result, result.microphonePhase == .recording, task == nil,
              let recorder = quickRecorder, let context = quickVoiceContext, let model else { return }
        result.microphonePhase = .finishing
        result.loading = true
        task = Task { [weak self] in
            guard let self else { return }
            defer { self.task = nil; result.loading = false; self.clearQuickCapture(result, model: model) }
            do {
                let audio = try await recorder.stop()
                guard self.quickResult === result, !Task.isCancelled, !model.isShuttingDown else { return }
                guard audio.durationSeconds >= 0.25 else {
                    result.error = L10n.text("Запись слишком короткая. Попробуйте ещё раз."); return
                }
                await self.quickPreviewTask?.value
                guard self.quickResult === result, !Task.isCancelled, !model.isShuttingDown else { return }
                if !model.session.isRecordingPreview { model.session.clearFields(in: .quick) }
                result.readyForFields = true
                let copy = self.observeQuickCopy(result, session: model.session, revision: context.pasteboardRevision)
                defer { copy.cancel() }
                await model.translateQuickSpeech(audio, source: context.source, target: context.target,
                    pair: nil, microphone: context.microphone, selection: result.selection, speakResult: result.automaticSpeech,
                    speechEnd: recorder.finalSpeechEnd > 0 ? recorder.finalSpeechEnd : nil, failure: { result.error = $0 })
                guard self.quickResult === result, !Task.isCancelled else { return }
                let fields = model.session.quickFields
                if !model.session.isRecordingPreview, !fields.sourceText.isEmpty,
                   fields.isCompletedTranslation || result.draft.isEmpty {
                    result.source = fields.sourceText
                    result.draft = fields.sourceText
                }
                if result.error == nil, !fields.isCompletedTranslation {
                    result.error = fields.error ?? L10n.text("Не удалось подготовить перевод.")
                }
                // Restore residency for the real selected main tab. Never
                // replace the Voice tab's result or original audio.
                await model.synchronizeRecognition()
            } catch is CancellationError {} catch {
                if self.quickResult === result { result.error = error.localizedDescription }
            }
        }
    }

    private func clearQuickCapture(_ result: MacQuickTranslationState, model: AppModel) {
        quickElapsed?.cancel(); quickElapsed = nil
        quickPreviewTask?.cancel(); quickPreviewTask = nil; quickPendingBoundary = nil
        if model.session.isRecordingPreview, model.session.activeMode == .quick {
            result.readyForFields = false
            model.session.clearFields(in: .quick)
        }
        quickRecorder?.onBoundary = nil
        quickRecorder?.onLimit = nil; quickRecorder?.onInterruption = nil
        quickRecorder = nil; quickVoiceContext = nil
        result.microphonePhase = .idle; result.requestingMicrophonePermission = false
        model.externalOperation = false
    }

    // Track only the change count. Never read or retain clipboard contents.
    var quickPasteboardRevision: () -> Int = {
        KatMacApp.isHostingTests ? 0 : NSPasteboard.general.changeCount
    }
    var quickCopy: (String) -> Bool = { text in
        // Hosted tests that exercise copying install a private sink.
        guard !KatMacApp.isHostingTests else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
    private func observeQuickCopy(_ result: MacQuickTranslationState, session: ConversationPipeline,
                                  revision: Int) -> AnyCancellable {
        // A copy in another app while Kat was working wins. Observe the first
        // committed text only: later timing and playback updates must not retry
        // a skipped or failed write. @Published delivers before storage updates.
        session.$quickFields.first(where: { $0.isCompletedTranslation }).sink { [weak self] fields in
            guard let self, self.quickResult === result, result.readyForFields, result.error == nil,
                  !result.copied, self.quickPasteboardRevision() == revision else { return }
            result.copied = self.quickCopy(fields.translatedText)
        }
    }
    // Explicit Copy stays available even if automatic copying was skipped.
    func copyQuickResult() {
        guard let result = quickResult, result.readyForFields, result.error == nil,
              let fields = model?.session.quickFields, fields.isCompletedTranslation else { return }
        result.copied = quickCopy(fields.translatedText)
    }

    private func startQuickTranslation(_ result: MacQuickTranslationState, source forced: SpeechLanguage? = nil) {
        guard quickResult === result, task == nil, let model, !unavailable else { return }
        let pasteboardRevision = quickPasteboardRevision()
        result.loading = true; result.error = nil; result.choices = []
        result.readyForFields = false; result.copied = false
        model.externalOperation = true
        task = Task { [weak self] in
            defer {
                result.loading = false
                model.externalOperation = false
                self?.task = nil
            }
            // A completed Image tab is not a running operation. Retain its
            // result and yield its idle model before the compact translation.
            guard await model.prepareQuickWorkspace() else {
                if !Task.isCancelled {
                    result.error = L10n.text("Сейчас выполняется другая операция. Дождитесь её завершения и повторите.")
                }
                return
            }
            if model.session.isPreparingRecognition {
                await model.session.setRecognitionNeeded(false)
            }
            await model.packages.restore()
            guard !Task.isCancelled, !model.isShuttingDown else { return }
            model.session.clearFields(in: .quick)
            result.readyForFields = true
            if !ChatAccount.shared.router.enabled, !model.quickTranslationReady(result.selection) {
                result.error = L10n.text("Сначала скачайте модель перевода в разделе «Модели».")
                return
            }
            // Both selected text and explicitly submitted input copy at the
            // final text boundary, never on a partial stream or cancellation.
            let autoCopy = self?.observeQuickCopy(result, session: model.session, revision: pasteboardRevision)
            defer { autoCopy?.cancel() }
            await model.translateText(result.source, forceSource: forced, resultMode: .quick,
                quickSelection: result.selection, quickSpeak: result.automaticSpeech,
                quickError: { result.error = $0 }, quickDirection: {
                    if let pair = result.selection.pair { result.choices = [pair.first, pair.second] }
                })
            guard !Task.isCancelled else { return }
            let fields = model.session.quickFields
            if result.selection.pair != nil, fields.isCompletedTranslation,
               let from = fields.resolvedSource, let to = fields.resolvedTarget {
                // Subsequent swaps and edits follow the displayed direction.
                // Keep this per-selection decision out of saved preferences.
                result.selection = LanguageSelection(sourceID: from.rawValue, targetID: to.rawValue)
            }
            if result.error == nil, result.choices.isEmpty, fields.translatedText.isEmpty {
                result.error = fields.error ?? L10n.text("Не удалось подготовить перевод.")
            }
            // The original Voice tab can re-warm its recognizer if preparation
            // was interrupted, without changing its input selection.
            if model.inputMode == .voice, !model.usingCamera {
                await model.synchronizeRecognition()
            }
        }
    }

    func dismissQuickResult() {
        quickPanel?.dismiss()
        quickPanel = nil
        let previous = quickResult
        quickResult = nil
        if let result = previous, let model, quickRecorder != nil {
            // X, Escape and click-away are a cancellation, never submit a
            // partially captured phrase or change the prior clipboard.
            quickRecorder?.cancel()
            quickPreviewTask?.cancel()
            if let task {
                task.cancel()
                if result.loading, model.session.activeMode == .quick {
                    if model.session.isRecordingPreview { model.session.clearFields(in: .quick) }
                    else { model.session.cancel() }
                }
            } else {
                clearQuickCapture(result, model: model)
            }
            return
        }
        guard previous?.loading == true, task != nil else { return }
        task?.cancel()
        model?.session.cancel()
    }

    func accept(_ source: String) {
        stopWaitingForSelection()
        guard !unavailable, let model else { busyNotice(); return }
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return }
        model.selectInputMode(.text)
        text = source; message = nil; clearPermissionNotice()
        model.message = nil; model.session.clearFields(in: .text)
        pendingText = true; working = true; model.externalOperation = true
        textRequestID += 1
        MacSelectedText.trace("accepted")
        showMain?()
    }
    /// Start only after the main window has switched to Text, including when reopening it.
    func activateRequestedText() {
        guard pendingText, task == nil, let model, !model.isShuttingDown else { return }
        pendingText = false
        MacSelectedText.trace("start-translation")
        let source = text
        task = Task {
            defer { working = false; model.externalOperation = false; task = nil }
            await model.closeCamera()
            await model.synchronizeRecognition()
            await model.packages.restore()
            guard !Task.isCancelled, !model.isShuttingDown else { return }
            if ChatAccount.shared.router.enabled {
                await model.translateText(source)
                return
            }
            guard model.pairTranslationReady, model.packages.accepts(model.pairTranslation) else {
                message = L10n.text("Сначала скачайте модель перевода в разделе «Модели»."); return
            }
            // Use the same on-demand loading path as typing in the main
            // editor. With automatic detection the target alone is not enough
            // to choose between the bundled model and Index.
            await model.translateText(source)
            if !Task.isCancelled, !model.isShuttingDown, !model.session.isReady {
                message = model.message ?? model.session.textFields.error ?? L10n.text("Не удалось подготовить перевод.")
            }
        }
    }
    func cancel() {
        dismissQuickResult()
        permissionTask?.cancel(); permissionTask = nil
        stopWaitingForSelection()
        if pendingText {
            pendingText = false; working = false; model?.externalOperation = false
        }
        guard task != nil else { return }
        task?.cancel(); model?.session.cancel()
    }
    private var busyMessage: String {
        L10n.text("Сейчас выполняется другая операция. Дождитесь её завершения и повторите.")
    }
    private func busyNotice() {
        if capture != nil || selectionTask != nil || quickWorking { NSSound.beep(); return }
        showMessage(busyMessage)
    }
    private func clearPermissionNotice() {
        pendingSelection = nil
        if needsAccessibility { needsAccessibility = false }
        if needsScreenCapture { needsScreenCapture = false }
        if showingPermissionMessage { message = nil; showingPermissionMessage = false }
    }
    private func showMessage(_ value: String) {
        clearPermissionNotice()
        message = value
        showMain?()
    }
    enum Permission { case selection, screen }
    func showPermissionWarning(_ permission: Permission, target: MacSelectionTarget? = nil) {
        clearPermissionNotice()
        if permission == .selection {
            pendingSelection = target
            needsAccessibility = true
            let explanation: String
            if let target {
                explanation = L10n.text("Если macOS попросит выбрать приложения, нажмите «Choose Apps» и укажите «\(target.name)». Доступ ко всему Mac не нужен.")
            } else {
                explanation = L10n.text("Выделенный текст недоступен.")
            }
            message = explanation + "\n" + HotkeySettingsView.selectionFallback(settings: .shared)
        } else {
            needsScreenCapture = true
            let open = MacShortcutAction.imageOpen
            let key = MacShortcutSettings.shared.shortcut(for: open).map { " (" + $0.label + ")" } ?? ""
            message = L10n.text("Для перевода области экрана разрешите запись экрана в настройках macOS.") +
                "\nKat → " + L10n.text("Изображение") + " → " + open.title + key
        }
        showingPermissionMessage = true
        showMain?()
    }
    /// Recheck only an outstanding request when returning to Kat. Never poll at launch.
    func refreshPermissions() {
        guard showingPermissionMessage else { return }
        if needsAccessibility, let target = pendingSelection {
            guard target.isCurrent else { clearPermissionNotice(); return }
            applyPermissionStatus(accessibility: target.check(prompt: false), screenCapture: false)
        } else if needsScreenCapture {
            applyPermissionStatus(accessibility: false, screenCapture: screenAccess.granted())
        }
    }
    func applyPermissionStatus(accessibility: Bool, screenCapture: Bool) {
        guard showingPermissionMessage else { return }
        if (accessibility && needsAccessibility) || (screenCapture && needsScreenCapture) {
            clearPermissionNotice()
        }
    }
    func requestAccessibility() {
        guard MacSelectionAccess.canPrompt, !unavailable, showingPermissionMessage, needsAccessibility,
              let target = pendingSelection else { return }
        guard target.isCurrent else { selectionMissing(); return }
        clearPermissionNotice()
        guard !target.check(prompt: false) else { return }
        beginSelection(target, invokedFromKat: false, reopenGuide: true)
    }
    func dismissScreenCaptureNotice() {
        if needsScreenCapture { clearPermissionNotice() }
    }
    /// The notice follows a failed request. Do not enumerate windows again
    /// just to open Settings, or start capturing on return.
    func requestScreenCapture() {
        guard needsScreenCapture, !unavailable else { return }
        if screenAccess.granted() { clearPermissionNotice(); return }
        screenAccess.openSettings()
    }
    func captureRegion() {
        stopWaitingForSelection()
        guard !unavailable else { busyNotice(); return }
        if screenAccess.granted() { beginRegionCapture(); return }
        if needsScreenCapture { showPermissionWarning(.screen); return }
        permissionTask = Task {
            guard !Task.isCancelled else { return }
            let granted = await screenAccess.request()
            guard !Task.isCancelled else { return }
            permissionTask = nil
            if granted { beginRegionCapture() }
            else { showPermissionWarning(.screen) }
        }
    }
    private func beginRegionCapture() {
        guard !unavailable, let model else { busyNotice(); return }
        clearPermissionNotice()
        message = nil
        let capture = ScreenRegionCapture(); self.capture = capture
        capture.begin { [weak self] result in
            guard let self else { return }
            self.capture = nil
            switch result {
            case .success(nil): break
            case .failure(let error): self.showMessage(error.localizedDescription)
            case .success(let image?):
                guard !self.unavailable else { self.busyNotice(); return }
                self.showMain?()
                model.requestScreenImage(image)
            }
        }
    }
}

/// Resolve a concrete application for the per-app API introduced in macOS 27.3.
/// Never switch to a whole-Mac permission if the target or new API is unavailable.
@MainActor enum MacSelectionAccess {
    static var supportsScopedRequests: Bool {
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *) { return true }
        #endif
        return false
    }

    // A grant can pass the trust check while App Sandbox blocks the actual
    // AX request. Let the source app deliver its selection via Services.
    static let usesSelectionService: Bool = {
        if Bundle.main.object(forInfoDictionaryKey: "KatBuildProfile") as? String == "mac-app-store" { return true }
        guard let task = SecTaskCreateFromSelf(nil) else { return true }
        var error: Unmanaged<CFError>?
        let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, &error)
        if let error { error.release(); return true }
        return value as? Bool == true
    }()

    static var canPrompt: Bool {
        allowsPrompt(scoped: supportsScopedRequests, sandboxed: usesSelectionService)
    }

    static func allowsPrompt(scoped: Bool, sandboxed: Bool) -> Bool {
        scoped && !sandboxed
    }

    static func scopedOptions(bundleID: String?, prompt: Bool) -> [String: Any]? {
        #if compiler(>=6.4.4)
        if #available(macOS 27.3, *), let id = bundleID,
           !id.isEmpty, id != Bundle.main.bundleIdentifier,
           id != kAXTrustedCheckTargetAllApplications as String,
           id.range(of: "^[a-zA-Z0-9-]+(?:[.][a-zA-Z0-9-]+)*$", options: .regularExpression)?.upperBound == id.endIndex {
            return [kAXTrustedCheckOptionTargetBundleIdentifier as String: id,
                    kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        }
        #endif
        return nil
    }

    static let settingsBundleID = "com.apple.systempreferences"
    static let guideShownKey = "macSelectionAccessGuideShown.v1"

    enum Focus { case source, katMenu, settings, systemPanel, changed }
    enum Decision { case ready, unavailable, changed }

    static func isGuideRepeat(source: pid_t, active: pid_t?, bundleID: String?, regular: Bool) -> Bool {
        !regular || active == source || active == ProcessInfo.processInfo.processIdentifier ||
            bundleID == settingsBundleID
    }

    static func returnToSource(_ app: NSRunningApplication) {
        guard !app.isTerminated, !app.isHidden, app.activationPolicy == .regular,
              !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == settingsBundleID else { return }
        if app.activate(options: []) { return }
        // A background app may be refused cooperative activation. Only ask
        // Workspace to bring back the unique, already running source bundle.
        guard let id = app.bundleIdentifier, let url = app.bundleURL, url.isFileURL,
              NSRunningApplication.runningApplications(withBundleIdentifier: id) == [app],
              !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == settingsBundleID else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        configuration.allowsRunningApplicationSubstitution = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
    }

    struct Guidance {
        let show: (_ openSettings: Bool) -> Bool
        let granted: () -> Void
    }

    /// Keep a pending request local to this invocation. An accessibility answer
    /// is meaningful only for the target it was requested for, while in focus.
    static func resolve(
        allowPrompt: Bool,
        context: () -> Focus,
        check: (Bool) -> Bool,
        guide: Guidance? = nil,
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) }
    ) async -> Decision {
        let start = context()
        guard !Task.isCancelled, start == .source || start == .katMenu else { return .changed }
        if check(false) { return context() == start ? .ready : .changed }
        guard context() == start else { return .changed }
        guard allowPrompt else { return .unavailable }
        if check(true) { return context() == start ? .ready : .changed }

        // Give the native consent sheet priority. On 27.3 a request can also
        // just add Kat to Recently Requested without displaying any sheet.
        let deadline = ContinuousClock.now.advanced(by: .seconds(13))
        var sawSheet = false
        for tick in 1...48 {
            do { try await wait() } catch { return .changed }
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return .changed }
            switch context() {
            case .changed: return .changed
            case .systemPanel: sawSheet = true
            case .katMenu: return .unavailable
            case .settings:
                guard start == .source, let guide else { return .changed }
                return await followSettings(guide, open: false, context: context, check: check, wait: wait)
            case .source:
                if check(false) { return context() == .source ? .ready : .changed }
                if tick >= 5, !sawSheet, start == .source, context() == .source {
                    // After the one-time guide, expose the Settings button just as promptly.
                    guard let guide else { return .unavailable }
                    return await followSettings(guide, open: true, context: context, check: check, wait: wait)
                }
            }
        }
        return context() == .source ? .unavailable : .changed
    }

    /// System Settings and its confirmation sheets may temporarily own focus.
    /// No text is requested there. Return only after a fresh check in the source.
    static func followSettings(
        _ guide: Guidance, open: Bool, context: () -> Focus, check: (Bool) -> Bool,
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) }
    ) async -> Decision {
        guard !Task.isCancelled, guide.show(open) else { return .unavailable }
        let deadline = ContinuousClock.now.advanced(by: .seconds(90))
        var seenSettings = !open
        var attemptedReturn = false
        var backWithoutAccess = 0
        for tick in 1...360 {
            do { try await wait() } catch { return .changed }
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return .changed }
            switch context() {
            case .settings:
                seenSettings = true
                backWithoutAccess = 0
                if !attemptedReturn, check(false), !Task.isCancelled, context() == .settings {
                    attemptedReturn = true
                    guide.granted()
                }
            case .systemPanel: continue
            case .source:
                if check(false) { return context() == .source ? .ready : .changed }
                if seenSettings {
                    backWithoutAccess += 1
                    if backWithoutAccess >= 3 { return .changed }
                } else if tick >= 20 { return .unavailable }
            case .katMenu:
                if seenSettings || tick >= 20 { return .changed }
            case .changed: return .changed
            }
        }
        return .changed
    }

    static func check(bundleID: String, prompt: Bool) -> Bool {
        guard !prompt || canPrompt else { return false }
        if #available(macOS 27.3, *) {
            guard let options = scopedOptions(bundleID: bundleID, prompt: prompt) else { return false }
            return AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        // macOS 27.0–27.2: honor prior grants on shortcut use, never ask for new ones.
        return !prompt && AXIsProcessTrusted()
    }
}

@MainActor struct MacSelectionTarget {
    let app: NSRunningApplication
    let bundleID: String
    let name: String
    init?(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, !id.isEmpty, id != Bundle.main.bundleIdentifier,
              !app.isTerminated, app.processIdentifier > 0 else { return nil }
        if #available(macOS 27.3, *), MacSelectionAccess.scopedOptions(bundleID: id, prompt: false) == nil { return nil }
        self.app = app
        bundleID = id
        name = app.localizedName ?? id
    }
    var isCurrent: Bool {
        !app.isTerminated && app.bundleIdentifier == bundleID &&
            NSRunningApplication(processIdentifier: app.processIdentifier) == app
    }
    func check(prompt: Bool) -> Bool {
        isCurrent && MacSelectionAccess.check(bundleID: bundleID, prompt: prompt)
    }
}

/// Only the foreground selection is eligible. A pre-existing clipboard
/// value must never be treated as selected text.
@MainActor enum MacSelectedText {
    static func resolve(isCurrent: () -> Bool, read: () -> String?,
                        wait: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async -> String? {
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(720))
        for delay in [0, 60, 120] {
            guard !Task.isCancelled, isCurrent(), ContinuousClock.now < deadline else { return nil }
            if delay > 0 {
                do { try await wait(.milliseconds(delay)) } catch { return nil }
            }
            guard !Task.isCancelled, isCurrent(), ContinuousClock.now < deadline else { return nil }
            if let text = read(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return !Task.isCancelled && isCurrent() ? text : nil
            }
        }
        return nil
    }

    static func isNonemptyRange(_ value: CFTypeRef) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let ax = unsafeBitCast(value, to: AXValue.self)
        var range = CFRange()
        return AXValueGetType(ax) == .cfRange && AXValueGetValue(ax, .cfRange, &range)
            && range.location >= 0 && range.length > 0 && range.location <= Int.max - range.length
    }

    static func nonblank(_ value: Any?) -> String? {
        let string = (value as? String) ?? (value as? NSAttributedString)?.string
        guard let string, !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return string
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func node(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func belongs(_ element: AXUIElement, to pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    private static func string(_ element: AXUIElement, _ name: String, _ range: CFTypeRef) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, range, &value) == .success else { return nil }
        return nonblank(value)
    }

    private static func selection(_ element: AXUIElement, deadline: ContinuousClock.Instant) -> String? {
        let plain = nonblank(attribute(element, kAXSelectedTextAttribute))
        // Web views may provide stronger paragraph boundaries through the
        // attributed marker range than through AXSelectedText. Avoid extra
        // round trips for short selections and never read outside selection.
        if let plain, plain.count < 80 { return MacSelectionPayload.best(plain: plain, candidates: []) }
        var candidates: [String] = []
        if ContinuousClock.now < deadline, let marker = attribute(element, "AXSelectedTextMarkerRange") {
            if ContinuousClock.now < deadline, let text = string(element, "AXAttributedStringForTextMarkerRange", marker) { candidates.append(text) }
            if ContinuousClock.now < deadline, let text = string(element, "AXStringForTextMarkerRange", marker) { candidates.append(text) }
        }
        if ContinuousClock.now < deadline, let range = attribute(element, kAXSelectedTextRangeAttribute), isNonemptyRange(range) {
            if ContinuousClock.now < deadline, let text = string(element, kAXAttributedStringForRangeParameterizedAttribute, range) { candidates.append(text) }
            if ContinuousClock.now < deadline, let text = string(element, kAXStringForRangeParameterizedAttribute, range) { candidates.append(text) }
        }
        return MacSelectionPayload.best(plain: plain, candidates: candidates)
    }

    private static func focused(_ root: AXUIElement) -> AXUIElement? {
        // Chromium creates its native accessibility tree lazily when the role
        // of the application and rendering view is first queried.
        _ = attribute(root, kAXRoleAttribute)
        if let focus = node(root, kAXFocusedUIElementAttribute) { return focus }
        guard let window = node(root, kAXFocusedWindowAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(window, 0.1)
        return node(window, kAXFocusedUIElementAttribute)
    }

    static func isTelegram(_ bundle: String) -> Bool {
        ["ru.keepcoder.telegram", "com.tdesktop.telegram", "org.telegram.telegram"].contains(bundle.lowercased())
    }

    static func read(from app: NSRunningApplication, hitPoint: CGPoint? = nil) -> String? {
        guard !app.isTerminated, !IsSecureEventInputEnabled() else { return nil }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        let focus = focused(root)
        if let focus, attribute(focus, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return nil }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(200))
        func selectedAncestor(_ start: AXUIElement) -> String? {
            var element = start
            for _ in 0..<12 {
                guard !app.isTerminated, !IsSecureEventInputEnabled(), belongs(element, to: pid) else { return nil }
                AXUIElementSetMessagingTimeout(element, 0.1)
                let role = attribute(element, kAXRoleAttribute) as? String
                guard attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return nil }
                if role == "AXWebArea" { trace("web-focus") }
                if let text = selection(element, deadline: deadline) { trace("selection"); return text }
                guard ContinuousClock.now < deadline, role != kAXWindowRole, role != kAXApplicationRole,
                      let parent = node(element, kAXParentAttribute), !CFEqual(parent, element) else { break }
                element = parent
            }
            return nil
        }
        if let focus, let text = selectedAncestor(focus) { return text }
        // A chat can leave keyboard focus on the composer. Hit-test only the
        // original window, and still ask solely for selected text/ranges.
        if let point = hitPoint, ContinuousClock.now < deadline,
           let window = node(root, kAXFocusedWindowAttribute), belongs(window, to: pid) {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
               let hit, belongs(hit, to: pid), let owner = node(hit, kAXWindowAttribute), CFEqual(owner, window),
               let text = selectedAncestor(hit) { return text }
        }
        trace(focus == nil ? "no-focus" : "empty")
        return nil
    }

    /// Use the source application's enabled Command-C menu item. Never
    /// synthesize global input or activate another app to fetch a selection.
    static func copyTelegramSelection(in target: MacSelectionTarget) async -> String? {
        guard isTelegram(target.bundleID), !MacSelectionAccess.usesSelectionService,
              !Task.isCancelled, target.isCurrent, NSWorkspace.shared.frontmostApplication == target.app,
              !IsSecureEventInputEnabled(), target.check(prompt: false) else { return nil }
        let pid = target.app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.1)
        guard let window = node(root, kAXFocusedWindowAttribute), belongs(window, to: pid),
              let bar = node(root, kAXMenuBarAttribute), belongs(bar, to: pid) else { return nil }
        let focus = focused(root)
        func current() -> Bool {
            guard target.isCurrent, !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication == target.app,
                  let active = node(root, kAXFocusedWindowAttribute), CFEqual(window, active) else { return false }
            if let focus {
                guard belongs(focus, to: pid), let now = focused(root), CFEqual(focus, now),
                      attribute(focus, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { return false }
            }
            return true
        }
        guard current() else { return nil }
        let until = ContinuousClock.now.advanced(by: .milliseconds(350))
        func children(_ item: AXUIElement) -> [AXUIElement] {
            guard ContinuousClock.now < until, belongs(item, to: pid) else { return [] }
            AXUIElementSetMessagingTimeout(item, 0.08)
            var refs: CFArray?
            guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, 80, &refs) == .success else { return [] }
            return refs as? [AXUIElement] ?? []
        }
        for top in children(bar).dropFirst(2).prefix(6) {
            guard let menu = children(top).first else { continue }
            for item in children(menu) {
                guard ContinuousClock.now < until, belongs(item, to: pid) else { return nil }
                AXUIElementSetMessagingTimeout(item, 0.08)
                let key = attribute(item, kAXMenuItemCmdCharAttribute) as? String
                guard key?.lowercased() == "c" || (attribute(item, kAXMenuItemCmdVirtualKeyAttribute) as? Int) == kVK_ANSI_C,
                      attribute(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0,
                      attribute(item, kAXEnabledAttribute) as? Bool == true else { continue }
                guard current(), target.check(prompt: false) else { return nil }
                return await temporarySelection(on: .general, current: current) {
                    AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                }
            }
        }
        return nil
    }

    // Snapshot every representation or do nothing. Never take ownership of
    // concealed, transient or promised items. Only an observed fresh copy
    // from this bounded request can reach the translator.
    static func temporarySelection(on board: NSPasteboard, current: () -> Bool, copy: () -> Bool) async -> String? {
        let version = board.changeCount
        guard current(), !Task.isCancelled else { return nil }
        var previous: [NSPasteboardItem] = []
        var remaining = 64 * 1024 * 1024
        guard let items = board.pasteboardItems, let types = board.types,
              items.count <= 64, !items.isEmpty || types.isEmpty else { return nil }
        for item in items {
            let saved = NSPasteboardItem()
            guard !item.types.isEmpty, !item.types.contains(where: {
                let name = $0.rawValue.lowercased()
                return $0 == .fileURL || name.contains("concealed") || name.contains("transient") || name.contains("promise")
            }) else { return nil }
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining,
                      saved.setData(data, forType: type) else { return nil }
                remaining -= data.count
            }
            previous.append(saved)
        }
        let previousText = previous.first?.string(forType: .string)
        guard !Task.isCancelled, current(), board.changeCount == version, copy() else { return nil }
        for _ in 0..<18 where board.changeCount == version {
            // Complete the transaction even if the shortcut is cancelled.
            await withCheckedContinuation { resume in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { resume.resume() }
            }
        }
        let copied = board.changeCount
        guard copied == version &+ 1, current(), let copiedTypes = board.types,
              !copiedTypes.contains(.fileURL) else { return nil }
        let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
        if copiedTypes.contains(sourceType) {
            guard let source = board.string(forType: sourceType), isTelegram(source) else { return nil }
        }
        let result = nonblank(board.string(forType: .string))
        guard current(), board.changeCount == copied else { return nil }
        let cleared = board.clearContents()
        guard board.changeCount == cleared else { return nil }
        if !previous.isEmpty, !board.writeObjects(previous) {
            if let previousText, board.changeCount == cleared {
                board.setString(previousText, forType: .string)
            }
            return nil
        }
        return Task.isCancelled ? nil : result
    }

    static func matchesService(_ title: String, declarations: [[String: Any]]) -> Bool {
        declarations.contains { service in
            guard service["NSMessage"] as? String == "translateSelection",
                  let names = service["NSMenuItem"] as? [String: String] else { return false }
            return !title.isEmpty && names.values.contains(title)
        }
    }

    // Some programs only supply the selection through their Services menu.
    // Invoke Kat's own service in that process, without opening a context menu,
    // typing keystrokes or copying from the system pasteboard.
    static func askForSelection(in target: MacSelectionTarget) -> Bool {
        let pid = target.app.processIdentifier
        func active() -> Bool {
            !Task.isCancelled && target.isCurrent && !IsSecureEventInputEnabled()
                && NSWorkspace.shared.frontmostApplication == target.app
        }
        guard active(), target.check(prompt: false),
              let declarations = Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]] else { return false }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.12)
        guard let focus = focused(root), belongs(focus, to: pid) else { return false }
        AXUIElementSetMessagingTimeout(focus, 0.1)
        guard attribute(focus, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              let bar = node(root, kAXMenuBarAttribute), belongs(bar, to: pid) else { return false }
        let until = ContinuousClock.now.advanced(by: .milliseconds(330))
        func children(_ item: AXUIElement) -> [AXUIElement] {
            guard ContinuousClock.now < until, belongs(item, to: pid) else { return [] }
            AXUIElementSetMessagingTimeout(item, 0.08)
            var refs: CFArray?
            guard AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, 80, &refs) == .success else { return [] }
            return (refs as? [AXUIElement]) ?? []
        }
        // The application menu follows the Apple menu. Services can be
        // nested in a text category, so allow one additional submenu.
        let top = children(bar)
        guard top.count > 1, let menu = children(top[1]).first else { return false }
        func find(_ menu: AXUIElement, depth: Int) -> AXUIElement? {
            for item in children(menu) {
                guard ContinuousClock.now < until, belongs(item, to: pid) else { return nil }
                AXUIElementSetMessagingTimeout(item, 0.08)
                if let title = attribute(item, kAXTitleAttribute) as? String,
                   matchesService(title, declarations: declarations),
                   attribute(item, kAXEnabledAttribute) as? Bool == true { return item }
                if depth > 0, let submenu = children(item).first,
                   let match = find(submenu, depth: depth - 1) { return match }
            }
            return nil
        }
        guard let item = find(menu, depth: 2), active(),
              let now = focused(root), CFEqual(now, focus), active() else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    // Opt-in diagnostics never include text, window titles, URLs or app names.
    static func trace(_ stage: String) {
        guard ProcessInfo.processInfo.arguments.contains("--kat-selection-status") else { return }
        Logger(subsystem: "app.kattranslator", category: "Selection").notice("Selection \(stage, privacy: .public)")
    }
}

@MainActor final class MacQuickTranslationState: ObservableObject {
    enum MicrophonePhase: Equatable { case idle, starting, recording, finishing }
    enum MicrophoneRecovery { case permission, settings, consent }
    var source: String
    let manual: Bool
    @Published var draft = "" {
        didSet {
            // Voice commits the transcript while finishing. Only edits in
            // the idle editor invalidate a previously submitted request.
            guard manual, !loading, microphonePhase == .idle, draft != oldValue,
                  readyForFields || copied || error != nil || !choices.isEmpty else { return }
            source = ""
            if readyForFields { readyForFields = false }
            if copied { copied = false }
            if !choices.isEmpty { choices = [] }
            if error != nil { error = nil }
            if microphoneRecovery != nil { microphoneRecovery = nil }
        }
    }
    @Published var loading: Bool
    @Published var copied = false
    @Published var readyForFields = false
    @Published var error: String?
    @Published var choices: [SpeechLanguage] = []
    @Published var microphonePhase: MicrophonePhase = .idle
    @Published var microphoneRecovery: MicrophoneRecovery?
    @Published var microphoneElapsed: Double = 0
    @Published var requestingMicrophonePermission = false
    @Published var selection: LanguageSelection
    @Published var automaticSpeech: Bool
    @Published var languageSide: LanguageSide?
    let languageIndex: LanguageSearchIndex
    init(source: String, manual: Bool = false, selection: LanguageSelection = .init(automaticRequested: true),
         automaticSpeech: Bool = false, languageIndex: LanguageSearchIndex? = nil) {
        self.source = source; self.manual = manual; loading = !manual
        self.selection = selection; self.automaticSpeech = automaticSpeech
        self.languageIndex = languageIndex ?? LanguagePickerCatalogCache.index(model: .voxNexus,
            automatic: true, online: false, interfaceLanguage: L10n.language)
    }

    func reversedSelection(detected: SpeechLanguage?) -> LanguageSelection {
        // Auto displays the language of the completed input. Its stored
        // fallback can belong to a different conversation in the main window.
        if manual, readyForFields, error == nil, selection.automaticRequested,
           let detected, detected.rawValue != selection.targetID, detected.isEnabled {
            return LanguageSelection(sourceID: selection.targetID, targetID: detected.rawValue, automaticRequested: true)
        }
        var reversed = selection
        reversed.twoWay = false
        reversed.reverse()
        return reversed
    }

    func languageForReturn(query: String) -> String? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return nil }
        // A code such as "en" also matches other language names. Never
        // choose an arbitrary favorite for ambiguous partial input.
        if let code = languageIndex.rows.first(where: { $0.id.caseInsensitiveCompare(term) == .orderedSame }) {
            return code.id
        }
        let matches = languageIndex.matchingRows(query: term)
        if matches.count == 1 { return matches[0].id }
        let exact = matches.filter { languageIndex.exactMatch($0, query: term) }
        return exact.count == 1 ? exact[0].id : nil
    }
}

/// Separate compact-window settings. Missing preferences inherit the main
/// target but default to automatic recognition, never change main preferences.
@MainActor struct MacQuickWindowPreferences {
    static let languageKey = "macQuickTranslationLanguages"
    static let speakKey = "macQuickTranslationAutomaticSpeech"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func selection(fallback: LanguageSelection, selectedText: Bool = false) -> LanguageSelection {
        if let value = defaults.dictionary(forKey: Self.languageKey),
           let source = value["source"] as? String, let target = value["target"] as? String,
           let automatic = value["auto"] as? Bool {
            let saved = LanguageSelection(sourceID: source, targetID: target, automaticRequested: automatic)
            if saved.isAvailable { return saved }
        }
        // A system selection can arrive in either language of the main pair.
        // An explicit quick-window preference always wins. The empty editor
        // and dictation keep their independent automatic-source default.
        if selectedText, fallback.pair != nil { return fallback }
        return LanguageSelection(sourceID: fallback.sourceID, targetID: fallback.targetID, automaticRequested: true)
    }
    func save(_ selection: LanguageSelection) {
        guard selection.isAvailable else { return }
        defaults.set(["source": selection.sourceID, "target": selection.targetID, "auto": selection.automaticRequested], forKey: Self.languageKey)
    }
    func automaticSpeech(fallback: Bool) -> Bool { defaults.boolPreference(Self.speakKey, fallback: fallback) }
    func saveAutomaticSpeech(_ value: Bool) { defaults.set(value, forKey: Self.speakKey) }
    private func sizeKey(manual: Bool) -> String {
        manual ? "macQuickTranslationManualSize" : "macQuickTranslationSelectionSize"
    }
    func size(manual: Bool) -> NSSize? {
        guard let value = defaults.dictionary(forKey: sizeKey(manual: manual)),
              let width = value["width"] as? Double, let height = value["height"] as? Double,
              width.isFinite, height.isFinite, (100...16384).contains(width), (100...16384).contains(height) else { return nil }
        return NSSize(width: width, height: height)
    }
    /// Selected text starts with a new content-dependent size; typed input
    /// keeps the last deliberate input-window size.
    func initialSize(manual: Bool) -> NSSize? { manual ? size(manual: true) : nil }

    func saveSize(_ size: NSSize, manual: Bool) {
        guard size.width.isFinite, size.height.isFinite, (100...16384).contains(size.width), (100...16384).contains(size.height) else { return }
        defaults.set(["width": Double(size.width), "height": Double(size.height)], forKey: sizeKey(manual: manual))
    }

    /// Native resizing on a left/top edge changes the origin as well as the
    /// size. Save that deliberate move, but never a system display clamp.
    func commitLiveResize(before: NSRect, after: NSRect, manual: Bool, displayChanged: Bool,
                          persistSize: Bool = true) -> NSPoint? {
        guard !displayChanged, after.width.isFinite, after.height.isFinite,
              (100...16384).contains(after.width), (100...16384).contains(after.height),
              after.minX.isFinite, after.maxY.isFinite,
              abs(after.width - before.width) > 1 || abs(after.height - before.height) > 1 else { return nil }
        let topLeft = NSPoint(x: after.minX, y: after.maxY)
        if persistSize { saveSize(after.size, manual: manual) }
        if abs(after.minX - before.minX) > 1 || abs(after.maxY - before.maxY) > 1 {
            MacQuickPanelPosition(defaults: defaults).save(topLeft)
        }
        return topLeft
    }
}

/// App-local preference for the last *manual* window move. Automatic size
/// changes and initial pointer-based placement never overwrite it.
@MainActor struct MacQuickPanelPosition {
    static let key = "macQuickTranslationWindowTopLeft"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func read() -> NSPoint? {
        guard let value = defaults.dictionary(forKey: Self.key),
              let x = value["x"] as? Double, let y = value["y"] as? Double,
              x.isFinite, y.isFinite, abs(x) < 1_000_000, abs(y) < 1_000_000 else { return nil }
        return NSPoint(x: x, y: y)
    }
    func save(_ point: NSPoint) {
        guard point.x.isFinite, point.y.isFinite, abs(point.x) < 1_000_000, abs(point.y) < 1_000_000 else { return }
        defaults.set(["x": Double(point.x), "y": Double(point.y)], forKey: Self.key)
    }
    static func closestVisibleArea(to point: NSPoint, screens: [NSRect]) -> NSRect? {
        func distance(_ rect: NSRect) -> CGFloat {
            let x = max(rect.minX, min(point.x, rect.maxX))
            let y = max(rect.minY, min(point.y, rect.maxY))
            return (point.x - x) * (point.x - x) + (point.y - y) * (point.y - y)
        }
        return screens.filter { $0.width > 0 && $0.height > 0 }.min { distance($0) < distance($1) }
    }
    /// Choose from the current display snapshot, not the one present when
    /// the panel opened. The original anchor stays intact through a clamp.
    static func visibleArea(topLeft: NSPoint?, pointer: NSPoint, screens: [NSRect]) -> NSRect? {
        let reference: NSPoint
        if let position = topLeft { reference = NSPoint(x: position.x + 120, y: position.y - 60) }
        else { reference = pointer }
        return closestVisibleArea(to: reference, screens: screens)
    }
    static func frame(topLeft: NSPoint, visible: NSRect, size: NSSize) -> NSRect {
        let w = min(size.width, visible.width), h = min(size.height, visible.height)
        let x = max(visible.minX, min(topLeft.x, visible.maxX - w))
        let y = max(visible.minY, min(topLeft.y - h, visible.maxY - h))
        return NSRect(x:x, y:y, width:w, height:h)
    }
}

/// Native window dragging only over the noninteractive title region. Avoid
/// dragging on the text editor, result text, mic, copy or close buttons.
struct MacQuickDragArea: NSViewRepresentable {
    let start: () -> Void
    let finish: (Bool) -> Void
    final class Handle: NSView {
        var start: () -> Void = {}
        var finish: (Bool) -> Void = { _ in }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {
            guard let window = window as? MacQuickResizeWindow else { return }
            start()
            let moved = window.trackTitleDrag(start: event, cancelled: { [weak window] in window?.isVisible != true })
            finish(moved)
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.start = start; view.finish = finish }
}

/// A nonactivating and independently dismissible window. Mouse monitors are
/// installed only for the life of this visible panel and never read key events
/// or other application contents.
@MainActor final class MacQuickTranslationPanel: NSObject, NSWindowDelegate {
    private let state: MacQuickTranslationState
    private let pipeline: ConversationPipeline
    private let close: () -> Void
    private let choose: (SpeechLanguage) -> Void
    private let submit: () -> Void
    private let copy: () -> Void
    private let microphone: () -> Void
    private let recover: () -> Void
    private let selectLanguage: (LanguageSide, String) -> Void
    private let swapLanguages: () -> Void
    private let toggleSpeech: () -> Void
    private let preferences: MacQuickWindowPreferences
    private var panel: NSPanel?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var resizing: Set<AnyCancellable> = []
    private var anchor = NSPoint.zero
    private var visibleArea = NSRect.zero
    private var topLeft: NSPoint?
    private var dragStartFrame: NSRect?
    private var resizeStartFrame: NSRect?
    private var displayChangedDuringGesture = false
    private var savedSize: NSSize?
    private var position: MacQuickPanelPosition { MacQuickPanelPosition(defaults: preferences.defaults) }

    init(state: MacQuickTranslationState, pipeline: ConversationPipeline,
         close: @escaping () -> Void, choose: @escaping (SpeechLanguage) -> Void,
         submit: @escaping () -> Void, copy: @escaping () -> Void,
         microphone: @escaping () -> Void = {}, recover: @escaping () -> Void = {},
         selectLanguage: @escaping (LanguageSide, String) -> Void = { _, _ in },
         swapLanguages: @escaping () -> Void = {}, toggleSpeech: @escaping () -> Void = {},
         preferences: MacQuickWindowPreferences? = nil) {
        self.state = state; self.pipeline = pipeline
        self.close = close; self.choose = choose; self.submit = submit; self.copy = copy
        self.microphone = microphone; self.recover = recover
        self.selectLanguage = selectLanguage; self.swapLanguages = swapLanguages
        self.toggleSpeech = toggleSpeech; self.preferences = preferences ?? MacQuickWindowPreferences()
        super.init()
    }

    static let windowStyle: NSWindow.StyleMask = [.borderless, .nonactivatingPanel, .resizable]

    enum KeyAction: Equatable { case close, back, submit, stopRecording, consume }

    static func keyAction(_ code: UInt16, modifiers: NSEvent.ModifierFlags, repeated: Bool,
                          markedText: Bool, state: MacQuickTranslationState) -> KeyAction? {
        // The input method owns both Return (commit) and Escape (discard)
        // while composing text in the editor or in the language search field.
        guard !markedText else { return nil }
        if code == 53 {
            if repeated { return .consume }
            return state.languageSide == nil ? .close : .back
        }
        guard state.manual, state.languageSide == nil, code == 36 || code == 76,
              modifiers.intersection([.shift, .control, .option, .command]).isEmpty else { return nil }
        guard !repeated, !state.loading else { return .consume }
        switch state.microphonePhase {
        case .idle: return .submit
        case .recording: return .stopRecording
        case .starting, .finishing: return .consume
        }
    }

    static func placement(pointer: NSPoint, visible: NSRect, size: NSSize) -> NSRect {
        let w = min(size.width, visible.width), h = min(size.height, visible.height)
        let x = max(visible.minX, min(pointer.x - w / 2, visible.maxX - w))
        let below = pointer.y - h - 14
        let y = below >= visible.minY ? below : min(pointer.y + 14, visible.maxY - h)
        return NSRect(x: x, y: max(visible.minY, min(y, visible.maxY - h)), width: w, height: h)
    }

    /// The editor gets the flexible remainder. A short empty input keeps a
    /// compact default; long results scroll independently when manually sized.
    static func contentHeight(manual: Bool, draft: String, result: String, choices: Int, width: CGFloat,
                              extra: CGFloat = 0) -> CGFloat {
        func textHeight(_ text: String, font: NSFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            return ceil((text as NSString).boundingRect(
                with: NSSize(width: max(80, width - 32), height: 4096),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]).height)
        }
        let editor = manual ? max(76, min(160, textHeight(draft, font: .systemFont(ofSize: 16)) + 18)) : 0
        let body = choices > 0 ? CGFloat(choices * 32 + 28) : result.isEmpty ? 0 : max(52, textHeight(result, font: .systemFont(ofSize: 16)) + 12)
        return min(manual ? 440 : 340, max(manual ? 216 : 150,
            (manual ? 140 : 98) + editor + body + extra))
    }

    /// Select a readable width for the completed translation and reserve the
    /// remainder for the actual text. Long documents use a scroll view once
    /// the work area is exhausted, rather than overflowing the screen.
    static func automaticSelectionSize(result: String, visible: NSRect, diagnosticHeight: CGFloat = 0,
                                       textHeightMultiplier: CGFloat = 1, minimumHeight: CGFloat = 146) -> NSSize {
        let baseMinimum = minimumSize(manual: false, hasResult: !result.isEmpty, pickingLanguage: false)
        let minimum = NSSize(width: baseMinimum.width, height: max(baseMinimum.height, minimumHeight))
        let maximumWidth = min(visible.width, max(minimum.width, min(900, visible.width * 0.82)))
        let maximumHeight = min(visible.height, max(minimum.height, visible.height - 12))
        guard !result.isEmpty else {
            return constrainedSize(NSSize(width: min(420, maximumWidth), height: 150), minimum: minimum, visible: visible)
        }
        let font = NSFont.systemFont(ofSize: 16)
        let widths = Set([350.0, 420, 520, 640, 760, 880, maximumWidth].map { min($0, maximumWidth) }).sorted()
        func height(_ width: CGFloat) -> CGFloat {
            let measured = (result as NSString).boundingRect(
                with: NSSize(width: max(80, width - 34), height: max(4096, visible.height * 4)),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
            // Title, language buttons, spacings, container padding and a small
            // measure tolerance. No artificial 340-point cap for selected text.
            return max(minimum.height, ceil(measured.height * max(1, textHeightMultiplier)) + 126 + max(0, diagnosticHeight))
        }
        var best = NSSize(width: maximumWidth, height: maximumHeight)
        for width in widths {
            let desiredHeight = height(width)
            if width == maximumWidth || desiredHeight <= min(maximumHeight, max(280, width * 1.08)) {
                best = NSSize(width: width, height: min(maximumHeight, desiredHeight))
                break
            }
        }
        return constrainedSize(best, minimum: minimum, visible: visible)
    }

    /// Reserve readable draft space before the first translated token, based
    /// on the already selected original, including its line/paragraph breaks.
    /// No model call or changing provisional prefix participates in this size.
    static func estimatedSelectionSize(source: String, visible: NSRect, diagnosticHeight: CGFloat = 0) -> NSSize {
        let bounded = String(source.prefix(4097))
        let sample = String(bounded.prefix(4096))
        let scalars = sample.unicodeScalars
        let eastAsian = scalars.filter { (0x3400...0x9fff).contains($0.value) ||
            (0x3040...0x30ff).contains($0.value) || (0xac00...0xd7af).contains($0.value) }.count
        let expansion: CGFloat = eastAsian * 3 >= max(1, scalars.count) ? 2.2 : 1.45
        return automaticSelectionSize(result: sample, visible: visible, diagnosticHeight: diagnosticHeight + 26,
            textHeightMultiplier: bounded.count > 4096 ? 4 : expansion, minimumHeight: 220)
    }

    static func minimumSize(manual: Bool, hasResult: Bool, pickingLanguage: Bool) -> NSSize {
        NSSize(width: 350, height: pickingLanguage ? 300 : manual ? (hasResult ? 272 : 216) : 146)
    }
    static func constrainedSize(_ desired: NSSize, minimum: NSSize, visible: NSRect) -> NSSize {
        NSSize(width: min(visible.width, max(minimum.width, desired.width)),
               height: min(visible.height, max(minimum.height, desired.height)))
    }
    // A provisional stream can publish hundreds of prefixes. They share
    // one fixed layout until the translation is committed.
    struct LayoutKey: Equatable {
        let picker: Bool
        let error: String?
        let choices: Int
        let hasResult: Bool
        let finalText: String?
        let diagnostics: CGFloat

        @MainActor init(state: MacQuickTranslationState, fields: ConversationFields, technical: Bool) {
            picker = state.languageSide != nil
            error = state.error
            choices = state.choices.count
            hasResult = !state.manual || error != nil || choices != 0 || state.loading ||
                (state.readyForFields && !fields.displayedTranslation.isEmpty)
            finalText = state.readyForFields && fields.isCompletedTranslation ? fields.translatedText : nil
            diagnostics = technical ? (finalText != nil && fields.timing?.networkTiming == nil ? 44 : 104) : 0
        }
    }
    private var lastLayout: LayoutKey?
    private var resizePending = false
    private var layout: LayoutKey {
        LayoutKey(state: state, fields: pipeline.quickFields,
                  technical: UserDefaults.standard.bool(forKey: "showTechnicalInfo"))
    }
    private var minimumSize: NSSize {
        let key = layout
        return Self.minimumSize(manual: state.manual, hasResult: key.hasResult, pickingLanguage: key.picker)
    }

    // Keep size calculation separate from frame placement. Swift 6.4.4's
    // Release DCE pass crashes when the two nested optional calculations are combined.
    @inline(never) private func desiredSize() -> NSSize {
        let minimum = minimumSize
        let available = visibleArea
        if let stored = savedSize {
            return Self.constrainedSize(stored, minimum: minimum, visible: available)
        }
        let width = min(max(minimum.width, 420), available.width)
        if state.languageSide != nil {
            // Keep the current width and usable height when entering the
            // inline language list; avoid jumping back to a compact frame.
            let previous = panel?.frame.size ?? NSSize(width: width, height: 390)
            return Self.constrainedSize(NSSize(width: previous.width, height: max(390,previous.height)),
                                        minimum: minimum, visible: available)
        }
        if state.manual {
            // Grow once for the completed result. Typing and provisional
            // updates keep the editor stable. Explicit sizes win above.
            let key = layout
            let height: CGFloat
            if key.finalText != nil || key.error != nil || key.choices > 0 {
                let original = key.finalText == nil ? state.draft : pipeline.quickFields.sourceText
                height = Self.contentHeight(manual: true, draft: original, result: key.error ?? key.finalText ?? "",
                    choices: key.choices, width: width, extra: key.diagnostics)
            } else {
                height = minimum.height
            }
            return Self.constrainedSize(NSSize(width: width, height: height), minimum: minimum, visible: available)
        }
        if state.error != nil || !state.choices.isEmpty {
            let height = Self.contentHeight(manual: false, draft: "", result: state.error ?? "",
                choices: state.choices.count, width: width, extra: UserDefaults.standard.bool(forKey: "showTechnicalInfo") ? 22 : 0)
            return Self.constrainedSize(NSSize(width: width, height: height), minimum: minimum, visible: available)
        }
        let technical = UserDefaults.standard.bool(forKey: "showTechnicalInfo")
        if state.readyForFields && pipeline.quickFields.isCompletedTranslation {
            let diagnosticHeight: CGFloat = technical ? (pipeline.quickFields.timing?.networkTiming == nil ? 44 : 104) : 0
            return Self.automaticSelectionSize(result: pipeline.quickFields.translatedText, visible: available,
                                               diagnosticHeight: diagnosticHeight)
        }
        return Self.estimatedSelectionSize(source: state.source, visible: available, diagnosticHeight: technical ? 104 : 0)
    }

    private func preferredFrame() -> NSRect {
        let size = desiredSize()
        let visible = visibleArea
        if let origin = topLeft {
            return MacQuickPanelPosition.frame(topLeft: origin, visible: visible, size: size)
        }
        return Self.placement(pointer: anchor, visible: visible, size: size)
    }

    private func beginResize(_ window: NSWindow) {
        guard window === panel else { return }
        displayChangedDuringGesture = false
        resizeStartFrame = window.frame
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        beginResize(window)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        finishResize(window)
    }

    private func finishResize(_ window: NSWindow) {
        guard window === panel, let before = resizeStartFrame else { resizeStartFrame = nil; return }
        resizeStartFrame = nil
        let actual = window.frame
        if let position = preferences.commitLiveResize(before: before, after: actual,
                manual: state.manual, displayChanged: displayChangedDuringGesture, persistSize: state.manual) {
            savedSize = actual.size
            topLeft = position
        }
        resizeToContent()
    }

    private func resizeEdge(_ window: MacQuickResizeWindow, edge: MacQuickResizeEdge, event: NSEvent) {
        guard window === panel, resizeStartFrame == nil, dragStartFrame == nil else { return }
        refreshVisibleArea()
        beginResize(window)
        window.trackResize(edge, start: event, minimum: minimumSize, visible: visibleArea,
                           cancelled: { [weak self, weak window] in
                               guard let self, let window else { return true }
                               return self.panel !== window || self.displayChangedDuringGesture
                           })
        finishResize(window)
    }

    private func beginDrag() {
        displayChangedDuringGesture = false
        dragStartFrame = panel?.frame
    }

    private func finishDrag(_ moved: Bool) {
        guard let panel, let before = dragStartFrame else { dragStartFrame = nil; return }
        dragStartFrame = nil
        let actual = panel.frame
        if moved && !displayChangedDuringGesture && (abs(actual.minX - before.minX) > 1 || abs(actual.maxY - before.maxY) > 1) {
            let moved = NSPoint(x: actual.minX, y: actual.maxY)
            visibleArea = panel.screen?.visibleFrame ?? MacQuickPanelPosition.closestVisibleArea(
                to: NSPoint(x:actual.midX,y:actual.midY), screens:NSScreen.screens.map(\.visibleFrame)) ?? visibleArea
            topLeft = moved
            position.save(moved)
        } else if !moved && state.languageSide != nil {
            // A click in the free header dismisses the inline picker, not Kat.
            state.languageSide = nil
        }
        resizeToContent()
    }

    private func screenParametersChanged() {
        if dragStartFrame != nil || resizeStartFrame != nil {
            // A system relocation mid-gesture is not a user preference.
            displayChangedDuringGesture = true
            return
        }
        resizeToContent()
    }

    private func refreshVisibleArea() {
        if let area = MacQuickPanelPosition.visibleArea(topLeft: topLeft, pointer: anchor,
                screens: NSScreen.screens.map(\.visibleFrame)) {
            visibleArea = area
        }
    }

    private func updateNativeSizeLimits(_ window: NSWindow) {
        let minimum = minimumSize
        window.maxSize = visibleArea.size
        window.minSize = NSSize(width: min(minimum.width, visibleArea.width),
                                height: min(minimum.height, visibleArea.height))
    }

    private func scheduleResize() {
        guard !resizePending else { return }
        resizePending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.resizePending = false
            guard self.panel != nil, self.layout != self.lastLayout else { return }
            self.resizeToContent()
        }
    }

    private func resizeToContent() {
        guard let panel, !panel.inLiveResize, dragStartFrame == nil, resizeStartFrame == nil else { return }
        lastLayout = layout
        refreshVisibleArea()
        updateNativeSizeLimits(panel)
        let frame = preferredFrame()
        if panel.frame != frame {
            panel.setFrame(frame, display: true, animate: false)
            // Never reuse a stale pre-clamp origin on a later content change.
            topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        }
    }

    func bringForward() {
        panel?.makeKeyAndOrderFront(nil)
    }

    func present() {
        savedSize = preferences.initialSize(manual: state.manual)
        anchor = NSEvent.mouseLocation
        visibleArea = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: anchor.x - 210, y: anchor.y - 260, width: 420, height: 260)
        if let saved = position.read() { topLeft = saved }
        refreshVisibleArea()
        let frame = preferredFrame()
        // Pointer placement is initial only. Subsequent language/translation
        // changes anchor the actual visible top-left, not the original pointer.
        // Clamping here does not overwrite the user's saved preference.
        topLeft = NSPoint(x: frame.minX, y: frame.maxY)
        let window = MacQuickResizeWindow(contentRect: frame, styleMask: Self.windowStyle,
                                  backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isFloatingPanel = true
        window.isMovable = true
        window.becomesKeyOnlyIfNeeded = !state.manual
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.title = L10n.text("Перевод")
        window.identifier = NSUserInterfaceItemIdentifier("kat.selection.result")
        // SwiftUI fills the resized content; the AppKit surface owns the
        // entire perimeter even when a borderless native panel only has a corner grip.
        let host = NSHostingView(rootView: MacQuickTranslationView(
            state: state, pipeline: pipeline, close: close, choose: choose, submit: submit, copy: copy,
            dragStart: { [weak self] in self?.beginDrag() }, dragEnd: { [weak self] moved in self?.finishDrag(moved) },
            microphone: microphone, recover: recover, selectLanguage: selectLanguage,
            swapLanguages: swapLanguages, toggleSpeech: toggleSpeech))
        host.sizingOptions = []
        window.contentView = MacQuickResizeSurface(content: host)
        window.resizeEdge = { [weak self, weak window] edge, event in
            guard let self, let window else { return }
            self.resizeEdge(window, edge: edge, event: event)
        }
        panel = window
        window.delegate = self
        updateNativeSizeLimits(window)
        window.setFrame(frame, display: false)
        // ObservableObject publishes before mutation. Defer one main-actor
        // turn so geometry uses the new text, and drop work after dismissal.
        lastLayout = layout
        state.objectWillChange.sink { [weak self] _ in
            self?.scheduleResize()
        }.store(in: &resizing)
        pipeline.$quickFields.dropFirst().sink { [weak self] _ in
            self?.scheduleResize()
        }.store(in: &resizing)
        state.$languageSide.sink { [weak self, weak window] side in
            guard let self, let window else { return }
            if side != nil {
                window.becomesKeyOnlyIfNeeded = false
                window.makeKeyAndOrderFront(nil)
            } else {
                window.becomesKeyOnlyIfNeeded = !self.state.manual
            }
        }.store(in: &resizing)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.screenParametersChanged() }
            }.store(in: &resizing)
        // Delivery never activates Kat or its normal window.
        if state.manual { window.makeKeyAndOrderFront(nil) }
        else { window.orderFrontRegardless() }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self, weak window] event in
            let handled = MainActor.assumeIsolated {
                guard let self, let window, self.panel === window else { return false }
                if event.type == .keyDown {
                    guard event.window === window, [36, 53, 76].contains(event.keyCode),
                          let action = Self.keyAction(event.keyCode, modifiers: event.modifierFlags,
                              repeated: event.isARepeat, markedText: (window.firstResponder as? NSTextView)?.hasMarkedText() == true,
                              state: self.state) else { return false }
                    switch action {
                    case .close: self.close()
                    case .back: self.state.languageSide = nil
                    case .submit: self.submit()
                    case .stopRecording: self.microphone()
                    case .consume: break
                    }
                    return true
                } else if event.window !== window && !self.state.requestingMicrophonePermission {
                    self.close()
                }
                return false
            }
            return handled ? nil : event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self, weak window] _ in
            let click = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self, let window, self.panel === window,
                      !self.state.requestingMicrophonePermission else { return }
                if !window.frame.contains(click) { self.close() }
            }
        }
    }

    func dismiss() {
        resizing.removeAll()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        panel?.delegate = nil
        panel?.orderOut(nil); panel?.close(); panel = nil
    }
}

struct MacQuickTranslationView: View {
    @ObservedObject var state: MacQuickTranslationState
    @ObservedObject var pipeline: ConversationPipeline
    let close: () -> Void
    let choose: (SpeechLanguage) -> Void
    let submit: () -> Void
    let copy: () -> Void
    var dragStart: () -> Void = {}
    var dragEnd: (Bool) -> Void = { _ in }
    var microphone: () -> Void = {}
    var recover: () -> Void = {}
    var selectLanguage: (LanguageSide, String) -> Void = { _, _ in }
    var swapLanguages: () -> Void = {}
    var toggleSpeech: () -> Void = {}
    @FocusState private var inputFocused: Bool
    @FocusState private var languageFocused: Bool
    @State private var languageQuery = ""
    @AppStorage("favoriteTranslationLanguages") private var favoriteIDs = ""
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false

    private var fields: ConversationFields { state.readyForFields ? pipeline.quickFields : ConversationFields() }
    private var translation: String { fields.displayedTranslation }
    private var showingDictation: Bool {
        state.microphonePhase == .recording || state.microphonePhase == .finishing
    }
    private var diagnosticSource: String { fields.sourceText.isEmpty ? state.source : fields.sourceText }
    @ViewBuilder private var paragraphDiagnostics: some View {
        if showTechnicalInfo, !diagnosticSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let inputCount = ParagraphTranslation.nonemptyLineCount(in: diagnosticSource)
            let outputCount = fields.isCompletedTranslation ? String(ParagraphTranslation.nonemptyLineCount(in: fields.translatedText)) : "—"
            Text(L10n.text("Абзацы: \(inputCount) → \(outputCount)"))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier("kat.quick.paragraphs")
        }
    }
    private var canSubmit: Bool {
        !state.loading && state.microphonePhase == .idle &&
            state.draft.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
    private var canChooseLanguage: Bool { !state.loading && state.microphonePhase == .idle }

    private func languageButton(_ side: LanguageSide) -> some View {
        let source = side == .source
        let auto = source && state.selection.automaticRequested
        let resolved = source ? fields.resolvedSource : fields.resolvedTarget
        let chosen = source ? state.selection.sourceID : state.selection.targetID
        let id = state.selection.pair == nil ? chosen : (resolved?.rawValue ?? chosen)
        let detected = auto && state.readyForFields ? fields.resolvedSource : nil
        let title = auto ? L10n.text("Авто") : TranslationLanguage.name(id)
        return Button {
            languageQuery = ""; state.languageSide = side
        } label: {
            HStack(spacing: 5) {
                if let detected { LanguageFlagBadge(languageID: detected.rawValue, compact: true) }
                else if auto { Image(systemName: "globe").frame(width: 24) }
                else { LanguageFlagBadge(languageID: id, compact: true) }
                Text(title).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain)
            .disabled(!canChooseLanguage)
            .accessibilityLabel(source ? L10n.text("Выбрать исходный язык") : L10n.text("Выбрать язык перевода"))
            .accessibilityValue(auto ? "auto" : id)
            .accessibilityIdentifier(source ? "kat.quick.source" : "kat.quick.target")
    }

    private var languageBar: some View {
        HStack(spacing: 8) {
            languageButton(.source)
            Button(action: swapLanguages) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 15, weight: .medium))
                    .frame(width: 30, height: 32)
            }.buttonStyle(.borderless).disabled(!canChooseLanguage)
                .help(L10n.text("Поменять языки местами"))
                .accessibilityLabel(L10n.text("Поменять языки местами"))
                .accessibilityIdentifier("kat.quick.swap")
            languageButton(.target)
        }
    }

    private func languageRow(_ row: LanguageSearchIndex.Row, side: LanguageSide) -> some View {
        let selected = side == .source
            ? !state.selection.automaticRequested && row.id == state.selection.sourceID
            : row.id == state.selection.targetID
        return Button { selectLanguage(side, row.id) } label: {
            HStack(spacing: 8) {
                LanguageFlagBadge(languageID: row.id, compact: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.body).lineLimit(2)
                    if row.nativeName != row.title {
                        Text(row.nativeName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if selected { Image(systemName: "checkmark").foregroundStyle(KatTheme.accent) }
            }.padding(.horizontal, 8).padding(.vertical, 5).frame(minHeight: 34)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("kat.quick.language." + row.id)
    }

    private func languageList(_ side: LanguageSide) -> some View {
        let groups = state.languageIndex.groups(query: languageQuery, favoriteIDs: Set(favoriteIDs.split(separator: ",").map(String.init)))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("Название или код языка"), text: $languageQuery)
                    .textFieldStyle(.plain).focused($languageFocused)
                    .onSubmit {
                        guard state.languageSide == side,
                              let id = state.languageForReturn(query: languageQuery) else { return }
                        selectLanguage(side, id)
                    }
                    .accessibilityIdentifier("kat.quick.language.search")
            }.padding(9).background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if side == .source && languageQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button { selectLanguage(.source, "auto") } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "globe").frame(width: 24)
                                Text(L10n.text("Авто"))
                                Spacer()
                                if state.selection.automaticRequested { Image(systemName: "checkmark").foregroundStyle(KatTheme.accent) }
                            }.padding(8).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("kat.quick.language.auto")
                        Divider()
                    }
                    if groups.favorites.isEmpty && groups.others.isEmpty {
                        Text(L10n.text("Языки не найдены")).foregroundStyle(.secondary)
                            .padding(8).accessibilityIdentifier("kat.quick.language.empty")
                    }
                    if !groups.favorites.isEmpty {
                        Text(L10n.text("Избранные")).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 4)
                        ForEach(groups.favorites) { languageRow($0, side: side) }
                    }
                    if !groups.others.isEmpty {
                        Text(L10n.text("Все языки")).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 4)
                        ForEach(groups.others) { languageRow($0, side: side) }
                    }
                }
            }.frame(maxHeight: .infinity)
        }.onAppear { languageFocused = true }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if showingDictation {
                // Keep the editable draft intact until the capture finishes.
                if fields.sourceText.isEmpty {
                    Text(state.microphonePhase == .recording ? L10n.text("Запись речи") : L10n.text("Подготовка…"))
                        .font(.system(size: 16)).foregroundStyle(.secondary)
                        .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    liveText(fields.sourceText).padding(10)
                        .accessibilityIdentifier("kat.quick.dictation.original")
                }
            } else {
                TextEditor(text: $state.draft)
                    .font(.system(size: 16)).scrollContentBackground(.hidden)
                    .padding(6).focused($inputFocused)
                    .disabled(state.loading || state.microphonePhase != .idle)
                    .accessibilityIdentifier("kat.quick.input")
                if state.draft.isEmpty {
                    Text(L10n.text("Введите текст")).font(.system(size: 16)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.vertical, 10).allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }.frame(minHeight: 70, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.80), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12), lineWidth: 1).allowsHitTesting(false) }
            .layoutPriority(1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if state.languageSide != nil {
                    Button { state.languageSide = nil } label: { Image(systemName: "chevron.left").font(.headline) }
                        .buttonStyle(.borderless).help(L10n.text("Назад")).accessibilityLabel(L10n.text("Назад"))
                }
                HStack(spacing: 8) {
                    Text(state.languageSide == .source ? L10n.text("Исходный язык") :
                        state.languageSide == .target ? L10n.text("Язык перевода") : L10n.text("Перевод")).font(.headline).lineLimit(1)
                    Spacer(minLength: 4)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 34)
                    .overlay { MacQuickDragArea(start: dragStart, finish: dragEnd).accessibilityHidden(true) }
                if state.languageSide == nil {
                    Button(action: toggleSpeech) {
                        Image(systemName: state.automaticSpeech ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(state.automaticSpeech ? KatTheme.accent : Color.secondary)
                            .frame(width: 28, height: 28)
                    }.buttonStyle(.plain)
                        .disabled(state.loading && !fields.isCompletedTranslation)
                        .help(L10n.text("Автоматически озвучивать"))
                        .accessibilityLabel(L10n.text("Автоматически озвучивать"))
                        .accessibilityAddTraits(state.automaticSpeech ? .isSelected : [])
                        .accessibilityIdentifier("kat.quick.speech")
                }
                if state.languageSide == nil, state.copied {
                    Image(systemName: "checkmark").foregroundStyle(KatTheme.accent)
                        .help(L10n.text("Скопировано")).accessibilityLabel(L10n.text("Скопировано"))
                }
                if state.languageSide == nil, fields.isCompletedTranslation {
                    Button(action: copy) { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Копировать"))
                    .accessibilityLabel(L10n.text("Копировать"))
                }
                Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.borderless)
                    .help(L10n.text("Закрыть"))
                    .accessibilityLabel(L10n.text("Закрыть"))
            }
            if let side = state.languageSide {
                languageList(side)
            } else {
                languageBar
                if state.manual { editor }
                resultContent
                if state.manual {
                    HStack(spacing: 8) {
                    if state.microphonePhase == .recording {
                        Label(String(format:"%02d:%02d",Int(state.microphoneElapsed)/60,Int(state.microphoneElapsed)%60),
                              systemImage:"waveform").font(.caption.monospacedDigit()).foregroundStyle(.red)
                            .accessibilityLabel(L10n.text("Запись речи"))
                    } else if state.microphonePhase == .starting {
                        ProgressView().controlSize(.small)
                        Text(L10n.text("Подготовка…")).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("⌘V · Enter").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(L10n.text("Вставьте текст сочетанием ⌘V и нажмите Enter для перевода."))
                    }
                    Spacer(minLength: 4)
                    Button(action: microphone) {
                        Image(systemName: state.microphonePhase == .recording ? "stop.fill" : "mic.fill")
                            .font(.system(size:16,weight:.semibold))
                            .foregroundStyle(state.microphonePhase == .recording ? .white : KatTheme.accent)
                            .frame(width:36,height:32)
                            .background(state.microphonePhase == .recording ? Color.red : Color.primary.opacity(0.08),
                                        in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain)
                        .disabled(state.loading || state.microphonePhase == .starting)
                        .opacity(state.loading || state.microphonePhase == .starting ? 0.4 : 1)
                        .help(state.microphonePhase == .recording ? L10n.text("Завершить запись") : L10n.text("Начать запись"))
                        .accessibilityLabel(state.microphonePhase == .recording ? L10n.text("Завершить запись") : L10n.text("Начать запись"))
                        .accessibilityIdentifier("kat.quick.microphone")
                    Button(action: submit) {
                        Text(L10n.text("Перевести")).font(.body.weight(.medium))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(KatTheme.accent, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                        .opacity(canSubmit ? 1 : 0.4)
                        .disabled(!canSubmit)
                        .accessibilityIdentifier("kat.quick.translate")
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if state.languageSide != nil {
                Color.clear.contentShape(Rectangle()).onTapGesture { state.languageSide = nil }
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.13), lineWidth: 1).allowsHitTesting(false) }
        .tint(KatTheme.accent)
        .onAppear { if state.manual { inputFocused = true } }
        .onChange(of: state.languageSide) { _, side in
            if side == nil && state.manual && !state.loading && state.microphonePhase == .idle { inputFocused = true }
        }
        .onChange(of: state.loading) { _, busy in if state.manual && !busy && state.microphonePhase == .idle && state.languageSide == nil { inputFocused = true } }
        .onChange(of: state.microphonePhase) { _, phase in
            if state.manual && phase == .idle && !state.loading && state.languageSide == nil { inputFocused = true }
        }
        .onExitCommand { if state.languageSide != nil { state.languageSide = nil } else { close() } }
        .accessibilityIdentifier("kat.selection.result.content")
    }

    // Every new phrase stays visible in the compact panel. Keep both
    // panes read-only and unselectable until the final result is committed.
    private func liveText(_ text: String) -> some View {
        ScrollView {
            Text(text).font(.system(size: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.disabled)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }

    @ViewBuilder private var resultContent: some View {
            if let error = state.error {
                VStack(alignment:.leading,spacing:8) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            paragraphDiagnostics
                            Text(error).font(.body).foregroundStyle(.secondary).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let recovery = state.microphoneRecovery {
                        Button(action:recover) {
                            switch recovery {
                            case .consent: Text(L10n.text("Разрешить отправку текста речи в ChatGPT"))
                            case .permission: Text(L10n.text("Открыть настройки доступа…"))
                            case .settings: Text(L10n.text("Настройки"))
                            }
                        }.buttonStyle(.bordered).accessibilityIdentifier("kat.quick.microphone.recovery")
                    }
                }
            } else if !state.choices.isEmpty {
                Text(L10n.text("Выберите язык")).font(.body)
                ForEach(state.choices, id: \.self) { language in
                    Button(TranslationLanguage.name(language.rawValue)) { choose(language) }
                        .buttonStyle(.bordered)
                }
                Spacer(minLength: 0)
            } else if showingDictation, !fields.isCompletedTranslation, !translation.isEmpty {
                liveText(translation)
                    .frame(minHeight: 44, maxHeight: .infinity).layoutPriority(1)
                    .accessibilityIdentifier("kat.quick.dictation.translation")
            } else if !translation.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        paragraphDiagnostics
                        if showTechnicalInfo, let timing = fields.timing {
                            TranslationTimingView(timing: timing, identifier: "kat.quick.timing")
                        }
                        if fields.isProvisionalText {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(L10n.text("Предварительный перевод")).font(.caption).foregroundStyle(.secondary)
                            }.accessibilityIdentifier("kat.quick.online.preview")
                            Text(translation).font(.title3)
                        } else {
                            Text(translation).font(.title3).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 44, maxHeight: .infinity).layoutPriority(1)
            } else if state.loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(pipeline.stage.isEmpty ? L10n.text("Перевод") : pipeline.stage)
                        .font(.body).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: state.manual ? 24 : .infinity, alignment: .center)
            } else if !state.manual {
                Spacer(minLength: 0)
            }
    }
}
