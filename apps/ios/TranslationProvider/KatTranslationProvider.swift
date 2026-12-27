import SwiftUI
import ExtensionKit
import NaturalLanguage
import Translation
import TranslationUIProvider
import UIKit

/// The system presents this view in its own process. It never opens the app,
/// reads its history, loads a GGUF, or uses its ChatGPT account.
@main
struct KatTranslationProvider: TranslationUIProviderExtension {
    var body: some TranslationUIProviderExtensionScene {
        TranslationUIProviderSelectedTextScene { context in
            SelectionContent(context: context)
        }
    }
}

/// The scene can be created before the host delivers the selection over XPC.
/// Read the observable property in a view body so late and subsequent selections
/// both replace the previous view, cancelling its work and discarding its result.
private struct SelectionContent: View {
    let context: any TranslationUIProviderContext

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // iOS supplies the sheet's Close control. Only an explicit replacement
                // should return a translation to the host application.
                Label(L10n.text("Перевод на устройстве"), systemImage: "globe")
                    .foregroundStyle(.secondary).font(.subheadline)
                if let input = context.inputText {
                    let text = String(input.characters)
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(L10n.text("Выделенный текст недоступен."))
                    } else {
                        SelectionView(text: text, context: context).id(text)
                    }
                } else {
                    ProgressView()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
    }
}

// Construct the non-Sendable language service on the worker that uses it.
private func translationLanguages() async -> [Locale.Language] {
    await LanguageAvailability().supportedLanguages
}

private struct SelectionView: View {
    let text: String
    let context: any TranslationUIProviderContext
    @State private var choices: [String] = []
    @State private var pair = ProviderLanguagePair(source: "", target: "")
    @State private var detectedSource: String?
    @State private var automaticSource = true
    @AppStorage("selectionPreferredTargetLanguage") private var preferredTarget = ""
    @State private var ready = false
    @State private var reload = 0

    private func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    private func menu(_ key: WritableKeyPath<ProviderLanguagePair, String>, _ title: String) -> some View {
        let source = key == \.source
        return Menu {
            if source {
                Button {
                    automaticSource = true
                    pair = ProviderLanguagePair.automatic(detected: detectedSource, choices: choices,
                        rememberedTarget: preferredTarget.isEmpty ? pair.target : preferredTarget,
                        preferredLanguages: preferredLanguages)
                } label: {
                    if automaticSource { Label(L10n.text("Авто"), systemImage: "checkmark") }
                    else { Text(L10n.text("Авто")) }
                }
            }
            ForEach(choices, id: \.self) { code in
                Button {
                    pair.choose(code, source: source, choices: choices)
                    if source { automaticSource = false }
                    else { preferredTarget = pair.target }
                } label: {
                    if pair[keyPath: key] == code && (!source || !automaticSource) { Label(name(code), systemImage: "checkmark") }
                    else { Text(verbatim: name(code)) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: source && automaticSource
                    ? (pair.source.isEmpty ? L10n.text("Авто") : L10n.text("Авто") + " · " + name(pair.source))
                    : (pair[keyPath: key].isEmpty ? title : name(pair[keyPath: key])))
                    .lineLimit(2).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down").font(.caption)
            }.frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityLabel(title).accessibilityValue(source && automaticSource ? L10n.text("Авто") : name(pair[keyPath: key]))
    }

    private var originalText: some View {
        Text(verbatim: text).lineLimit(3).foregroundStyle(.secondary)
            .accessibilityIdentifier("selection.source")
    }

    private var preferredLanguages: [String] {
        Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !ready {
                ProgressView()
            } else if choices.count < 2 {
                originalText
                Text(L10n.text("Языки не найдены"))
                Button(L10n.text("Проверить снова")) { reload += 1 }
            } else {
                HStack {
                    menu(\.source, L10n.text("С языка"))
                    Button {
                        pair.reverse()
                        automaticSource = false
                        preferredTarget = pair.target
                    } label: {
                        Image(systemName: "arrow.left.arrow.right").frame(width: 44, height: 44)
                    }.accessibilityLabel(L10n.text("Поменять языки местами"))
                        .disabled(pair.source.isEmpty || pair.target.isEmpty)
                    menu(\.target, L10n.text("На язык"))
                }
                originalText
                if pair.source.isEmpty || pair.target.isEmpty || pair.source == pair.target {
                    Text(L10n.text("Выберите язык"))
                } else {
                    LocalResult(pair: pair, text: text, context: context).id(pair)
                }
            }
        }
        .task(id: reload) {
            ready = false
            let languages = await translationLanguages()
            guard !Task.isCancelled else { return }
            choices = Set(languages.compactMap { $0.languageCode?.identifier })
                .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
            detectedSource = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(2048)))
                .flatMap { Locale.Language(identifier: $0.rawValue).languageCode?.identifier }
            pair = ProviderLanguagePair.automatic(detected: detectedSource, choices: choices,
                rememberedTarget: preferredTarget, preferredLanguages: preferredLanguages)
            automaticSource = true
            ready = true
        }
    }
}

/// A change of selection or direction discards the entire task and the previously enabled Replace button.
private struct LocalResult: View {
    let pair: ProviderLanguagePair
    let text: String
    let context: any TranslationUIProviderContext
    @State private var config: TranslationSession.Configuration?
    @State private var phase: Phase = .working
    @State private var copied = false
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
                    .accessibilityIdentifier("selection.result")
                Button {
                    guard context.inputText.map({ String($0.characters) }) == text else { return }
                    // Copy only on explicit tap, never read the system clipboard.
                    UIPasteboard.general.string = value
                    copied = true
                } label: {
                    Label(copied ? L10n.text("Скопировано") : L10n.text("Копировать"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(.bordered).accessibilityIdentifier("selection.copy")
                if context.allowsReplacement {
                    Button(L10n.text("Заменить выделение")) {
                        guard context.allowsReplacement, context.inputText.map({ String($0.characters) }) == text else { return }
                        context.finish(translation: AttributedString(value))
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("selection.replace")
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
        copied = false
        if config == nil { config = .init(source: from, target: to) }
        else { config?.invalidate() }
    }
}
