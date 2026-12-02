# E05: Swift/Core candidate implementation

Хост: M1 Max; 1 декабря 2026 PST / 2 декабря MSK. Candidate source freeze; acceptance ещё не объявляется. Production changes здесь обратимы, исходники до изменений сохранены root в `e05-integration-baseline`. Этот набор не содержит изменений E06.

## Изменение

`TranslationBackend.translateReady` — явный opt-in для готовых Text/OCR inputs, с ordered per-item progress/completed callbacks и serial fallback. `TranslationReadyResult.processingSeconds` считает общую работу один раз; отдельные items содержат text/fragments. Routing и retention передают новый метод через прежнюю lease.

Text: только `audio == nil && activeMode == .text` для opusBig/opusDirections. OCR: готовые блоки текущего scene, не более8 уникальных cache keys за один вызов; боксы/порядок сохраняются. Voice/Quick/audio import/preview используют scalar API.

Общий `OpusTextSegments.translateReady` использует прежнее sentence splitting + TranslationWork, лимиты480 input/960 aggregate и ограниченное окно. Mac Big — max8, Mac directions — max2. Успешные соседние результаты сохраняются при code1 и не генерируются снова; делится только текущая limited часть. Абзацы и монотонный progress сохраняются. Индивидуальный EOS/512 output контролируются worker/native implementation.

Mac Big wire: run_batch/id/source/target/texts[], outer0 с ordered items{code,text?}; outer2 отменяет весь пакет, outer−1 сохраняет прежний failure/restart contract. Native Swift использует согласованный `ot_opus_run_batch_direction` с Int32 capacities/codes. iOS и legacy native Big идут через последовательный fallback. Native C++/header/framework и Python worker принадлежат другим владельцам и не включены в этот source freeze.

## Что проверено

- Синтаксический `xcrun swiftc -frontend -parse -swift-version 5` всех17 файлов: exit0, diagnostics отсутствуют.
- `git diff --check` только этих файлов: exit0.
- Перечень и SHA источников сохранены в manifest; копии — в tree.
- Сборка, Swift typecheck, unit tests, real inference, app acceptance и физический iPhone **не выполнялись этой задачей**. Parse не заменяет перечисленные проверки.

## Предлагаемая проверка после освобождения M1

Один запуск относящихся Swift package suites:

```sh
xcrun swift test --package-path shared/packages/OfflineCore \
  --scratch-path .build/translation-continuation-2026-12-01/e05-swift-package-tests \
  --filter 'OpusModelTests|TranslationProgressTests|RetainedTranslationTests|ImageTranslationTests|ConversationPipelineTests'
```

Suite extensions охватывают: mixed success/limit с успешным соседом ровно один раз; budget960; отмена после возвращения вычисленного пакета без publication; OCR boxes/aggregate timing/cache duplicates; late scene/progress/close для Index/Big/directions; Text opt-in при scalar Voice/Quick; retained lease/reload/cancelled waiter. Это model-free contract tests, не качество модели и не performance.

Для **нового same-settings isolated Mac host** использовать recipe владельца host; не запускать эти тесты в устаревшем bundle. Exact XCTest filters:

- `MacRuntimeTests/OpusRoutingTests/testSwitchingRoutesTranslationAndUnloadsPreviousEngine`
- `MacRuntimeTests/MacIntegrationTests/testOpusReadyBatchWireRetryCancellationAndReuse`
- `MacRuntimeTests/MacIntegrationTests/testOpusDirectionRoutingOnQueue`
- `MacRuntimeTests/MacIntegrationTests/testOpusCancellationKeepsWarmWorker`
- `MacRuntimeTests/OpusGPUIntegrationTests/testRealReadyBatchesTextOCRAndScalarVoiceParity`
- `MacRuntimeTests/OpusGPUIntegrationTests/testRealDirectionsReadyBatchAndScalarParity`
- `MacRuntimeTests/OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse`

Фильтры передаются как `-only-testing:<filter>` в существующую команду xcodebuild helper; project/scheme/entitlements/signing здесь не изменялись. Первые4 — routing/model-free wire. Остальные — реальные opt-in веса, запускать последовательно.

Новые реальные tests требуют:

- `KAT_OPUS_GPU_TEST=1`, `KAT_OPUS_GPU_PATH`: Big FP16 package root в разрешённом isolated host tree.
- `KAT_OPUS_DIRECTIONS_TEST=1`, `KAT_OPUS_DIRECTIONS_PATH`: уже подготовленный TranslationPackages root с packageID/receipt.json и установленными zle-de/de-zle. Тесты не создают ссылок на production data.
- `KAT_E05_RESOURCE_RECEIPT`, `KAT_E05_RESOURCE_SHA256`: receipt schema1 с `files: {relative_to_app_Contents: sha256}`. Обязательны worker `Resources/OpusPython/opus_gpu.py` и бинарь OpusRuntime.framework; SHA самого receipt и каждого указанного packed файла проверяются до inference. Postbuild recipe отдельно сопоставляет signed native code/data с frozen framework.

Big:8 известных источников E05 en-maintenance + en-travel; scalar → ready Text → ImageTranslationSession OCR → request-level cancel → scalar recovery/PID reuse → unload. Directions:4 известных e05-ru-de-delivery через Swift pointers/native batch2 + reverse de-ru-museum, request-level cancel/recovery. Полные исходники/ответы выводятся строками `E05_APP_OUTPUT`; resource pins — `E05_APP_RESOURCE_PINS_OK`.

Cancel через100ms здесь **не доказывает конкретную фазу decode**. Для неё root использует отдельный observed native/worker probe. Новые real tests — integration parity известного корпуса; они не являются свежей смысловой оценкой и не скрывают ранее принятую эквивалентную формулировку sensor из directions E05.

## Границы

Нет изменений signature/account/provisioning/project/deployment target, моделей, настроек UI или E06 cache. Применимость native iOS compile и физический iPhone — отдельные уровни E11. Финальный выбор production зависит от самостоятельного confirmation и app checks у root.
