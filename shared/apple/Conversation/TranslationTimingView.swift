import SwiftUI
import OfflineCore

/// Wraps to fit, visible only alongside its result when diagnostics is enabled.
struct TranslationTimingView: View {
    let timing: TranslationTiming
    let identifier: String
    private func seconds(_ value: Double) -> String {
        String(format: L10n.text("%.2f с"), locale: L10n.locale, value)
    }
    private var summary: String {
        if let online = timing.networkTiming {
            let model = [online.model, online.reasoningEffort].compactMap { $0 }.joined(separator: " · ")
            let preparation = L10n.text("Подготовка: \(seconds(online.preparationSeconds))")
            let catalog = L10n.text("Каталог: \(seconds(online.catalogSeconds))")
            let first = L10n.text("Первый фрагмент: \(online.firstTextSeconds.map(seconds) ?? "—")")
            let response = L10n.text("Полный ответ: \(seconds(online.responseSeconds))")
            let decode = L10n.text("Разбор ответа: \(seconds(online.decodeSeconds))")
            let total = L10n.text("Всего: \(seconds(timing.totalSeconds))")
            let completionTail = online.completionTailSeconds.map { value in
                L10n.text("После строки завершения: \(seconds(value))") + "\n"
            } ?? ""
            return "ChatGPT · " + model + "\n" + preparation + " · " + catalog + "\n" + first + " · " + response + "\n" + completionTail + decode + " · " + total
        }
        if let recognition = timing.recognitionSeconds {
            if let engine = timing.recognitionName {
                let translated = L10n.text("Перевод: \(seconds(timing.translationSeconds))")
                let total = L10n.text("До готовности текста: \(seconds(timing.totalSeconds))")
                return engine + " " + seconds(recognition) + " · " + translated + "\n" + total
            }
            return L10n.text("Распознавание: \(seconds(recognition)) · Перевод: \(seconds(timing.translationSeconds)) · Всего: \(seconds(timing.totalSeconds))")
        }
        return L10n.text("Перевод: \(seconds(timing.translationSeconds))")
    }
    var body: some View {
        Text(summary).font(AppPlatform.panelBody).monospacedDigit().foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
            .help(L10n.text("Время работы распознавания и перевода, без загрузки моделей и озвучки."))
    }
}
