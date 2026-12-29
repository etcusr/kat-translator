import SwiftUI
import AppKit
import OfflineCore

/// Use installed sharing extensions first; add local-app handoffs when a messenger
/// (notably Telegram Desktop) does not ship a macOS sharing extension.
struct MacShareButton: View {
    var text: String?
    var file: URL?
    var prepareFile: (() async throws -> URL?)? = nil
    var title = L10n.text("Поделиться")
    var showsTitle = false
    var iconSize = CGSize(width: 36, height: 44)
    @StateObject private var presenter = MacSharePresenter()
    @State private var preparing = false
    var body: some View {
        Button {
            guard !preparing else { return }
            if let prepareFile {
                let selectedText = text
                preparing = true
                Task {
                    defer { preparing = false }
                    do { presenter.show(text: selectedText, file: try await prepareFile()) }
                    catch { MacSharePresenter.report(error) }
                }
            } else { presenter.show(text: text, file: file) }
        } label: {
            if showsTitle { Label(title, systemImage: "square.and.arrow.up") }
            else { Image(systemName: "square.and.arrow.up").frame(width: iconSize.width, height: iconSize.height) }
        }.accessibilityLabel(title).disabled(preparing)
            .background(MacShareAnchor(view: presenter.anchor))
    }
}
private struct MacShareAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor enum MacMessenger: CaseIterable {
    case telegram, whatsapp
    var name: String { self == .telegram ? "Telegram" : "WhatsApp" }
    var scheme: String { self == .telegram ? "tg" : "whatsapp" }
    var applicationURL: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://")!) }
    func textURL(_ text: String) -> URL? {
        // Check before percent-encoding a potentially very long translation.
        // Telegram interprets a leading @ as a bot query.
        guard text.utf16.prefix(4001).count <= 4000,
              self != .telegram || text.first(where: { !$0.isWhitespace }) != "@" else { return nil }
        var components = URLComponents()
        components.scheme = scheme; components.host = self == .telegram ? "msg_url" : "send"
        // Telegram accepts a text-only share in the URL field and opens its chat picker.
        components.queryItems = [URLQueryItem(name: self == .telegram ? "url" : "text", value: text)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

/// Keep a recording and its text together after the History sheet closes.
/// A copied file can inherit an old recording date. Expire the new transfer
/// directory instead, so a second share cannot invalidate a recent one.
enum MacShareHandoff {
    static func attachments(file: URL, text: String?, in root: URL) throws -> [URL] {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let previous = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
        let cutoff = Date().addingTimeInterval(-86_400)
        for directory in previous ?? [] where UUID(uuidString: directory.lastPathComponent) != nil {
            guard let info = try? directory.resourceValues(forKeys: keys),
                  info.isDirectory == true, info.isSymbolicLink == false,
                  let date = info.contentModificationDate, date < cutoff else { continue }
            try? manager.removeItem(at: directory)
        }
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let copy = directory.appendingPathComponent(file.lastPathComponent)
            try manager.copyItem(at: file, to: copy)
            guard let text, !text.isEmpty else { return [copy] }
            let sidecar = directory.appendingPathComponent(UUID().uuidString + "-Kat-text.txt")
            try text.write(to: sidecar, atomically: true, encoding: .utf8)
            return [copy, sidecar]
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }
}

@MainActor final class MacSharePresenter: NSObject, ObservableObject, @preconcurrency NSSharingServicePickerDelegate {
    let anchor = NSView()
    private var picker: NSSharingServicePicker?
    private var text: String?
    private var file: URL?
    func show(text: String?, file: URL?) {
        self.text = text; self.file = file
        let items = Self.items(text: text, file: file)
        guard !items.isEmpty else { return }
        let picker = NSSharingServicePicker(items: items)
        self.picker = picker; picker.delegate = self
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }
    static func items(text: String?, file: URL?) -> [Any] {
        var result: [Any] = []
        if let text, !text.isEmpty { result.append(text) }
        if let file { result.append(file) }
        return result
    }
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, sharingServicesForItems items: [Any], proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        var services = proposed
        for messenger in MacMessenger.allCases {
            guard let appURL = messenger.applicationURL,
                  !proposed.contains(where: { $0.title.localizedCaseInsensitiveContains(messenger.name) }) else { continue }
            let image = NSWorkspace.shared.icon(forFile: appURL.path)
            let service = NSSharingService(title: messenger.name, image: image, alternateImage: nil) { [weak self] in
                self?.handoff(to: messenger, application: appURL)
            }
            services.append(service)
        }
        return services
    }
    private func handoff(to messenger: MacMessenger, application: URL) {
        if let file {
            do {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("KatShare", isDirectory: true)
                let attachments = try MacShareHandoff.attachments(file: file, text: text, in: root)
                if messenger == .telegram, Bundle(url: application)?.bundleIdentifier == "com.tdesktop.Telegram" {
                    open(attachments, application: application)
                } else {
                    // WhatsApp has no public file-sharing URL scheme. Its extension,
                    // if installed, is already offered above. Preserve a clipboard fallback.
                    let board = NSPasteboard.general; board.clearContents(); board.writeObjects(attachments.map { $0 as NSURL })
                    let alert = NSAlert()
                    alert.messageText = L10n.text("Файл готов к отправке")
                    alert.informativeText = attachments.count == 1 ? L10n.text("В открывшемся мессенджере выберите чат и вставьте файл сочетанием ⌘V.") : L10n.text("Аудио и текстовый файл готовы. В открывшемся мессенджере выберите чат и вставьте их сочетанием ⌘V.")
                    alert.addButton(withTitle: L10n.text("Открыть") + " " + messenger.name)
                    alert.runModal()
                    NSWorkspace.shared.openApplication(at: application, configuration: .init()) { _, error in
                        if let error { Task { @MainActor in Self.report(error) } }
                    }
                }
            } catch { Self.report(error) }
        } else if let text {
            if let url = messenger.textURL(text) {
                open([url], application: application)
            } else {
                let board = NSPasteboard.general; board.clearContents(); board.setString(text, forType: .string)
                let alert = NSAlert()
                alert.messageText = L10n.text("Текст скопирован целиком")
                alert.informativeText = L10n.text("В открывшемся мессенджере выберите чат и вставьте текст сочетанием ⌘V.")
                alert.addButton(withTitle: L10n.text("Открыть") + " " + messenger.name)
                alert.runModal()
                NSWorkspace.shared.openApplication(at: application, configuration: .init()) { _, error in
                    if let error { Task { @MainActor in Self.report(error) } }
                }
            }
        }
    }
    private func open(_ urls: [URL], application: URL) {
        NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: .init()) { _, error in
            if let error { Task { @MainActor in Self.report(error) } }
        }
    }
    static func report(_ error: Error) {
        let alert = NSAlert(error: error); alert.runModal()
    }
}
