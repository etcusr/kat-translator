import AVFoundation
import NaturalLanguage
import OfflineCore
import SwiftUI

struct PronunciationButton: View {
    let text: String
    let language: SpeechLanguage
    @State private var open = false

    var body: some View {
        Button {
            open = true
        } label: {
            Label(L10n.text("Как произнести"), systemImage: "waveform.and.magnifyingglass")
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(KatTheme.accent)
        .accessibilityIdentifier("translation.pronunciation")
        .sheet(isPresented: $open) {
            ReadingSheet(original: text, language: language)
                #if os(iOS)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                #endif
        }
    }
}

/// Keep slow practice playback separate from Kat's result, audio export and history.
@MainActor private final class PracticeSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    @Published private(set) var playing = false

    override init() {
        super.init()
        synth.delegate = self
        #if os(iOS)
        synth.usesApplicationAudioSession = false
        #endif
    }

    func read(_ original: String, voice: AVSpeechSynthesisVoice) {
        stop()
        let speech = AVSpeechUtterance(string: original)
        speech.voice = voice
        speech.rate = AVSpeechUtteranceDefaultSpeechRate * 0.72
        playing = true
        synth.speak(speech)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        playing = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            if let self, !self.synth.isSpeaking { self.playing = false }
        }
    }
}

private struct ReadingSheet: View {
    let original: String
    let language: SpeechLanguage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var speaker = PracticeSpeaker()
    @State private var result: PronunciationGuide?
    @State private var page = 0
    @State private var passages: [String] = []
    @State private var voice: AVSpeechSynthesisVoice?
    @AppStorage("showCyrillicGuide") private var cyrillic = false

    private var passage: String { passages.indices.contains(page) ? passages[page] : "" }
    private var panelHeight: CGFloat {
        // Keep one-line practice compact without trapping longer passages.
        let lines = original.split(whereSeparator: \.isNewline).count
        if original.count <= 100, lines <= 3 { return 360 }
        if original.count <= 260, lines <= 7 { return 460 }
        return 600
    }

    private var wordLinks: AttributedString {
        let sentence = passage
        let result = NSMutableAttributedString(string: sentence)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(NLLanguage(rawValue: language.rawValue))
        tokenizer.string = sentence
        for word in tokenizer.tokens(for: sentence.startIndex..<sentence.endIndex) {
            let span = NSRange(word, in: sentence)
            if let url = URL(string: "kat-word://read/\(span.location)/\(span.length)") {
                result.addAttribute(.link, value: url, range: span)
            }
        }
        return AttributedString(result)
    }

    private func pronounce(_ url: URL) -> OpenURLAction.Result {
        let parts = url.pathComponents
        guard let voice, url.scheme == "kat-word", url.host == "read", parts.count == 3,
              let start = Int(parts[1]), let count = Int(parts[2]), start >= 0, count > 0,
              count <= passage.utf16.count, start <= passage.utf16.count - count,
              let range = Range(NSRange(location: start, length: count), in: passage) else { return .discarded }
        speaker.read(String(passage[range]), voice: voice)
        return .handled
    }

    @ViewBuilder private var legend: some View {
        if result?.hasThaiTones == true {
            Text(L10n.text("→ средний · ˩ низкий · ↘ нисходящий · ˥ высокий · ↗ восходящий. Двоеточие удлиняет гласную."))
        } else if language == .chinese {
            Text(L10n.text("Пиньинь: ā ровный, á восходящий, ǎ нисходяще-восходящий, à нисходящий."))
        } else if language == .lang_vi {
            Text(L10n.text("Вьетнамские тоны: a ровный, à нисходящий, á восходящий, ả с изгибом, ã прерывистый, ạ низкий краткий."))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                #if os(macOS)
                Text(L10n.text("Как произнести"))
                    .font(AppPlatform.panelHeading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 20).padding(.trailing, 52).padding(.vertical, 14)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("pronunciation.title")
                Divider()
                #endif
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if passages.count > 1 {
                        HStack {
                            Button { page -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                                .disabled(page == 0).accessibilityLabel(L10n.text("Назад"))
                            Spacer()
                            Text("\(page + 1) / \(passages.count)").monospacedDigit()
                            Spacer()
                            Button { page += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                                .disabled(page + 1 == passages.count).accessibilityLabel(L10n.text("Далее"))
                        }
                    }
                    if let voice {
                        Text(wordLinks).font(.title3).lineSpacing(5)
                            .environment(\.openURL, OpenURLAction(handler: pronounce))
                        Button {
                            if speaker.playing { speaker.stop() } else { speaker.read(passage, voice: voice) }
                        } label: {
                            Label(speaker.playing ? L10n.text("Остановить озвучку") : L10n.text("Прослушать медленно"),
                                  systemImage: speaker.playing ? "stop.fill" : "tortoise")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }.accessibilityIdentifier("pronunciation.slow")
                        Text(L10n.text("Коснитесь слова, чтобы его прослушать.")).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text(passage).font(.title3).textSelection(.enabled)
                        Text(L10n.text("Для этого языка нет установленного системного голоса.")).font(.footnote).foregroundStyle(.secondary)
                    }
                    Divider()
                    if let result {
                        if language == .thai && !result.hasThaiTones {
                            Text(L10n.text("Подсказка по произношению для этого языка недоступна."))
                                .font(.footnote).foregroundStyle(.secondary)
                        } else {
                        if result.cyrillic != nil {
                            Picker(L10n.text("Как произнести"), selection: $cyrillic) {
                                if language == .english { Text(verbatim: "IPA").tag(false) }
                                else { Text(L10n.text("Латиницей")).tag(false) }
                                Text(L10n.text("Русскими буквами")).tag(true)
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                        if language != .english || result.cyrillic != nil {
                            Text(cyrillic ? result.cyrillic ?? result.latin : result.latin)
                                .font(.title3).lineSpacing(5).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("pronunciation.reading")
                        }
                        if language == .english {
                            if result.cyrillic != nil {
                                Text(L10n.text("Американское словарное произношение; в речи возможны варианты."))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if result.hasUntranscribedWords || result.cyrillic == nil {
                                Text(L10n.text("Слова без словарного произношения и числа оставлены в оригинале."))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if cyrillic && result.cyrillic != nil {
                            Text(L10n.text("Приблизительное чтение")).font(.footnote).foregroundStyle(.secondary)
                            if language == .chinese || language == .lang_vi {
                                Text(result.latin).textSelection(.enabled)
                            }
                        }
                        legend.font(.footnote).foregroundStyle(.secondary)
                        }
                    } else { ProgressView() }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            }
            .katDesktopPanelSurface().katPanelTypography()
            .navigationTitle(L10n.text("Как произнести")).katInlineTitle()
            .katDoneToolbar(identifier: "pronunciation.done") { dismiss() }
        }
        .katSheetClose(identifier: "pronunciation.close", maxWidth: 600, maxHeight: panelHeight) { dismiss() }
        .tint(KatTheme.accent).preferredColorScheme(.dark)
        .onAppear {
            let code = language == .chinese ? "zh-CN" : language.rawValue
            #if os(macOS)
            let installed = AVSpeechSynthesisVoice.speechVoices()
            let preferred = AVSpeechSynthesisVoice(language: code)
            voice = installed.first { $0.identifier == preferred?.identifier && $0.language.split(separator: "-").first == code.split(separator: "-").first }
                ?? installed.first { $0.language == code }
                ?? installed.first { language != .chinese && $0.language.split(separator: "-").first == code.split(separator: "-").first }
            #else
            voice = AVSpeechSynthesisVoice(language: code)
            #endif
            passages = Self.split(original)
        }
        .onDisappear { speaker.stop() }
        .onChange(of: phase) { _, value in if value != .active { speaker.stop() } }
        .task(id: passage) {
            speaker.stop()
            result = nil
            let text = passage, language = language
            guard !text.isEmpty else { return }
            let guide = await Task.detached(priority: .userInitiated) {
                Self.reading(text, language: language)
            }.value
            if !Task.isCancelled { result = guide }
        }
    }

    nonisolated static func split(_ original: String) -> [String] {
        var tail = original[...]
        var pages = [String]()
        while !tail.isEmpty {
            let chunk = tail.prefix(420)
            let end: String.Index
            if chunk.endIndex < tail.endIndex,
               let pause = chunk.suffix(180).lastIndex(where: { $0.isWhitespace || $0.isPunctuation }) {
                end = chunk.index(after: pause)
            } else { end = chunk.endIndex }
            let page = tail[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !page.isEmpty { pages.append(page) }
            tail = tail[end...]
        }
        return pages
    }

    nonisolated static func reading(_ text: String, language: SpeechLanguage) -> PronunciationGuide {
        var sounds: String?
        if language == .thai, !text.utf8.contains(0),
           ot_wayu_frontend_init(Bundle.main.resourcePath ?? Bundle.main.bundlePath) != 0 {
            var bytes = [CChar](repeating: 0, count: 32768)
            if ot_wayu_frontend_phonemes(text, &bytes, Int32(bytes.count)) == 1 { sounds = String(cString: bytes) }
        }
        return PronunciationGuide(text, language: language, thaiPhonemes: sounds)
    }
}
