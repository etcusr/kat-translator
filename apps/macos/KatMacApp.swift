import SwiftUI
import AppKit
import OfflineCore

@MainActor final class MacAppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?
    #if KAT_DIRECT_UPDATES
    var directUpdater: MacDirectUpdater?
    #endif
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
        #if KAT_DIRECT_UPDATES
        directUpdater?.start()
        #endif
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
    #if KAT_DIRECT_UPDATES
    @StateObject private var directUpdater: MacDirectUpdater
    #endif
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    static let menuBarIcon: NSImage = {
        let size = NSSize(width: 20, height: 20)
        guard let url = Bundle.main.url(forResource: "KatIcon", withExtension: "icns"),
              let artwork = NSImage(contentsOf: url) else {
            let fallback = NSImage(named: NSImage.applicationIconName)?.copy() as? NSImage
            fallback?.size = size
            return fallback ?? NSImage(size: size)
        }
        // render-kat-mark.swift reserves 100 of 1024 units per side for the Dock.
        // Fill the existing menu item with the rounded tile, keeping its original colors.
        let inset = artwork.size.width * 100 / 1024
        let tile = NSRect(origin: .zero, size: artwork.size).insetBy(dx: inset, dy: inset)
        return NSImage(size: size, flipped: false) { rect in
            artwork.draw(in: rect, from: tile, operation: .sourceOver, fraction: 1,
                         respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            return true
        }
    }()
    nonisolated static var isHostingTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"].contains { environment[$0] != nil }
    }
    init() {
        #if KAT_DIRECT_UPDATES
        if let status = MacDirectKeychainCanary.runIfRequested(ProcessInfo.processInfo.arguments) { exit(status) }
        #endif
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
        #if KAT_DIRECT_UPDATES
        let updater = MacDirectUpdater()
        _directUpdater = StateObject(wrappedValue: updater)
        delegate.directUpdater = updater
        #endif
        delegate.model = appModel
        MacQuickIntentInbox.shared.deliver = { [weak appModel] selection in
            guard let integration = appModel?.integration, !integration.unavailable else { return false }
            if let selection { integration.acceptSelection(selection) }
            else { integration.openQuickInput() }
            return true
        }
    }
    var body: some Scene {
        Window("Kat translator", id: "main") {
            ConversationView(model: model)
                #if KAT_DIRECT_UPDATES
                .environment(\.macDirectUpdater, directUpdater)
                #endif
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
                    MacTextIntentInbox.shared.showMain = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                    model.integration.showSettings = { openSettings(); NSApp.activate(ignoringOtherApps: true) }
                }
                .task { await model.prepare() }
                // Automatic loading is skipped while Kat is inactive at launch; retry when it becomes active
                // (iOS does the same on scene activation).
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await model.resumeAutomaticPreparation() }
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
                #if KAT_DIRECT_UPDATES
                MacDirectUpdateMenu(updater: directUpdater, blocked: model.isShuttingDown || model.externalOperation,
                    checkTitle: L10n.text("Проверить обновления…"),
                    automaticTitle: L10n.text("Автоматически проверять обновления"))
                #endif
                Button(L10n.text("Папка моделей")) { NSWorkspace.shared.open(ModelDownloader.root) }
            }
        }
        Settings {
            SettingsView(model: model)
                #if KAT_DIRECT_UPDATES
                .environment(\.macDirectUpdater, directUpdater)
                #endif
                .disabled(model.isShuttingDown || model.externalOperation)
                .preferredColorScheme(.dark)
                .tint(KatTheme.accent)
        }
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
