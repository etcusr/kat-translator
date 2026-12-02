# E05 Swift source freeze r2

Изменён только ConversationPipelineTests.testOpusTextUsesReadyWorkWhileVoiceAndQuickStayScalar.
SwiftPM Bundle.main не содержит app direction catalog: это ожидаемое ограничение среды, а не отказ ready API.
Big RU→EN проходит положительный путь; directions использует корректную RU→DE и при отсутствии каталога проверяет modelLanguageUnavailable и отсутствие backend calls. В app bundle реальная положительная RU↔DE проверка остаётся отдельным обязательным gate.

Production-файлы byte-identical r1. R1 и исходный failing log сохранены. Root сообщил: typecheck/build PASS,128/129 методов PASS,3 assertions одного нового метода не прошли. В этом исправлении сборки/тесты/inference не запускались; git diff --check PASS.

Команды, новые real-test имена и resource guard не изменились; см. ../e05-swift-integration-r1/README.ru.md.
Сначала root повторяет только --filter testOpusTextUsesReadyWorkWhileVoiceAndQuickStayScalar; затем решает, нужен ли дополнительный прогон.
