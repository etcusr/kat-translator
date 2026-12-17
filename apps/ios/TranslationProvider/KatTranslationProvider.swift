import SwiftUI
import ExtensionKit
import NaturalLanguage
import Translation
import TranslationUIProvider

/// The system presents this view in its own process. It never opens the app,
/// reads its history, loads a GGUF, or uses its ChatGPT account.
@main
struct KatTranslationProvider: TranslationUIProviderExtension {
    var body: some TranslationUIProviderExtensionScene {
        TranslationUIProviderSelectedTextScene { context in
            let text = context.inputText.map { String($0.characters) } ?? ""
            return SelectionView(text: text, context: context).id(text)
        }
    }
}

private struct Pair: Hashable {
    var source: String
    var target: String
}

// Construct the non-Sendable language service on the worker that uses it.
private func translationLanguages() async -> [Locale.Language] {
    await LanguageAvailability().supportedLanguages
}

private struct SelectionView: View {
    let text: String
    let context: any TranslationUIProviderContext
    @State private var choices: [String] = []
    @State private var pair = Pair(source: "", target: "")
    @State private var ready = false

    private func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    private func menu(_ key: WritableKeyPath<Pair, String>, _ title: String) -> some View {
        Menu {
            ForEach(choices, id: \.self) { code in
                Button {
                    if code == (key == \.source ? pair.target : pair.source) {
                        pair = Pair(source: pair.target, target: pair.source)
                    } else { pair[keyPath: key] = code }
                } label: {
                    if pair[keyPath: key] == code { Label(name(code), systemImage: "checkmark") }
                    else { Text(verbatim: name(code)) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: pair[keyPath: key].isEmpty ? title : name(pair[keyPath: key]))
                    .lineLimit(2).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.caption)
            }.frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityLabel(title).accessibilityValue(name(pair[keyPath: key]))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label(L10n.text("Перевод на устройстве"), systemImage: "globe")
                        .foregroundStyle(.secondary).font(.subheadline)
                    Spacer()
                    Button(L10n.text("Готово")) { context.finish(translation: nil) }
                }
                if !ready { ProgressView() }
                else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || choices.count < 2 {
                    Text(L10n.text("Не удалось перевести выделенный текст."))
                } else {
                    HStack {
                        menu(\.source, L10n.text("С языка"))
                        Button {
                            pair = Pair(source: pair.target, target: pair.source)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right").frame(width: 44, height: 44)
                        }.accessibilityLabel(L10n.text("Поменять языки местами"))
                        menu(\.target, L10n.text("На язык"))
                    }
                    Text(verbatim: text).lineLimit(3).foregroundStyle(.secondary)
                    if pair.source.isEmpty || pair.target.isEmpty || pair.source == pair.target {
                        Text(L10n.text("Выберите язык"))
                    } else {
                        LocalResult(pair: pair, text: text, context: context).id(pair)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .task {
            let languages = await translationLanguages()
            guard !Task.isCancelled else { return }
            choices = Set(languages.compactMap { $0.languageCode?.identifier })
                .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
            let detected = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(2048)))
                .flatMap { Locale.Language(identifier: $0.rawValue).languageCode?.identifier }
            let from = detected.flatMap { choices.contains($0) ? $0 : nil } ?? ""
            let preferred = Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier }
            let to = (preferred + ["en"]).first { $0 != from && choices.contains($0) } ?? ""
            pair = Pair(source: from, target: to)
            ready = true
        }
    }
}

/// A change of selection or direction discards the entire task and the previously enabled Replace button.
private struct LocalResult: View {
    let pair: Pair
    let text: String
    let context: any TranslationUIProviderContext
    @State private var config: TranslationSession.Configuration?
    @State private var phase: Phase = .working
    private enum Phase { case working, download, unsupported, failed, finished(String) }
    private var from: Locale.Language { .init(identifier: pair.source) }
    private var to: Locale.Language { .init(identifier: pair.target) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch phase {
            case .working:
                ProgressView(L10n.text("Перевожу…"))
            case .download:
                Button(L10n.text("Загрузить языки")) { start() }.buttonStyle(.borderedProminent)
            case .unsupported:
                Text(L10n.text("Выберите другую пару языков"))
            case .failed:
                Text(L10n.text("Не удалось перевести выделенный текст."))
                Button(L10n.text("Перевести")) { start() }
            case .finished(let value):
                Text(verbatim: value).font(.title3).textSelection(.enabled)
                if context.allowsReplacement {
                    Button(L10n.text("Заменить выделение")) {
                        guard context.allowsReplacement, context.inputText.map({ String($0.characters) }) == text else { return }
                        context.finish(translation: AttributedString(value))
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .task {
            let status = await LanguageAvailability().status(from: from, to: to)
            guard !Task.isCancelled else { return }
            switch status {
            case .installed: start()
            case .supported: phase = .download
            default: phase = .unsupported
            }
        }
        .translationTask(config) { session in
            do {
                try await session.prepareTranslation()
                try Task.checkCancellation()
                let translated = try await session.translate(text).targetText
                guard !Task.isCancelled else { return }
                phase = translated.isEmpty ? .failed : .finished(translated)
            } catch {
                if !Task.isCancelled { phase = .failed }
            }
        }
    }

    private func start() {
        phase = .working
        if config == nil { config = .init(source: from, target: to) }
        else { config?.invalidate() }
    }
}
