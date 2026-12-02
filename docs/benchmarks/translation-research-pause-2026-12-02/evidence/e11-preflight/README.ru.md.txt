# E11: предварительная карта, приёмка не выполнена

Проверен M1 Max через Commander get_config. В этой подготовке не запускались сборки, inference, приложения, Simulator, установка, изменение подписи или аккаунтов. После начала очередной CPU/MPS серии повторных Xcode/device scans не было. Макеты ниже — будущие явные команды основного исследователя в отдельном тихом окне.

## Устройства

Одна выполненная команда devicectl list devices с JSON-output завершилась code0. Сырые идентификаторы остаются в physical-devices-private.json/log; для отчёта использовать только device-availability-sanitized.json.

Единственная запись: iPhone18Pro, iOS27.2, hardwareProperties.reality=simulated, transport=sameMachine, paired, shutdown, tunnel=disconnected, ddiServicesAvailable=false. Это симулированная запись. Физический iPhone в данном снимке не обнаружен. Ранний вывод «paired entry, live usability не подтверждена» уточнён после чтения reality. Снимок не определяет доступность устройства позже; root повторно проверяет её на этапе E11 и согласует занятие через COORDINATION.md.

Без реального устройства нет физического iPhone acceptance, RAM/thermal/скорости MTP2, фона/возврата и полной голосовой цепочки. Simulator не заменяет эти результаты.

## Существующие схемы и fixtures

- Mac: shared KatTranslatorMac scheme содержит MacRuntimeTests и MacUITests.
- iOS: текущая shared OfflineTranslator scheme содержит только TranslatorUITests. Наличие benchmark Swift-файла не означает, что он входит в эту сборку.
- Генератор iOS подключает ArticleRuntimeTests только при KAT_MTP_TEST_BUILD=1 / KAT_ARTICLE_BENCHMARK_BUILD=1 / KAT_VOICE_ORIGINAL_TEST_BUILD=1 / KAT_VOICE_AUTO_TEST_BUILD=1. Исследовательский файл проекта нельзя генерировать поверх чужого изменённого apps/ios/OfflineTranslator.xcodeproj/project.pbxproj.
- Fixtures существуют: index-mtp-cases.json, article-device-benchmark.json, audio-import.m4a, mac-long-context.json. Их наличие проверено без запуска.

## Что уже подтверждено и что добавить

E01 уже имеет шесть успешных hosted Mac тестов с MLX0.32.5, реальным Swift routing/AppModel, отменой, reuse/reload/shutdown и проверкой resource/model hashes. Автоматически повторять всю эту приёмку в E11 без изменившегося пути не нужно. Если новые этапы не меняют соответствующий путь, указывать повторное использование прежних доказательств, а не новый запуск.

| Путь | Минимальная фактическая проверка | Флаги и входы | Граница |
|---|---|---|---|
| Mac OPUS Big PyTorch/MPS | MacRuntimeTests/OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse | KAT_OPUS_GPU_TEST=1, KAT_OPUS_GPU_PATH, существующие zle-en/en-zle FP16 | Шесть направлений; оба переводчика резидентны; cancel/reuse и routed-byte parity. Не проверяет новый CT2 backend |
| Mac MLX→TTS | MacRuntimeTests/StreamedSpeechIntegrationTests/testDefaultMLXStartsRealSpeechBeforeTranslationCompletes | KAT_STREAMED_SPEECH_INTEGRATION=1, KAT_MLX_INTEGRATION=1, KAT_MLX_MODEL_PATH, KAT_IRINA_PATH | Настоящие MLX и Irina, порядок/полнота и ранняя подача PCM; CapturedSpeechPlayer. Нет микрофона/ASR/слышимого динамика |
| Mac AppModel при изменившейся комбинации | MacRuntimeTests/MacMLXIntegrationTests/testIsolatedAppModelTranslationLifecycle | Существующий полный acceptance env/resource receipt | Повторять только при конкретно изменившемся маршруте. Text RU↔EN, partial cancel, reuse, unload/reload/shutdown |
| Mac residency/chunks при изменении этого пути | MacRuntimeTests/MacMLXIntegrationTests/testResidentModelAndOptionalChunks | KAT_RESIDENCY_INTEGRATION=1, KAT_LONG_FIXTURE, KAT_RESIDENCY_OUTPUT | Warm reuse, idle reload, chunks, cancel. Не OS memory-pressure/фон |
| Mac компактные routes | MacRuntimeTests/CompactModelsIntegrationTests/testDeviceProbeIndex2BAndOpusDirections | KAT_COMPACT_INTEGRATION=1; research Index2B и zle-de/de-zle | Запускает DeviceProbe и модели; не минимальный smoke только CT2. В snapshot требуется отдельная подготовка model-store paths |
| iOS Index MTP2 | ArticleRuntimeTests/IndexMTPIntegrationTests/testCancelledOverlongRequest и testInferenceCancellationLimitsAndReuse | KAT_MTP_INTEGRATION=1, существующая модель через ModelStore, index-mtp-cases fixture | Cancel до/во время работы, лимиты, >512 prefill, контекст, recovery; сохраняет diagnostic JSON в Documents. Нет автоматического ASR/TTS/download |
| iOS voice resources | ArticleRuntimeTests/IndexMTPIntegrationTests/testProductionPipelineWithVoiceResources | KAT_MTP_INTEGRATION=1, уже установленные ASR/MT/TTS | Реальная подготовка ресурсов и text→translation→speech; audio:nil, значит распознавание не проверяется |
| iOS записанный звук/Auto | AudioImportIntegrationTests либо выбранные VoiceAutoRoutingIntegrationTests | Только заранее проверенные fixtures/установленные модели и отдельный test host | Требуется отдельная координация устройства. Некоторые VoiceAuto tests скачивают модели или ждут физического собеседника; не запускать класс целиком |
| Фон/возврат, OS memory pressure, GUI Text/Voice/OCR, обновление/откат | Отдельный сценарий реального приложения/устройства | Только после согласования свободного устройства/окна | Ни одна указанная фильтрация автоматически не подтверждает эти пункты |

## Готовый launcher для существующего Mac host

Найден уже собранный изолированный host:

<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3

Его ранее подписанный sandbox, bundle ID и data/temp guards сохраняются. Существующий xctestrun:

<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/DerivedData/Build/Products/KatTranslatorMac-no-option-overrides.xctestrun

Новый scripts/research/mac-index-runtime/prepare_e11_existing_host.py только готовит копию xctestrun и launch.json. Он не вызывает Xcode, подпись, installation или XCTest. Выбирает единственный MacRuntimeTests test group; удаляет MacUITests из копии; разворачивает __TESTROOT__ в прежний Products; проверяет source/receipt/bundle identity. Запуск — только xcodebuild test-without-building из argv launch.json, без -project, сборки и signing overrides.

Пример после того, как public OPUS fixture уже проверен и склонирован в собственный каталог этого host:

```sh
python3 -B scripts/research/mac-index-runtime/prepare_e11_existing_host.py \
  --receipt .build/apple-mlx-integration-2026-12-02/mac-acceptance-r3/acceptance.json \
  --xctestrun <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/DerivedData/Build/Products/KatTranslatorMac-no-option-overrides.xctestrun \
  --output-root .build/translation-continuation-2026-12-01/e11-mac-opus \
  --group opus --reason "Проверка выбранного OPUS пути в готовом приложении после исследования E04–E09" \
  --opus-path <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e11-public-fixtures/opus-gpu-pinned
```

Аналогичная группа speech-tail использует --irina-path в том же owned host. Группа changed-lifecycle требует конкретную причину повторения. Изменившиеся продуктовые источники блокируют старый host: тогда нужна новая изолированная сборка с существующими согласованными настройками. Старый host нельзя объявить проверкой нового runtime.

Модельные файлы этим launcher не копируются. Доступный research OPUS source — model-store/research/opus-gpu-pinned/{zle-en,en-zle}. Для модели голоса нужен заранее подтверждённый public research fixture/каталог; личные настройки/голоса не переписываются. Sandbox не разрешает произвольный путь из Downloads; отсюда требование owned fixture clone внутри host.

В этой подготовке launcher проверен AST/--help, но recipe не исполнялся. После запуска требуется selected test passed, zero skipped, фактический console marker, сохранённый xcresult и pins упакованного runtime. Времена functional test не заменяют парный benchmark.

## Сохранение данных, подпись и установка

Сначала разделить проверку изолированного host и проверку настоящего обновления. Изолированный host сохраняет production data нетронутыми, но сам по себе не доказывает update migration.

- Mac: использовать существующий isolated host либо новый owned snapshot с уже согласованной identity/entitlements. Текущий prepare_app_acceptance.py сам генерирует отдельную ad-hoc identity и entitlements; не запускать его автоматически как будто он только копирует источники. Этот E11 launcher такой генерации не делает.
- iOS: сначала реальный доступный телефон и координация. Сохранить метаданные установленной app identity/build, каталог моделей/receipts, настройки и history manifests локально. При доступном container export сделать локальную резервную копию без публикации личного содержимого. Затем только обновление поверх той же bundle/team identity с имеющимися настройками; без uninstall, reset, очистки контейнера или повторной загрузки неизменённых весов. До/после сверить модели/receipts и пользовательские данные.
- Если требуется новый профиль/ключ/аккаунт или изменение signing settings, это блокер для данной исследовательской сессии. Не добавлять allowProvisioningUpdates и не менять профиль ради обхода. Установка вообще не выполнялась в этой подготовке.
- Откат — прежняя проверенная app/runtime/configuration с той же identity и сохранёнными данными, без удаления моделей. Конкретную миграцию нельзя назвать пройденной без фактического before/after.
- Store/direct/compatible и поддержанные версии ОС учитываются отдельно. Приостановленные соседней сессией export/publication доказательства не являются новой E11 установкой.

Источники карты: scripts/research/mac-index-runtime/prepare_app_acceptance.py; текущие shared xcscheme; scripts/generate-project.py; перечисленные XCTest-файлы; docs/research/TRANSLATION_TEST_PLAN.ru.md раздел «Проверки приложения и интеграция». Source-map SHA receipt расположен рядом.
