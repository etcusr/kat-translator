import AppKit
import ApplicationServices
import Carbon
import OSLog
import Security
import Combine
import OfflineCore

@MainActor final class MacIntegration: NSObject, ObservableObject {
    private weak var model: AppModel?
    private let hotkeys = MacGlobalHotkeys()
    private var task: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private var lastExternalApp: NSRunningApplication?
    private var capture: ScreenRegionCapture?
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
    init(model: AppModel) { self.model = model; super.init() }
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
        permissionTask?.cancel(); permissionTask = nil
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
        case .clipboardText: clipboardText()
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
        guard !MacSelectionAccess.usesSelectionService else { return }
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
        guard !unavailable else { busyNotice(); return }
        let app = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastExternalApp : front
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !app.isTerminated else { selectionMissing(); return }
        guard !IsSecureEventInputEnabled() else { NSSound.beep(); return }
        let invokedFromKat = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        guard let target = MacSelectionTarget(app) else { selectionMissing(inEditor: !invokedFromKat); return }
        beginSelection(target, invokedFromKat: invokedFromKat)
    }
    private func beginSelection(_ target: MacSelectionTarget, invokedFromKat: Bool, reopenGuide: Bool = false) {
        let app = target.app
        let allowPrompt = MacSelectionAccess.canPrompt && !requestedThisRun.contains(target.bundleID)
        let guideAllowed = reopenGuide || (allowPrompt && !invokedFromKat &&
            !UserDefaults.standard.bool(forKey: MacSelectionAccess.guideShownKey))
        selectionOriginPID = app.processIdentifier
        expectingSettings = guideAllowed
        let guide = MacSelectionAccess.Guidance(
            show: { [weak self] open in
                guard let self, target.isCurrent, !Task.isCancelled else { return false }
                let panel = MacSelectionGuide(target: target.name) { [weak self] in self?.stopWaitingForSelection() }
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
            let text: String?
            if result == .ready {
                // Some web views populate their focused element after the first AX request.
                // Keep the task cancellable until the last read finishes.
                text = await MacSelectedText.resolve(
                    isCurrent: {
                        guard target.isCurrent, !IsSecureEventInputEnabled() else { return false }
                        let active = NSWorkspace.shared.frontmostApplication
                        return active == app || (invokedFromKat && active?.processIdentifier == ProcessInfo.processInfo.processIdentifier)
                    },
                    read: { MacSelectedText.read(from: app) }
                )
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
                    self.accept(text)
                } else if !invokedFromKat && MacSelectedText.askForSelection(in: target) {
                    MacSelectedText.trace("service-requested")
                } else {
                    MacSelectedText.trace("missing")
                    self.selectionMissing(inEditor: !invokedFromKat)
                }
            }
        }
    }
    func selectionMissing(inEditor: Bool = false) {
        // A failed global shortcut must not open a window over the source app.
        if inEditor { clearPermissionNotice(); return }
        showMessage(L10n.text("Выделенный текст недоступен."))
    }
    func clipboardText() {
        stopWaitingForSelection()
        guard !unavailable else { busyNotice(); return }
        guard let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { showMessage(L10n.text("В буфере обмена нет текста.")); return }
        accept(text)
    }
    @objc func translateSelection(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error.pointee = L10n.text("Выделенный текст недоступен.") as NSString; return
        }
        MacSelectedText.trace("service-received")
        accept(text)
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
            if !model.session.isReady { await model.load(resultMode: .text) }
            guard !Task.isCancelled, !model.isShuttingDown else { return }
            if model.session.isReady { await model.translateText(source) }
            else { message = model.session.textFields.error ?? L10n.text("Не удалось подготовить перевод.") }
        }
    }
    func cancel() {
        stopWaitingForSelection()
        if pendingText {
            pendingText = false; working = false; model?.externalOperation = false
        }
        guard task != nil else { return }
        task?.cancel(); model?.session.cancel()
    }
    private func busyNotice() {
        if capture != nil || selectionTask != nil { NSSound.beep(); return }
        showMessage(L10n.text("Сейчас выполняется другая операция. Дождитесь её завершения и повторите."))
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
            if let target {
                message = L10n.text("Если macOS попросит выбрать приложения, нажмите «Choose Apps» и укажите «\(target.name)». Доступ ко всему Mac не нужен.")
            } else {
                message = L10n.text("Выделенный текст недоступен.")
            }
        } else {
            needsScreenCapture = true
            message = L10n.text("Для перевода области экрана разрешите запись экрана в настройках macOS.")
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
            applyPermissionStatus(accessibility: false, screenCapture: CGPreflightScreenCaptureAccess())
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
    func requestScreenCapture() {
        requestScreenCapture(startCapture: false, showSettingsIfDenied: true)
    }
    func captureRegion() {
        stopWaitingForSelection()
        guard !unavailable else { busyNotice(); return }
        if CGPreflightScreenCaptureAccess() { beginRegionCapture() }
        else { requestScreenCapture(startCapture: true, showSettingsIfDenied: false) }
    }
    private func requestScreenCapture(startCapture: Bool, showSettingsIfDenied: Bool) {
        guard !unavailable else { busyNotice(); return }
        permissionTask = Task {
            let granted = await ScreenRegionCapture.requestPermission()
            guard !Task.isCancelled else { return }
            permissionTask = nil
            if granted {
                clearPermissionNotice()
                message = nil
                if startCapture { beginRegionCapture() }
            } else {
                showPermissionWarning(.screen)
                if showSettingsIfDenied { HotkeySettingsView.openPrivacy("Privacy_ScreenCapture") }
            }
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
            case .success(let data?):
                guard !self.unavailable else { self.busyNotice(); return }
                self.showMain?()
                model.requestScreenImage(data)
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

/// Only the foreground selection is eligible. Never fall back to the clipboard.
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

    private static func selection(_ element: AXUIElement) -> String? {
        if let text = nonblank(attribute(element, kAXSelectedTextAttribute)) { return text }
        if let marker = attribute(element, "AXSelectedTextMarkerRange"),
           let text = string(element, "AXStringForTextMarkerRange", marker)
                ?? string(element, "AXAttributedStringForTextMarkerRange", marker) { return text }
        if let range = attribute(element, kAXSelectedTextRangeAttribute), isNonemptyRange(range) {
            return string(element, kAXStringForRangeParameterizedAttribute, range)
                ?? string(element, kAXAttributedStringForRangeParameterizedAttribute, range)
        }
        return nil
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

    static func read(from app: NSRunningApplication) -> String? {
        guard !app.isTerminated, !IsSecureEventInputEnabled() else { return nil }
        let pid = app.processIdentifier
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15)
        guard var element = focused(root) else { trace("no-focus"); return nil }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(200))
        for _ in 0..<12 {
            guard !app.isTerminated, !IsSecureEventInputEnabled(), belongs(element, to: pid) else { return nil }
            AXUIElementSetMessagingTimeout(element, 0.1)
            let role = attribute(element, kAXRoleAttribute) as? String
            if attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return nil }
            if role == "AXWebArea" { trace("web-focus") }
            if let text = selection(element) { trace("selection"); return text }
            guard ContinuousClock.now < deadline, role != kAXWindowRole, role != kAXApplicationRole,
                  let parent = node(element, kAXParentAttribute), !CFEqual(parent, element) else { break }
            element = parent
        }
        trace("empty")
        return nil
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
