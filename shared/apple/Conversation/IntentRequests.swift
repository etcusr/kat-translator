import Combine
import Foundation

/// Count direction changes modulo two until the main workspace is available.
/// Repeated deliberate swaps during a busy session cancel in pairs.
@MainActor final class LanguageDirectionRequest: ObservableObject {
    static let shared = LanguageDirectionRequest()
    @Published private(set) var pending = false
    func reverse() { pending.toggle() }
    func consume() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}

@MainActor final class LatestTranslationSpeechRequest: ObservableObject {
    static let shared = LatestTranslationSpeechRequest()
    @Published private(set) var pending: UUID?
    func speak() { pending = UUID() }
    func consume(_ id: UUID) -> Bool {
        guard pending == id else { return false }
        pending = nil
        return true
    }
}
