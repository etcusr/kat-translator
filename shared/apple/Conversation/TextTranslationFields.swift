import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import OfflineCore

#if os(iOS)
typealias DraftFocusBinding = Binding<Bool>
#else
typealias DraftFocusBinding = FocusState<Bool>.Binding
#endif

struct TextTranslationFields: View {
    let session: ConversationPipeline
    @Binding var input: String
    let output: String
    let source: SpeechLanguage?
    let target: SpeechLanguage
    let busy: Bool
    let canSpeakSource: Bool
    let canSpeakTarget: Bool
    let speakingField: String?
    let paused: Bool
    let speed: PlaybackSpeed
    let pauseResume: () -> Void
    let selectSpeed: (PlaybackSpeed) -> Void
    let editing: DraftFocusBinding
    let clearSource: () -> Void
    let clearTarget: () -> Void
    let speak: (String, SpeechLanguage, String) -> Void
    let stop: () -> Void
    let expandSource: () -> Void
    let expandTarget: () -> Void
    var editorHeight: CGFloat = AppPlatform.editorHeight
    var timing: TranslationTiming?
    var provisional = false
    var submit: (() -> Void)? = nil
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var wideWindow = false
    #endif
    private var layout: AnyLayout {
        #if os(macOS)
        return AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        #else
        return wideWindow && !dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            : AnyLayout(VStackLayout(spacing: 16))
        #endif
    }
    var body: some View {
        layout {
            TextFieldPanel(session: session, title: source.map { TranslationLanguage.shortCode($0.rawValue) } ?? L10n.text("Авто"), fullTitle: source.map { TranslationLanguage.name($0.rawValue) } ?? L10n.text("Авто"), language: source, text: input, editable: $input,
                           busy: busy, canSpeak: canSpeakSource, speaking: speakingField == "source",
                           speak: { if let source { speak(input, source, "source") } }, stop: stop,
                           editing: editing, clear: clearSource, paused: paused, speed: speed, pauseResume: pauseResume, selectSpeed: selectSpeed, expand: expandSource, editorHeight: editorHeight, submit: submit)
            TextFieldPanel(session: session, title: TranslationLanguage.shortCode(target.rawValue), fullTitle: TranslationLanguage.name(target.rawValue), language: target, text: output, editable: nil,
                           busy: busy, canSpeak: canSpeakTarget, speaking: speakingField == "target",
                           speak: { speak(output, target, "target") }, stop: stop,
                           editing: editing, clear: clearTarget, paused: paused, speed: speed, pauseResume: pauseResume, selectSpeed: selectSpeed, expand: expandTarget, editorHeight: editorHeight, timing: timing, provisional: provisional)
                .id("text.result")
        }
        #if os(iOS)
        // Use the available window width, including iPad multitasking and Duo resizing.
        // AnyLayout preserves editor identity/focus as the arrangement changes.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 840 } action: { wideWindow = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("text.panels")
        #endif
    }
}
#if os(iOS)
/// The editor owns typing, selection and marked text. SwiftUI can redraw
/// language controls between two keystrokes, so only replace the native
/// buffer for an external edit such as Clear or an incoming translation.
private struct DraftTextEditor: UIViewRepresentable {
    @Binding var text: String
    let editing: DraftFocusBinding
    let busy: Bool

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var owner: DraftTextEditor
        var latest: String

        init(_ owner: DraftTextEditor) {
            self.owner = owner
            self.latest = owner.text
        }

        func textViewDidChange(_ view: UITextView) {
            latest = view.text
            owner.text = latest
        }
        func textViewDidBeginEditing(_ view: UITextView) { owner.editing.wrappedValue = true }
        func textViewDidEndEditing(_ view: UITextView) { owner.editing.wrappedValue = false }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.font = AppPlatform.translationEditorFont
        view.adjustsFontForContentSizeCategory = true
        view.textColor = .label
        view.text = text
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let delegate = context.coordinator
        delegate.owner = self
        view.accessibilityLabel = L10n.text("Текст оригинала")
        if view.isEditable != !busy { view.isEditable = !busy }
        if view.isFirstResponder && !editing.wrappedValue { view.resignFirstResponder() }
        if text != delegate.latest {
            delegate.latest = text
            view.text = text
        }
    }
}
#endif

private struct TextFieldPanel: View {
    #if os(macOS)
    @ObservedObject private var shortcuts = MacShortcutSettings.shared
    #endif
    let session: ConversationPipeline
    let title: String
    let fullTitle: String
    let language: SpeechLanguage?
    let text: String
    let editable: Binding<String>?
    let busy: Bool
    let canSpeak: Bool
    let speaking: Bool
    let speak: () -> Void
    let stop: () -> Void
    let editing: DraftFocusBinding
    let clear: () -> Void
    let paused: Bool
    let speed: PlaybackSpeed
    let pauseResume: () -> Void
    let selectSpeed: (PlaybackSpeed) -> Void
    let expand: () -> Void
    let editorHeight: CGFloat
    var timing: TranslationTiming?
    var provisional = false
    var submit: (() -> Void)? = nil
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var speechHint: String? {
        #if os(macOS)
        return canSpeak ? nil : L10n.text("Озвучка недоступна для выбранного языка или голос не скачан")
        #else
        return nil
        #endif
    }
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
    private var languageLabel: some View {
        Text(title).font(AppPlatform.secondaryFont.weight(.semibold)).foregroundStyle(.secondary)
            .monospaced().accessibilityLabel(fullTitle)
            .accessibilityIdentifier(editable == nil ? "text.target.language" : "text.source.language")
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading).layoutPriority(-1)
    }
    @ViewBuilder private var readingActions: some View {
        ExpandTextButton(enabled: !empty && !provisional, identifier: editable == nil ? "text.target.expand" : "text.source.expand", action: expand)
        PlaybackControls(active: speaking, paused: paused, disabled: busy || empty || !canSpeak,
            speed: speed, startLabel: editable == nil ? L10n.text("Озвучить перевод") : L10n.text("Озвучить оригинал"),
            identifier: editable == nil ? "text.target.playback" : "text.source.playback",
            start: speak, stop: stop, pauseResume: pauseResume, selectSpeed: selectSpeed, unavailableHint: speechHint)
            .fixedSize(horizontal: true, vertical: false)
    }
    @ViewBuilder private var textActions: some View {
        CopyTextButton(text: text, title: editable == nil ? L10n.text("Скопировать перевод") : L10n.text("Скопировать оригинал"))
            .disabled(provisional)
            .accessibilityIdentifier(editable == nil ? "text.copy.target" : "text.copy.source")
        TextShareButton(text: text, language: language, original: editable != nil, session: session).disabled(empty || busy)
            .accessibilityIdentifier(editable == nil ? "text.share.target" : "text.share.source")
        Button(action: clear) {
            Image(systemName: AppPlatform.clearSymbol).frame(width: AppPlatform.clearControlSize, height: AppPlatform.clearControlSize)
        }.katCloseControl().disabled(text.isEmpty || provisional)
            .accessibilityLabel(editable == nil ? L10n.text("Очистить перевод") : L10n.text("Очистить оригинал"))
            .accessibilityIdentifier(editable == nil ? "text.clear.target" : "text.clear.source")
    }
    @ViewBuilder private var resultText: some View {
        let value = Text(empty ? L10n.text("Здесь появится перевод") : text)
            .foregroundStyle(empty ? .secondary : .primary).font(AppPlatform.translationFont)
        if provisional { value } else { value.textSelection(.enabled) }
    }
    private var inlineHeader: some View {
        HStack(spacing: 2) {
            languageLabel
            readingActions
            textActions
        }.katDesktopIconFont()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(iOS)
            if typeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    languageLabel
                    readingActions.dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    textActions
                }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
            } else {
                inlineHeader
            }
            #else
            inlineHeader
            #endif
            if provisional {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("Предварительный перевод")).font(.caption).foregroundStyle(.secondary)
                }.accessibilityIdentifier("text.online.preview")
            }
            #if os(macOS)
            VStack(alignment: .leading, spacing: 8) {
                if let editable {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: editable).scrollContentBackground(.hidden)
                            .font(AppPlatform.translationFont).lineSpacing(4)
                            .accessibilityLabel(L10n.text("Текст оригинала")).disabled(busy).focused(editing)
                            .background(MacTextSubmitHandler(focused: editing.wrappedValue, busy: busy) { submit?() })
                        if text.isEmpty {
                            Text(L10n.text("Введите текст"))
                                .foregroundStyle(.secondary).padding(.horizontal, 5)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("text.source.placeholder")
                        }
                    }
                } else {
                    ScrollView {
                        resultText
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.horizontal, 5)
                            .accessibilityIdentifier("text.translation.text")
                    }
                }
            }.font(AppPlatform.translationFont).lineSpacing(4)
                .frame(maxWidth: .infinity).frame(height: editorHeight, alignment: .top)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(editable == nil ? "text.target.body" : "text.source.body")
            if let timing { TranslationTimingView(timing: timing, identifier: "text.timing") }
            #else
            if let timing { TranslationTimingView(timing: timing, identifier: "text.timing") }
            if !canSpeak, language != nil, !empty, !provisional, editable == nil || !editing.wrappedValue {
                Text(L10n.text("Озвучка недоступна для выбранного языка или голос не скачан"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let editable {
                DraftTextEditor(text: editable, editing: editing, busy: busy)
                    .frame(minHeight: AppPlatform.editorHeight, maxHeight: AppPlatform.editorHeight + 80)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(L10n.text("Введите текст")).font(AppPlatform.translationFont)
                                .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.top, 8)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            } else {
                resultText
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
                    .accessibilityIdentifier("text.translation.text")
                if !busy, !empty, let language {
                    PronunciationButton(text: text, language: language)
                }
            }
            #endif
            HStack(alignment: .bottom, spacing: 12) {
                #if os(macOS)
                if editable == nil, !busy, !empty, let language {
                    PronunciationButton(text: text, language: language)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if editable != nil {
                    Text(shortcuts.submitHint)
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                        .lineLimit(2).help(shortcuts.submitHint)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("text.submit.hint")
                }
                #endif
                TextCharacterCount(text: text, identifier: editable == nil ? "text.target.count" : "text.source.count")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            #if os(macOS)
            .frame(minHeight: 36, alignment: .bottom)
            #endif
        }
        #if os(iOS)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        #endif
        .padding(14).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18))
        #if os(iOS)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(editable == nil ? "text.target.panel" : "text.source.panel")
        #endif
    }
}
