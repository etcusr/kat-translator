import SwiftUI
import OfflineCore

struct PrivacyView: View {
    var body: some View {
        Form {
            Section {
                #if os(iOS)
                Text(L10n.text("В режиме «Онлайн» Kat распознаёт речь на устройстве и отправляет в ChatGPT только текст реплики. В режимах «Авто» и «Офлайн» голос переводится на устройстве. Озвучка и обработка аудиофайлов всегда локальные."))
                #else
                Text(L10n.text("Офлайн-перевод, голос и аудиофайлы обрабатываются на устройстве. Разработчик Kat не получает ваши переводы."))
                #endif
                Text(L10n.text("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT."))
                Link("OpenAI", destination: URL(string: "https://openai.com/policies/privacy-policy/")!)
            } header: {
                SettingsSectionHeader(L10n.text("Где обрабатываются данные"))
            }
            Section {
                Text(L10n.text("Интернет нужен для загрузки моделей и голосов, входа в ChatGPT и онлайн-перевода. Серверы загрузки видят IP-адрес и имя файла. Тексты и снимки для перевода на эти серверы не отправляются."))
            } header: {
                SettingsSectionHeader(L10n.text("Когда нужен интернет"))
            }
            Section {
                Text(L10n.text("История текста, озвучки и изображений хранится локально, если её сохранение включено. В настройках можно отключить сохранение, изменить срок хранения или очистить историю. При включённом сохранении аудио история может содержать исходные записи речи."))
                Text(L10n.text("Kat создаёт диагностический отчёт по вашему запросу. Он содержит технические показатели и версии моделей без текста переводов и аудио. Вы сами выбираете, с кем поделиться отчётом."))
            } header: {
                SettingsSectionHeader(L10n.text("История и отчёты"))
            }
            Section {
                Text(L10n.text("Результат создают ИИ-модели: возможны ошибки, пропуски, добавления и искажение смысла, чисел или имён. Качество зависит от языка, модели, шума и исходного текста. Мы не гарантируем точность или пригодность перевода для конкретной цели. Проверяйте важную информацию по оригиналу, особенно когда ошибка может повлиять на здоровье, безопасность или обязательства."))
            } header: {
                SettingsSectionHeader(L10n.text("Точность перевода"))
            }
            Section {
                Link(L10n.text("Полная политика конфиденциальности"), destination: URL(string: "https://etcusr.github.io/kat-translator/privacy/")!)
                Link("katlabs.dev@gmail.com", destination: URL(string: "mailto:katlabs.dev@gmail.com")!)
            }
            Section {
                Text(L10n.text("Приложение использует открытые компоненты, включая whisper.cpp, llama.cpp, sherpa-onnx и ONNX Runtime. У программных компонентов, моделей и голосов разные лицензии; некоторые веса имеют ограничения, в том числе на коммерческое использование. Открытость исходного кода не означает одинаковые условия для всех моделей и не гарантирует точность результата."))
                NavigationLink(L10n.text("Лицензии компонентов")) {
                    SoftwareLicensesView()
                }
                Link("Kat source · GPL-3.0-or-later", destination: URL(string: "https://github.com/etcusr/kat-translator")!)
                Link("whisper.cpp", destination: URL(string: "https://github.com/ggml-org/whisper.cpp")!)
                Link("llama.cpp", destination: URL(string: "https://github.com/ggml-org/llama.cpp")!)
                Link("sherpa-onnx", destination: URL(string: "https://github.com/k2-fsa/sherpa-onnx")!)
                Link("ONNX Runtime", destination: URL(string: "https://github.com/microsoft/onnxruntime")!)
                Text(L10n.text("Сведения об источниках и условиях моделей доступны в разделах моделей и голосов."))
            } header: {
                SettingsSectionHeader(L10n.text("Открытые компоненты и модели"))
            }
        }.katSectionSpacing()
            .navigationTitle(L10n.text("Конфиденциальность и точность"))
            .accessibilityIdentifier("settings.privacy.content")
    }
}

/// Legal texts remain available offline; each document opens separately for readability.
private struct SoftwareLicensesView: View {
    private let sections: [String]

    init() {
        if let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            sections = text.components(separatedBy: "\n\n" + String(repeating: "=", count: 72) + "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            sections = []
        }
    }

    var body: some View {
        List {
            if sections.isEmpty {
                Text(L10n.text("Не удалось открыть файл лицензий."))
            }
            ForEach(sections.indices, id: \.self) { index in
                let title = String(sections[index].split(separator: "\n", maxSplits: 1).first ?? "")
                NavigationLink(title) {
                    ScrollView {
                        Text(verbatim: sections[index])
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }.navigationTitle(title)
                }
            }
        }.navigationTitle(L10n.text("Лицензии компонентов"))
            .katScreenSurface()
    }
}
