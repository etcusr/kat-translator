# E11 — подготовка приёмки на физическом iPhone

Статус: **только чтение исходников и подготовка рецепта**. Обнаружение устройств, Xcode, devicectl, Simulator, сборка, установка, подпись, модельный импорт и инференс в этой подготовке не выполнялись. Доступность физического iPhone неизвестна; её проверит root в отдельном согласованном окне. Подготовка не является PASS приёмки.

Исходный каталог: `<REPO>`. Наблюдавшийся HEAD: `8e6b22b2f7ef7a12529e0162b501929206d38e8a`; selected HEAD после E09/E10 нужно закрепить заново. Полный список 37 небольших входов и их SHA — `observed-inputs.json`. Значения моделей из каталога — ожидаемые входы, не свидетельство их наличия или проверки на устройстве.

## 1. Что именно проверяется

На iPhone остаётся принятая связка **Index GGUF → llama.cpp → Metal → MTP2**. Mac MLX 0.32.5 не относится к этой ветке. `RoutedTranslationBackend.swift` выбирает iOS `LlamaTranslationBackend`; Index 2B использует тот же backend, но результат 2B не доказывает результат 9B.

В штатном C ABI `ot_mt_load` для физического устройства задаёт 4 потока, GPU layers 99 и Flash Attention. Контекст 2048, batch 512, ubatch 128; Swift preflight ограничивает prompt 1536 и учитывает место под ответ. `IndexMTP.cpp` задаёт два draft token и greedy sampling. `OfflineTranslatorApp.init` устанавливает `GGML_METAL_NO_RESIDENCY=1`; это сохраняется в обоих вариантах. Выбор модели, sampler, веса, tokenizer/template/EOS, ASR и TTS во время сравнения runtime не меняются.

У загрузчика есть реальный fallback: неуспешная MTP allocation приводит к новому обычному контексту. Поэтому непустой перевод ещё не доказывает работу MTP2. Для заявленной связки нужны фактический загруженный binary и сообщение `Kat Index: MTP enabled, 2 draft tokens` после загрузки в том же AppPID. Если marker отсутствует, фиксировать «MTP не подтверждён», затем выяснить причину; не переименовывать такой запуск в MTP2. Само сообщение также не является полной проверкой Metal: нужны platform/slice и фактический device/backend trace.

E05 на iOS использует `translateReadySequentially`: готовые Text/OCR элементы идут последовательно. E06 оставляет один direction context; Mac LRU2/DispatchSourceMemoryPressure не включаются на iOS. На телефон распространяются общие Swift ready API и исправление владельца отмены. Проверка должна подтвердить scalar fallback, порядок, смену направления, отмену и следующий запрос; ускорение Mac batch/cache ей не приписывается.

## 2. Существующие проекты и конкретная граница изоляции

| Вход | Наблюдение | Допустимое применение |
|---|---|---|
| `apps/ios/OfflineTranslator.xcodeproj` | Защищённый текущий project SHA `34321a1092be473752e7a713ce8274ce30eac301614858d9172774f1af7d3d88`; приложение `app.kattranslator`, extension `app.kattranslator.downloads`, UITests; Automatic signing; iOS 18.0 | Сборка исходного продукта в новой DerivedData без изменения проекта или подписи. Установка только после отдельного решения о конкретном контейнере |
| `.build/audit-lab-2026-10-22/source/apps/ios/OfflineTranslator.xcodeproj` | По документированному пути project отсутствует | Старый README не является существующим готовым host |
| `.build/ios-coreml-voice-cycle-2026-10-20/source/apps/ios/OfflineTranslator.xcodeproj` | Project сохранён, SHA `6f8e0174310a82b0eb9a52ed84eb8b6dd3a65b8842d0bb51f046ee94b19d9397`; `app.kattranslator.voicelab`; исходные entitlements совпадают с текущими | Источник прежних лабораторных настроек и схемы; пока не готовый selected host |

У старого Voice Lab в shipping source graph отсутствуют пять нынешних файлов: `DownloadContinuedTask.swift`, `MicrophoneActivityView.swift`, `PackageShortcut.swift`, `OCRSettingsView.swift`, `SettingsNavigation.swift`. Вместо них присутствуют старые `ResearchCoreML.mm` и `ResearchTrace.swift`. В нём 83 app source entries против 86 у текущего проекта. Смена содержимого файлов без восстановления точного графа не доказывает сборку выбранной комбинации. Более того, прежний ResearchTrace меняет ASR/CoreML, typed defaults и обнуляет свой журнал. Его нельзя включать целиком для E11.

**Не запускать старые prepare/provision целиком.** Audit `prepare.py` меняет bundle ID, Info, generator и пересоздаёт проект; CoreML helper меняет ASR. Audit provision при уже установленной лаборатории предлагает удалить её, а Whisper оставляет для сетевой загрузки. Ни удаление неизвестной лаборатории, ни такая смена ASR не нужны E11.

Сохранённая схема включает `TranslatorUITests`, без pre/post actions. Штатный app target содержит Live Activity extension; лабораторная прежняя конфигурация может не включать его в достижимый build graph. Отсутствие extension в лаборатории следует явно записывать как границу; продукционный build проверяет исходный graph отдельно.

### Развилка после фактического device preflight

1. **Есть согласованный собственный disposable контейнер и актуальный owner lab project.** Root закрепляет их принадлежность, exact source graph, существующие settings/entitlements и подготовленные ресурсы; использует новый owned clone без правок signing/bundle/entitlements. Это предпочтительный путь записи тестовых данных.
2. **На конкретном iPhone отсутствует продуктовый app/container, либо этот контейнер уже подтверждён как собственный disposable.** Можно рассмотреть исходный product project с его существующим ID/settings. Само отсутствие приложения в списке не доказывает отсутствие всех сохранённых данных; решение о чистом контейнере и установке принимает root по фактическому состоянию. После этого создаются только свои fixtures.
3. **Установлена личная Kat с неизвестной/ценной историей.** Не заменять её и не запускать intrusive UITests. Нужен актуальный отдельный host или отдельно согласованный, проверяемый update route с сохранением данных. Текущий рецепт такого production update не имитирует.

Исходные signing/accounts/keys/profiles не читать и не менять в исследовательской подготовке. Root проверяет доступность уже существующего способа подписи через соседнюю сессию. При фактическом отказе фиксировать точную стадию/ошибку и продолжать независимые Mac gates.

## 3. Будущая последовательность — выполняет root

Все команды ниже — **неисполненный рецепт**. Реальный UDID и device name остаются в приватной локальной квитанции.

### P0: окно, устройство, входы

- Получить локальный coordination lease на Xcode/устройство; проверить отсутствие конкурирующих GPU-серий и Simulator. Сам факт физического устройства фиксировать по свежему inventory, типу, platform и реальному подключению, а не по имени «iPhone».
- Пример будущего read-only discovery: `xcrun devicectl list devices --json-output <private-new-path>`, затем device details/apps для выбранного ID. Root проверяет установленный CLI, pairing/developer availability и право использовать это устройство; не менять настройки устройства автоматически.
- Зафиксировать модель iPhone, iOS/build, доступный процессу бюджет, thermal category, питание, способ связи, текущие установленные Kat/lab версии и фактического владельца контейнера. Находка «simulated» не заменяет физический телефон; недоступность именно этого телефона не означает, что всё оборудование отсутствует.
- Определить модель, которая реально установлена и пригодна для данного телефона. Не принуждать загрузку 9B ради теста, если устройство/бюджет её не допускает. 2B и 9B маркируются отдельно; отсутствие 9B-проверки остаётся ограничением.
- Закрепить selected source, исходный защищённый project, обычные runtime slices/headers/resources, модели/receipts и настройки. Полные SHA runtime/весов выполняются только здесь, в разрешённом окне, не в этой подготовке.
- iOS Whisper override — Q8: ID `whisper-large-v3-turbo-q8_0`, 874188075 bytes, SHA `317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1`. Mac F16 из E11 нельзя молча приписать телефону. Допустим существующий явно закреплённый ASR, одинаковый в обеих сравниваемых ветках.
- Перед первым AppModel startup сохранить перечень собственных моделей, settings и истории. Launch arguments со строкой `NO` не гарантируют typed Bool readers; использовать проверенную typed настройку в своём контейнере и возвращать прежнее значение. Настройка recognizer может сохраняться при normalization.

### P1: original product build-only

После source/settings freeze, в новом owned output, использовать уже существующий проект:

```text
/usr/bin/xcodebuild
  -project <REPO>/apps/ios/OfflineTranslator.xcodeproj
  -scheme OfflineTranslator
  -configuration Release
  -destination generic/platform=iOS
  -derivedDataPath <new-owned-physical-build-root>
  -jobs 4
  build-for-testing
```

Команда задаётся argv, а не строкой shell с непроверенными значениями. `DEVELOPER_DIR` соответствует согласованному существующему Xcode. Не добавлять `-allowProvisioningUpdates`, export/archive, новый team/profile, `CODE_SIGNING_ALLOWED=NO`, иной bundle ID или signing override. Подготовить start/end, argv/env whitelist, exit/log и before/after source/settings hashes. Проверить фактические bundle IDs, iOS arm64, min OS, embedded frameworks, подпись и entitlements штатным способом. Signed generic build не является физическим запуском.

`build-for-testing` не запускает устройство. Точный xctestrun определяется по результату этой сборки. Для opt-in тестов записать test-runner environment в отдельный owned run xctestrun и закрепить его до запуска; одного shell environment без подтверждения передачи недостаточно. `test-without-building -xctestrun <frozen> -destination id=<private-ID> -only-testing:...` применяется только после container/install gates. Установка runner/app является отдельным действием и учитывается как таковая.

### P2: короткий функциональный маршрут

Минимальная полезная приёмка текущей iOS ветки — полный набор ниже; маленькое количество кейсов даёт функциональное свидетельство, не итоговый p95 benchmark.

| Шаг | Реальный путь | Проверяемый результат |
|---|---|---|
| Два коротких Text RU→EN и EN→RU | UI → ConversationPipeline → выбранный Index/llama | Смысл, отрицание, числа/участники; непустой полный ответ; MTP marker; следующий запрос без перезапуска |
| Один обычный документ из 3 абзацев | Production planner/chunks | Все абзацы/последняя инструкция сохранены, нет смешивания полей, progress завершается; фактическое число pieces записывается, один piece не доказывает multi-chunk coverage |
| Два OCR блока + закрытие камеры | Реальный camera/import → OCR → translation, matching boxes/order | Использованные OCR input и фактические bbox/output сохранены. После close отсутствует позднее обновление старого scene; подготовленный Voice возвращается |
| OPUS Big и одна пара directions, если пакеты присутствуют | iOS native scalar fallback | Ready items сохраняют порядок; направление A→B→A корректно, старый context не используется после смены; cancel→reuse. Нет утверждения о batch8/LRU2 |
| Короткий закрытый аудиофайл | Продуктовый diagnostic import → ASR → MT → TTS/проигрыватель | Фактический PCM/hash, ASR-текст, MT-текст, выбранные модели, непустой синтез; inputMode=file. Не микрофонный тест |
| Одна реальная акустическая фраза и следующая запись | Микрофон iPhone → preprocessing/ASR → MT → воспроизведение | Распознанный текст, перевод, завершение проигрывателя, освобождение audio session для следующей записи. Слышимость подтверждается независимым наблюдением/записью, а не кнопкой Share Audio |

Для акустического входа допустим новый собственный заранее записанный/синтезированный стимул, проигранный во время записи реального iPhone. Он маркируется как «synthetic stimulus through live microphone»; это не human speech quality corpus. Не воспроизводить звук и не записывать окружение без согласованного окна. Файловый прогон можно выполнить раньше и сохранить полезный частичный результат.

`fixtures.json` содержит два известных ориентировочных примера из нынешнего UITest и отдельные собственные новые Text/OCR/lifecycle inputs; 100 heldout не открывались. Можно переиспользовать четырёхчастный закрытый E11 Mac audio recipe, сохранив фактические созданные bytes/PCM; RU-часть является минимальной для этого устройства. Новые кейсы не увеличивают независимую выборку при многократном повторении.

### P3: lifecycle — обязательные точные границы

- **Cancel during preparation/load:** начать реальную load, дождаться `load.start`, отменить через доступный UI/API, записать cancel time, завершение worker и UI. C ABI load не принимает cancel flag; поэтому нельзя обещать немедленное прерывание allocation. Критерий — отсутствие позднего готового результата/автозапуска, безопасный drain/unload, затем успешный новый запрос. Если отмена UI во время load не доступна — recorded gap, не выдуманный PASS.
- **Cancel during generation:** после реального partial/progress отменить, сохранить код/поздние callback timestamps, убедиться, что старый текст больше не попадает в новый result/history. Выполнить новый короткий запрос в том же AppPID; сравнить с контрольным ответом. Отмена на таймере без подтверждённой стадии не называется decode cancellation.
- **Background/foreground:** отдельно из idle и из generation; current AppModel.background отменяет session. При живой записи он завершает capture с background time и откладывает processing до foreground — проверять именно это поведение. Не требовать продолжения GPU-инференса в фоне. После возвращения — чистый следующий запрос и запись.
- **Unload/reload/switch:** через обычный app API/UI, без удаления пакетов, три последовательных цикла. Все ожидаемые ресурсы освобождаются/переиспользуются; footprint в конце сравнивается при одинаковом idle/drain interval. Exact return to zero не требуется.
- **Memory warning:** если произошло реальное OS-событие, сохранять его происхождение и фактическую реакцию. В записи приложение сохраняет capture и облегчает pipeline; вне записи возможны освобождение/выгрузка и последующая подготовка. Вызов `memoryWarning()`/ручной notification — лишь injection. Не запускать принудительное исчерпание памяти или системное давление в этой короткой приёмке. Если естественного warning не было, OS delivery остаётся непроверенным.

## 4. Что дают нынешние точные тесты

В `TranslatorUITests` можно выбирать строго отдельные методы, после собственной настройки/restore и проверки соответствующих моделей:

- `testLiveVoiceCycleWithIndex`: opt-in `KAT_IOS_VOICE_CYCLE=1`, два recognizer режима automatic/whisper, hardcoded Index 9B, фраза с «вокзал/station», реальный микрофон и следующая запись. Требует внешнего acoustic stimulus; full source/output надо дополнительно проверить, проверки двух слов недостаточно. UI playback complete и Share Audio не доказывают слышимый звук.
- `testLiveMicrophoneWithWarmIndex`: opt-in `KAT_IOS_LIVE_MIC=1`, MT перед микрофоном, pause/resume и растущий recording timer. Завершает процесс до ASR; это не fullchain.
- `testLargeTextProgressAndCancellation`: наблюдаемый UI progress, cancel, новый короткий перевод. Повторяемый input является stress, не качеством; тест не устанавливает native prefill/decode phase и не проверяет все поздние callbacks.
- `testPreparedVoiceReturnsAfterCamera`: два camera open/close; доказывает ready-state restoration, не реальный OCR semantics.
- `OpusUITests/testInstalledOpusTranslatesSixDirections`: только Big EN↔RU/UK/BE, семантический assert слабый (18:45, output!=source); требует дополнительного полного разбора. Не является тестом отдельных direction packages.

Не запускать весь класс: есть скачивания, Store screenshots, устаревшие candidate-model checks и действия, сохраняющие настройки. `testNativeQ8UpgradeAndDiagnosticFiles` может инициировать сеть; не нужен для этого этапа. `testIndex9ShortProbeAndSwitchBack` меняет выбранную модель и оставляет OPUS Big; имя «SwitchBack» не означает восстановление произвольного исходного выбора.

Старый `LabDriverUITests/testActions` полезен как remote control только после отдельной регистрации в своём актуальном host. Его отсутствие элемента даёт XCTSkip; для приёмки нужны фактические выполненные шаги, zero skip и отдельные asserts. Команды Siri, системные Settings/media reset и удаление приложения не входят в минимальный маршрут.

## 5. Память, контроль и условия E07

Штатные `OT_MT_MEMORY_TRACE=1`/`OT_TTS_MEMORY_TRACE=1` дают app footprint, lifetime peak, RSS, iOS available-to-app, thermal, PID и stage boundary. Файлы на iOS имеют фиксированные имена в Documents и дописываются: экспортировать их в новый каталог каждого запуска и разбирать по PID/time, не смешивать старые записи. `OT_MT_MEMORY_TRACE_PATH` на iOS не применяется.

Эти граничные samples не являются непрерывным пиком каждой стадии. `ResourceMonitor.peakFootprint` — максимум наблюдаемых samples; native lifetime peak относится ко всему процессу. Для заявления об экономии всей комбинации нужен одинаковый периодический sampler с отметками ASR/MT/TTS и подтверждённым перекрытием их резидентности. Старый ResearchTrace содержит пригодную 100 ms реализацию измерителя, но его configure/ASR/defaults side effects использовать нельзя. Пока актуальный отдельный adapter не подготовлен, это конкретный instrumentation gate. GPU/unified memory не складывать с app footprint/RSS.

**E07 по умолчанию отложен.** Есть только generic C ABI iOS artifact:
`.build/translation-continuation-2026-12-01/e07/ios-generic/libTranslationRuntime-mtp2-ios.dylib`,
SHA `82a9520255e1122d6715c20cdf0c097c61aaebfc36810620bbe763a08cafe0c2`,
source `171527522610996f5f0acf12334e185156ca8f44`, iOS arm64/min18/sdk27.2.
Receipt прямо сообщает no signing/install/device run. Это standalone dylib, не принятый app framework. Условие запуска кандидатной ветки: пригодный физический iPhone + положительный baseline screen + отдельный owned package с проверенными C ABI exports/install-name/rpaths/Metal resources + сохранённый обычный runtime + идентичные app source/settings/fixtures.

Если эти условия выполнены, следующий эксперимент меняет только iOS native runtime. Нужны baseline A и candidate B на одном устройстве, одинаковые GGUF/sampler/MTP2/ASR/TTS и собственные данные. Для state correctness заранее воспроизводятся MTP accept/reject/cancel→reuse и вывод относительно greedy MTP0 с теми же весами; MTP0 здесь отдельная диагностика. Требуется честно подтвердить natural context coverage, а не назвать предобъявленный 4-token guard исчерпанием реального context2048.

Для полезного app-memory сравнения: warmup каждого варианта, независимые fresh AppPID, контроль A в начале/конце и минимум три counterbalanced пары. Рецепт расписания в `recipe.json`: A(initial), A/B, B/A, A/B, A(final). Cold-process load отмечается отдельно от тёплого filesystem cache. Без ~100 завершённых запросов на вариант не заявлять окончательный p95. Drift >5% ⇒ точный выигрыш скорости inconclusive, даже при хороших outputs.

Условие memory promotion: примерно ≥15% уменьшения **whole-app** peak либо воспроизведённое устранение OOM в том же сценарии, без нового существенного смыслового дефекта, потери отмены/переиспользования и ухудшения first-phrase/p95 более ~5% сверх шума. M1 native-process footprint −37.62% не равен экономии iPhone app. Если улучшение/coverage не подтверждены — вернуть retained baseline binary/config без удаления моделей/истории; не менять общий iOS runtime.

Сравнение E11 с историческим B0 на iOS требует точного iOS source/runtime baseline, не Mac B0 MLX 0.32.2. Если весь исторический iOS app не сохранён, возможна честная реконструкция frozen source с общим harness и одинаковым toolchain, после проверки необходимых dependencies. Этот документ её не выполняет; без такого контроля нельзя заявить суммарный выигрыш относительно B0 на телефоне.

## 6. Сохранение и завершение

Каждый реальный запуск: новый каталог, source/settings/runtime/model receipts, argv/env whitelist, schedule, AppPID, full source/output, PCM/изображения собственных fixtures, timestamps, failures/cancel events, raw memory/thermal, xcresult и решение. Device IDs, частные настройки и подпись остаются локально. Краткий отчёт содержит только availability/type/state и агрегаты.

До/после собственной приёмки сравнить model IDs/paths/hash receipts, settings и history/attachment identities; тестовые записи заранее помечены своим run ID. Не чистить личную историю/модели и не удалять неизвестную лабораторию. Прогон fresh lab или owned container — отдельное свидетельство; он не доказывает сохранность данных реальной установленной production Kat при обновлении.

При занятом/неподключённом телефоне, отсутствии существующей подписи, неподходящем host graph или недоступном безопасном контейнере статус соответствующей ветки **pending с конкретной причиной**, остальные E11 Mac/packaging gates продолжаются. Физическая приёмка, live microphone, audible latency, OS pressure delivery и production update перечисляются раздельно.
