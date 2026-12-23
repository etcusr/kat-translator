import SwiftUI
import OfflineCore

extension TranslationTone {
    var label: String {
        switch self {
        case .natural: return L10n.text("Естественный")
        case .conversational: return L10n.text("Разговорный")
        case .polite: return L10n.text("Вежливый")
        case .business: return L10n.text("Деловой")
        case .friendly: return L10n.text("Дружелюбный")
        case .literal: return L10n.text("Дословный")
        }
    }
}

struct TonePicker: View {
    @AppStorage(TranslationTone.preferenceKey) private var saved = TranslationTone.natural
    var compact = false

    var body: some View {
        Menu {
            Picker(L10n.text("Стиль перевода"), selection: $saved) {
                ForEach(TranslationTone.allCases, id: \.self) { style in
                    Text(style.label).tag(style)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "textformat")
                if !compact {
                    Text(L10n.text("Стиль перевода"))
                    Spacer(minLength: 4)
                    Text(saved.label).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }.font(AppPlatform.settingsRowFont).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L10n.text("Стиль перевода"))
        .accessibilityValue(saved.label)
        .accessibilityIdentifier("translation.tone")
    }
}
