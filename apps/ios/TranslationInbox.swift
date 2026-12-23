import AppIntents
import Combine
import Foundation
import OfflineCore
import UIKit
import UniformTypeIdentifiers

/// A temporary copy survives the handoff from Shortcuts or a file provider. Never
/// pass the sender's URL to an importer that owns (and deletes) its input.
final class SharedRecording: Sendable {
    let url: URL

    init(data: Data, extension ext: String) throws {
        let suffix = ["m4a","mp3","wav","aiff","aif","aac","flac","caf","ogg","oga","opus","amr","m4b"].contains(ext.lowercased()) ? ext.lowercased() : "audio"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KatVoice-" + UUID().uuidString).appendingPathExtension(suffix)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        self.url = url
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

enum IncomingKind: Sendable {
    case screen, recording

    init?(url: URL) {
        guard url.isFileURL else { return nil }
        let ext = url.pathExtension.lowercased()
        if ["ogg", "oga", "opus"].contains(ext) { self = .recording; return }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .image) { self = .screen }
        else if type.conforms(to: .audio) { self = .recording }
        else { return nil }
    }

    var byteLimit: Int { self == .screen ? 50 * 1024 * 1024 : 256 * 1024 * 1024 }

    nonisolated func readFile(_ file: IntentFile) async throws -> IncomingItem.Content {
        let ext = (file.filename as NSString).pathExtension
        if let url = file.fileURL { return try read(url, preferredExtension: ext) }
        return try read(file.data, extension: ext)
    }

    func read(_ url: URL, preferredExtension: String = "") throws -> IncomingItem.Content {
        guard url.isFileURL else { throw IncomingFailure.unsupported }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw IncomingFailure.unsupported }
        guard let size = values.fileSize, size > 0, size <= byteLimit else { throw IncomingFailure.size }
        return try read(Data(contentsOf: url, options: .mappedIfSafe), extension: preferredExtension.isEmpty ? url.pathExtension : preferredExtension)
    }

    func read(_ data: Data, extension ext: String) throws -> IncomingItem.Content {
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= byteLimit else { throw IncomingFailure.size }
        switch self {
        case .screen: return .screen(try CameraOverlay.decode(data))
        case .recording: return .recording(try SharedRecording(data: data, extension: ext))
        }
    }
}

enum IncomingFailure: LocalizedError {
    case size, unsupported, textSize

    var errorDescription: String? {
        switch self {
        case .size: return L10n.text("Файл пуст или слишком велик. Выберите снимок до 50 МБ или аудио до 256 МБ.")
        case .unsupported: return L10n.text("Выберите снимок экрана или аудиофайл.")
        case .textSize: return L10n.text("Передайте непустой текст размером до 1 МБ.")
        }
    }
}

struct IncomingItem: Identifiable, Sendable {
    enum Content: Sendable {
        case screen(CGImage), recording(SharedRecording), text(String)
    }
    let id: UUID
    let content: Content
}

/// One active scene. A request can arrive before SwiftUI has subscribed or while
/// the first-run wizard is open. Only the most recent unclaimed request survives.
@MainActor final class TranslationInbox: ObservableObject {
    static let shared = TranslationInbox()
    @Published private(set) var pending: IncomingItem?
    @Published var error: String?
    private var latest = UUID()

    func take(_ id: UUID) -> IncomingItem? {
        guard pending?.id == id else { return nil }
        defer { pending = nil }
        return pending
    }

    func receive(_ url: URL) {
        guard url.isFileURL else { return }
        Task {
            do {
                guard let kind = IncomingKind(url: url) else { throw IncomingFailure.unsupported }
                try await submit { try kind.read(url) }
            } catch is CancellationError {} catch {
                self.error = (error as? IncomingFailure)?.errorDescription ?? IncomingFailure.unsupported.localizedDescription
            }
        }
    }

    func receivePhoto(_ file: PickedImageFile) async throws {
        // Retain the temporary copy until the background reader completes.
        try await submit { try IncomingKind.screen.read(file.url) }
    }

    func receiveText(_ text: String) async throws {
        guard text.utf8.count <= 1024 * 1024, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw IncomingFailure.textSize
        }
        try await submit { .text(text) }
    }

    func receive(_ file: IntentFile, as kind: IncomingKind) async throws {
        try await submit { try await kind.readFile(file) }
    }

    private func submit(_ load: @escaping @Sendable () async throws -> IncomingItem.Content) async throws {
        let id = UUID()
        latest = id
        pending = nil
        error = nil
        let job = Task.detached(priority: .userInitiated, operation: load)
        let content: IncomingItem.Content
        do {
            content = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
        } catch {
            guard latest == id else { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard latest == id else { throw CancellationError() }
        pending = IncomingItem(id: id, content: content)
    }
}

struct TranslateScreenImage: AppIntent {
    static var title: LocalizedStringResource = "Перевести снимок экрана в Kat"
    static var description = IntentDescription("После действия «Сделать снимок экрана» добавьте это действие. Kat откроет перевод поверх снимка.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Снимок экрана", supportedContentTypes: [.image], inputConnectionBehavior: .connectToPreviousIntentResult)
    var screenshot: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Перевести \(\.$screenshot) в Kat") }

    func perform() async throws -> some IntentResult {
        try await TranslationInbox.shared.receive(screenshot, as: .screen)
        return .result()
    }
}

struct TranslateVoiceMessage: AppIntent {
    static var title: LocalizedStringResource = "Перевести голосовое сообщение в Kat"
    static var description = IntentDescription("Распознать и перевести аудиофайл на этом устройстве.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Аудиофайл", supportedContentTypes: [.audio], inputConnectionBehavior: .connectToPreviousIntentResult)
    var audio: IntentFile

    static var parameterSummary: some ParameterSummary { Summary("Перевести \(\.$audio) в Kat") }

    func perform() async throws -> some IntentResult {
        try await TranslationInbox.shared.receive(audio, as: .recording)
        return .result()
    }
}

/// An explicit Shortcuts input, not a clipboard read or an implicit online request.
struct OpenKatText: AppIntent {
    static var title: LocalizedStringResource = "Открыть текст в Kat"
    static var description = IntentDescription("Передать текст в Kat. Проверьте его и нажмите «Перевести».")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Текст", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Открыть \(\.$text) в Kat") }

    func perform() async throws -> some IntentResult {
        try await TranslationInbox.shared.receiveText(text)
        return .result()
    }
}
