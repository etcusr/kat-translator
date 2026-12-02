import SwiftUI
import AppKit
import OfflineCore

@MainActor final class MacAppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    private let termination = MacTerminationCoordinator()
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        return termination.request(cleanup: { await model.shutdown() }) {
            sender.reply(toApplicationShouldTerminate: true)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidFinishLaunching(_ notification: Notification) {
        model?.integration.start()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
/// Coalesce repeated Quit events and reply only after asynchronous cleanup finishes.
@MainActor final class MacTerminationCoordinator {
    private var task: Task<Void, Never>?
    private var finished = false
    func request(cleanup: @escaping @MainActor () async -> Void,
                 reply: @escaping @MainActor () -> Void) -> NSApplication.TerminateReply {
        if finished { return .terminateNow }
        if task == nil {
            task = Task {
                await cleanup()
                finished = true
                reply()
            }
        }
        return .terminateLater
    }
}
@main struct KatMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) var delegate
    @StateObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    private static let menuBarIcon: NSImage = {
        let icon = Bundle.main.url(forResource: "KatIcon", withExtension: "icns")
            .flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(named: NSImage.applicationIconName)
            ?? NSImage(size: NSSize(width: 20, height: 20))
        // MenuBarExtra uses the image's intrinsic size; keep the original logo colors.
        icon.size = NSSize(width: 20, height: 20)
        icon.isTemplate = false
        return icon
    }()
    nonisolated static var isHostingTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"].contains { environment[$0] != nil }
    }
    init() {
        // Disposable acceptance host: fail before AppModel creates or cleans data.
        guard Bundle.main.bundleIdentifier == "app.kattranslator.mlxacceptance.e0120261202.r3" else {
            fatalError("Acceptance host bundle ID mismatch")
        }
        let acceptanceData = URL(fileURLWithPath: "<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Update-20261201-r1/test-data").resolvingSymlinksInPath()
        guard ModelDownloader.root.resolvingSymlinksInPath().path == acceptanceData.path else {
            fatalError("Acceptance host data root mismatch")
        }
        let acceptanceTemporary = URL(fileURLWithPath: "<HOME>/Library/Containers/app.kattranslator.mlxacceptance.e0120261202.r3/Data/tmp").resolvingSymlinksInPath()
        guard FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path == acceptanceTemporary.path else {
            fatalError("Acceptance host temporary directory mismatch")
        }
        // Owned update fixture: capture the existing disposable preferences before AppModel init.
        if ProcessInfo.processInfo.environment["KAT_E11_UPDATE_ACCEPTANCE"] == "1" {
            let updateRoot = acceptanceData.deletingLastPathComponent()
            guard updateRoot.lastPathComponent.hasPrefix("KatMLXAcceptance-E11-Update-"),
                  ProcessInfo.processInfo.environment["KAT_ACCEPTANCE_HOST_ROOT"] == updateRoot.path,
                  let phase = ProcessInfo.processInfo.environment["KAT_E11_UPDATE_PHASE"],
                  ["seed", "verify", "rollback", "cleanup"].contains(phase) else {
                fatalError("Owned update fixture scope mismatch")
            }
            let preferences = UserDefaults.standard
            guard !preferences.bool(forKey: "downloadAllPending"),
                  (preferences.stringArray(forKey: "pendingVoiceIDs") ?? []).isEmpty else {
                fatalError("Disposable preferences contain a pending download owned by another operation")
            }
            let backup = updateRoot.appendingPathComponent("update-control/original-defaults.plist")
            if phase == "seed" {
                guard !FileManager.default.fileExists(atPath: backup.path) else {
                    fatalError("Owned update preference backup already exists")
                }
                do {
                    let original = preferences.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
                    let data = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
                    try data.write(to: backup, options: .withoutOverwriting)
                } catch { fatalError("Cannot preserve disposable preferences: " + String(describing: error)) }
            } else {
                guard FileManager.default.fileExists(atPath: backup.path) else {
                    fatalError("Original disposable preferences are missing")
                }
            }
        }
        // The embedded Index runtime must stay offline. Set these before any inference thread exists:
        // assigning os.environ later calls putenv() inside an already multithreaded process.
        for name in ["HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE", "HF_HUB_DISABLE_TELEMETRY"] { setenv(name, "1", 1) }
        UserDefaults.standard.register(defaults: ["recordingMode": "toggle"])
        // Hosted unit tests run inside this app with the owner's real settings: never auto-load models there
        // (it competes with the tests for GPU and memory and leaves Metal buffers alive at exit).
        if Self.isHostingTests {
            var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            arguments["automaticModelLoad"] = false
            UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        let appModel = AppModel()
        _model = StateObject(wrappedValue: appModel)
        delegate.model = appModel
    }
    var body: some Scene {
        Window("Kat translator", id: "main") {
            ConversationView(model: model)
                .frame(minWidth: 780, minHeight: 680)
                .katPanelHost()
                .background(MacTitleBarZoom().frame(width: 0, height: 0))
                .disabled(model.isShuttingDown)
                .overlay {
                    if model.isShuttingDown {
                        ProgressView(L10n.text("Завершаю работу…"))
                            .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .onAppear {
                    model.integration.showMain = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                    model.integration.showSettings = { openSettings(); NSApp.activate(ignoringOtherApps: true) }
                }
                .task { if ProcessInfo.processInfo.environment["KAT_E11_UPDATE_ACCEPTANCE"] != "1" { await model.prepare() } }
                // Automatic loading is skipped while Kat is inactive at launch; retry when it becomes active
                // (iOS does the same on scene activation).
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await model.loadAutomaticallyIfNeeded() }
                }
        }
        .defaultSize(width: 1040, height: 820)
        .windowIdealSize(.maximum)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu(L10n.text("Быстрый перевод")) {
                integrationCommands
            }
            CommandGroup(after: .appInfo) {
                Button(L10n.text("Папка моделей")) { NSWorkspace.shared.open(ModelDownloader.root) }
            }
        }
        Settings { SettingsView(model: model).disabled(model.isShuttingDown || model.externalOperation).preferredColorScheme(.dark).tint(KatTheme.accent) }
        MenuBarExtra {
            integrationCommands
            Divider()
            Button(L10n.text("Главное окно")) { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            Button(L10n.text("Настройки")) { openSettings(); NSApp.activate(ignoringOtherApps: true) }
        } label: {
            Image(nsImage: Self.menuBarIcon)
                .renderingMode(.original)
                .accessibilityLabel("Kat translator")
        }
    }
    @ViewBuilder private var integrationCommands: some View {
        Button(L10n.text("Перевести выделенный текст")) { model.integration.selectedText() }
            .macShortcut(.selectedText)
        Button(L10n.text("Перевести область экрана")) { model.integration.captureRegion() }
            .macShortcut(.screenRegion)
        Button(L10n.text("Перевести текст из буфера")) { model.integration.clipboardText() }
            .macShortcut(.clipboardText)
    }
}

/// Handle only this window's empty title-bar area; toolbar controls keep their clicks.
private struct MacTitleBarZoom: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}
    static func dismantleNSView(_ nsView: Anchor, coordinator: ()) { nsView.stopMonitoring() }

    final class Anchor: NSView {
        private var monitor: Any?
        private var restoreFrame: NSRect?
        private var filledFrame: NSRect?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            // Intercept the second mouse-down before AppKit starts title-bar drag tracking.
            monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      event.clickCount == 2, window.styleMask.contains(.resizable),
                      !window.styleMask.contains(.fullScreen), window.attachedSheet == nil,
                      let screen = window.screen else { return event }
                let point = event.locationInWindow
                guard point.y > window.contentLayoutRect.maxY, point.y <= window.frame.height else { return event }
                for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                    if let button = window.standardWindowButton(kind), button.convert(button.bounds, to: nil).contains(point) { return event }
                }
                for item in window.toolbar?.visibleItems ?? [] {
                    if let view = item.view, view.convert(view.bounds, to: nil).contains(point) { return event }
                }
                self.toggleFill(window, on: screen)
                return nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func toggleFill(_ window: NSWindow, on screen: NSScreen) {
            let target = screen.visibleFrame
            if let restoreFrame, window.frame == filledFrame || window.frame == target {
                window.setFrame(window.constrainFrameRect(restoreFrame, to: screen), display: true)
                self.restoreFrame = nil
                filledFrame = nil
            } else {
                restoreFrame = window.frame
                filledFrame = target
                window.setFrame(target, display: true)
            }
        }
    }
}
