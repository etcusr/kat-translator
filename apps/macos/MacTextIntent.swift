import AppIntents
import Combine
import Foundation
import OfflineCore

/// Foreground, process-local delivery. The text is never read from the clipboard,
/// sent to a service, put in UserDefaults, or translated by the intent itself.
@MainActor final class MacTextIntentInbox: ObservableObject {
    struct Item: Identifiable {
        let id: UUID
        let text: String
        func needsReplacement(draft: String, translation: String) -> Bool {
            text != draft && (!draft.isEmpty || !translation.isEmpty)
        }
    }

    static let shared = MacTextIntentInbox()
    @Published private(set) var pending: Item?
    var showMain: (() -> Void)?

    func receive(_ text: String) throws {
        try Task.checkCancellation()
        guard text.utf8.count <= 1024 * 1024,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TextIntentError.size
        }
        pending = Item(id: UUID(), text: text)
        showMain?()
    }

    func take(_ id: UUID) -> Item? {
        guard let item = pending, item.id == id else { return nil }
        pending = nil
        return item
    }
}

private enum TextIntentError: LocalizedError {
    case size
    var errorDescription: String? { L10n.text("Передайте непустой текст размером до 1 МБ.") }
}

/// macOS supports actions from App Intents in the Shortcuts editor, not
/// the automatically installed AppShortcutsProvider tiles used on iOS.
struct OpenKatText: AppIntent {
    static var title: LocalizedStringResource = "Открыть текст в Kat"
    static var description = IntentDescription("Передать текст в Kat. Проверьте его и нажмите «Перевести».")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @Parameter(title: "Текст", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Открыть \(\.$text) в Kat") }

    @MainActor func perform() async throws -> some IntentResult {
        try MacTextIntentInbox.shared.receive(text)
        return .result()
    }
}

struct ReverseKatDirection: AppIntent {
    static var title: LocalizedStringResource = "Поменять языки Kat местами"
    static var description = IntentDescription("Поменять исходный и целевой языки, когда Kat завершит текущую работу.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> some IntentResult {
        try Task.checkCancellation()
        LanguageDirectionRequest.shared.reverse()
        MacTextIntentInbox.shared.showMain?()
        return .result()
    }
}

struct SpeakLatestKatTranslation: AppIntent {
    static var title: LocalizedStringResource = "Озвучить последний перевод Kat"
    static var description = IntentDescription("Озвучить последний готовый текстовый или голосовой перевод текущего сеанса Kat.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(macOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> some IntentResult {
        try Task.checkCancellation()
        LatestTranslationSpeechRequest.shared.speak()
        MacTextIntentInbox.shared.showMain?()
        return .result()
    }
}


/// One Apple Shortcut can use the current selection when supplied or open the
/// input field when its optional input is empty. No clipboard read or AX grant
/// is required for delivery by Shortcuts. Keep Kat running like the Services path.
@MainActor final class MacQuickIntentInbox {
    static let shared = MacQuickIntentInbox()
    var deliver: ((String?) -> Bool)?

    func receive(_ value: String?) throws {
        try Task.checkCancellation()
        if let value, value.utf8.count > 1024 * 1024 { throw TextIntentError.size }
        let text = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = text.flatMap { $0.isEmpty ? nil : $0 }
        guard deliver?(selection) == true else { throw QuickIntentError.unavailable }
    }
}

private enum QuickIntentError: LocalizedError {
    case unavailable
    var errorDescription: String? {
        L10n.text("Сейчас выполняется другая операция. Дождитесь её завершения и повторите.")
    }
}

struct QuickKatTranslation: AppIntent {
    static var title: LocalizedStringResource = "Быстрый перевод в Kat"
    static var description = IntentDescription("Переведите выделенный текст или откройте поле быстрого ввода, если текст не передан.")
    static var openAppWhenRun: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(macOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Текст", inputConnectionBehavior: .connectToPreviousIntentResult)
    var text: String?

    static var parameterSummary: some ParameterSummary { Summary("Быстрый перевод в Kat: \(\.$text)") }

    @MainActor func perform() async throws -> some IntentResult {
        try MacQuickIntentInbox.shared.receive(text)
        return .result()
    }
}
