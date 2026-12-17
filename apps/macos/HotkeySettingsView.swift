import SwiftUI
import AppKit
import OfflineCore

struct HotkeySettingsView: View {
    @ObservedObject private var settings = MacShortcutSettings.shared
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                ForEach(MacShortcutAction.allCases.filter(\.global)) { row($0) }
                DisclosureGroup(L10n.text("Как пользоваться горячими клавишами")) {
                    Text(L10n.text("Оставьте Kat запущенной. Сочетания работают прямо в других приложениях."))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(MacShortcutAction.allCases.filter(\.global)) { action in
                        if let key = Self.helpKey(for: action, settings: settings) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(verbatim: key).font(.body.monospaced().weight(.medium))
                                    .foregroundStyle(KatTheme.accent).fixedSize()
                                Text(verbatim: Self.explanation(for: action))
                                    .fixedSize(horizontal: false, vertical: true)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                    if #available(macOS 27.3, *), !settings.selectionManagedBySystem, Self.helpKey(for: .selectedText, settings: settings) != nil {
                        Text(L10n.text("Если выделение недоступно, в разделе «Конфиденциальность и безопасность» откройте System & App Protection Override. Добавьте Kat translator, выберите Choose Apps и отметьте нужные программы. Для доступа без повторных вопросов выберите At Any Time."))
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(L10n.text("Открыть настройки доступа…")) { Self.openPrivacy("Privacy_Accessibility") }
                            .accessibilityIdentifier("shortcuts.help.access")
                    }
                }.accessibilityIdentifier("shortcuts.help")
            } header: { SettingsSectionHeader(L10n.text("Из других приложений")) }
            Section {
                ForEach(MacShortcutAction.allCases.filter { !$0.global }) { row($0) }
            } header: { SettingsSectionHeader(L10n.text("Внутри приложения")) }
            footer: { Text(L10n.text("Стандартные команды редактирования macOS остаются системными. Shift+Enter добавляет новую строку.")) }
            Section {
                Button(L10n.text("Сбросить горячие клавиши")) { settings.reset() }.accessibilityIdentifier("shortcuts.reset")
            } footer: {
                Text(L10n.text("Проверяем системные и известные стандартные сочетания браузеров и Telegram. Пользовательские сочетания и расширения других приложений могут потребовать переназначения."))
            }
        }.formStyle(.grouped).katDesktopPanelSurface()
            .navigationTitle(L10n.text("Горячие клавиши"))
            .sheet(item: $settings.recordingAction, onDismiss: { error = nil }) { action in
                VStack(spacing: 20) {
                    Text(action.title).font(.title2)
                    Text(L10n.text("Нажмите новое сочетание клавиш"))
                    ShortcutRecorder { event in
                        if event.keyCode == 53 && event.modifierFlags.intersection(MacShortcut.modifierMask).isEmpty {
                            settings.recordingAction = nil; return
                        }
                        error = settings.set(MacShortcut(event: event), for: action)
                        if error == nil { settings.recordingAction = nil }
                    }.frame(width: 1, height: 1).accessibilityIdentifier("shortcuts.recorder")
                    if let error { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                    Text(L10n.text("Esc — отменить изменение")).font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button(L10n.text("Отключить")) { settings.set(nil, for: action); settings.recordingAction = nil }
                            .accessibilityIdentifier("shortcuts.disable")
                        Spacer()
                        Button(L10n.text("Отмена")) { settings.recordingAction = nil }
                    }
                }.padding(24).frame(width: 440).background(Color(nsColor: .windowBackgroundColor))
                    .preferredColorScheme(.dark).tint(KatTheme.accent)
            }
            .onDisappear { settings.recordingAction = nil }
    }
    static func helpKey(for action: MacShortcutAction, settings: MacShortcutSettings) -> String? {
        guard action.global, settings.registrationErrors[action] == nil else { return nil }
        return settings.shortcut(for: action)?.label
    }
    private static func explanation(for action: MacShortcutAction) -> String {
        switch action {
        case .selectedText: L10n.text("Выделите текст в приложении и нажмите сочетание для перевода.")
        case .screenRegion: L10n.text("Нажмите сочетание и обведите текст на экране. Для снимка нужен доступ к записи экрана.")
        case .clipboardText: L10n.text("Сначала скопируйте текст (⌘C), затем нажмите сочетание для перевода из буфера.")
        default: action.title
        }
    }
    private func row(_ action: MacShortcutAction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(action.title).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if action == .selectedText && settings.selectionManagedBySystem {
                    Button(L10n.text("Настроить в macOS…")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts_Services") {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.bordered).accessibilityIdentifier("shortcuts.selection.service")
                } else {
                    Button(settings.shortcut(for: action)?.label ?? L10n.text("Отключено")) {
                        error = nil; settings.recordingAction = action
                    }.buttonStyle(.bordered).frame(minWidth: 115, alignment: .trailing)
                        .accessibilityIdentifier("shortcuts.record." + action.rawValue)
                }
            }.frame(minHeight: 34)
            if action == .selectedText && settings.selectionManagedBySystem {
                Text(L10n.text("По умолчанию ⌥1. Изменить можно в «Сочетания клавиш» → «Службы» → «Текст» → «Перевести в Kat translator»."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = settings.registrationErrors[action] { Text(error).font(.callout).foregroundStyle(.orange) }
        }
    }
    @discardableResult
    static func openPrivacy(_ pane: String) -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) else { return false }
        return NSWorkspace.shared.open(url)
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    var receive: (NSEvent) -> Void
    func makeNSView(context: Context) -> RecorderView { let view = RecorderView(); view.receive = receive; return view }
    func updateNSView(_ view: RecorderView, context: Context) { view.receive = receive }
    static func dismantleNSView(_ view: RecorderView, coordinator: ()) { view.stop() }
    final class RecorderView: NSView {
        var receive: ((NSEvent) -> Void)?
        override var acceptsFirstResponder: Bool { true }
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window,
                      window.isKeyWindow || window.sheetParent?.isKeyWindow == true,
                      event.window === window || event.window === window.sheetParent else { return event }
                if !event.isARepeat { self.receive?(event) }
                return nil
            }
            DispatchQueue.main.async { [weak self] in guard let self else { return }; self.window?.makeFirstResponder(self) }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
        override func keyDown(with event: NSEvent) { if !event.isARepeat { receive?(event) } }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }
            if !event.isARepeat { receive?(event) }; return true
        }
    }
}

/// A passive companion to System Settings. It never becomes the key window or
/// receives a selection. Closing it cancels only this pending translation.
@MainActor final class MacSelectionGuide {
    private let target: String
    private let cancel: () -> Void
    private var panel: NSPanel?

    init(target: String, cancel: @escaping () -> Void) {
        self.target = target
        self.cancel = cancel
    }

    func present(openSettings: Bool) -> Bool {
        guard !openSettings || HotkeySettingsView.openPrivacy("Privacy_Accessibility") else { return false }
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.title = L10n.text("Доступ к выделению")
        window.identifier = NSUserInterfaceItemIdentifier("kat.selection.guide")
        panel = window
        display(granted: false)
        window.orderFrontRegardless()
        return true
    }

    func showGranted() { display(granted: true) }

    private func display(granted: Bool) {
        guard let panel else { return }
        let host = NSHostingView(rootView: MacSelectionGuideView(target: target, granted: granted, cancel: cancel))
        let previous = panel.frame
        panel.contentView = host
        let size = host.fittingSize
        panel.setContentSize(size)
        if granted {
            panel.setFrameTopLeftPoint(NSPoint(x: previous.minX, y: previous.maxY))
        } else if let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - size.width - 18, y: area.maxY - 18))
        }
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }
}

struct MacSelectionGuideView: View {
    let target: String
    let granted: Bool
    let cancel: () -> Void
    private let accent = Color(red: 0.79, green: 0.97, blue: 0.18)
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Kat translator").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: granted ? L10n.text("Доступ разрешён") : L10n.text("Доступ к выделению"))
                        .font(.system(size: 16, weight: .semibold))
                }
                Spacer(minLength: 4)
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26).background(.white.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Закрыть"))
                .accessibilityIdentifier("selection.guide.close")
            }
            if granted {
                row("checkmark.circle.fill", L10n.text("Вернитесь в «\(target)». Kat переведёт выделенный текст."))
            } else {
                row("1.circle.fill", L10n.text("Нажмите «+» в списке доступа и выберите Kat translator."))
                row("2.circle.fill", L10n.text("Нажмите «Choose Apps» и разрешите доступ к «\(target)»."))
                Divider()
                row("arrow.uturn.backward", L10n.text("Сохраните выделение. Перевод начнётся автоматически при возврате в «\(target)»."), secondary: true)
            }
        }
        .padding(18)
        .frame(width: 334, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(red: 0.095, green: 0.097, blue: 0.106), in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.white.opacity(0.16)))
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
    }

    private func row(_ symbol: String, _ detail: String, secondary: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: secondary ? 14 : 18, weight: .semibold))
                .foregroundStyle(accent).frame(width: 22, height: 19).accessibilityHidden(true)
            Text(verbatim: detail)
                .font(.system(size: secondary ? 12 : 14, weight: secondary ? .regular : .medium))
                .foregroundStyle(secondary ? Color.white.opacity(0.72) : .white)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
