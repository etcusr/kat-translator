# E11: сохранность собственных данных между реконструированными Bn и selected

Статус: **исходники подготовлены; сборки, stage, запуск приложения и приёмка этого сценария не выполнялись**. Root выполняет все дальнейшие операции только в отдельном последовательном окне M1 Max. Во время E09 этот helper не запускать.

Файлы:

- `scripts/research/mac-index-runtime/e11_update_fixture.py`
- `scripts/research/mac-index-runtime/e11_update_preservation.swift`

Основная E11 r4 подготовка и успешные B0-r2/Bn-r3 hosts не меняются. Новый Swift добавляется только к копиям зарегистрированного `MacMLXIntegrationTests.swift` внутри нового update-host. Нужны две новые сборки, поскольку прежние бинарники не содержат этого теста; их повторная сборка или изменение не требуется.

## Что именно проверяется

Две свежие реконструкции используют один собственный `test-data` и прежний disposable bundle/container. Before — исторический Bn `7539b10`, MLX 0.32.5, pre-E05 OpusRuntime `cf550b3d…`; after — выбранный root commit, тот же MLX 0.32.5, принятый E05 native `0006f373…`, соответствующие выбранному commit sources. Это не установка поверх обнаруженной production-версии и не испытание App Store обновления.

Before вызывает реальные API `MacIndexPackage.restore`, `OpusPackage.restore` и двух `OpusDirectionPackage.restore`. Собственные копии сначала лежат в нормальном product staging `DevelopmentModels`; приложение само устанавливает и проверяет пакеты через PackageStore, создаёт свои `receipt.json`. Broad `PackageDownloadCoordinator.restore/AppModel.prepare` в этом сценарии не вызывается, чтобы не запускать посторонний retirement/download flow.

Набор: Index8 + Big18 + две EN↔ES directions по5 файлов =36 частей моделей и4 package receipts. В before через реальные AppModel/ConversationPipeline выполняется Text EN→ES, записывается обычная история перевода. Через TranslationHistory сохраняется одно собственное синтетическое русское аудио. Это закрытый файл; live mic, слышимое воспроизведение и перекодирование WAV в M4A не заявляются. Product API сохраняет исходные байты под своим именем вложения; тест дополнительно проверяет, что AVAudioFile читает их.

After сначала читает сохранённые настройки и историю, затем проверяет:

- те же bundle ID, sandbox home и shared data root; новый фактический AppPID;
- семантически те же выбранные persistent preferences;
- неизменные model IDs, пути, размеры, SHA256, inode и modification date всех36 частей и4 receipts;
- те же ID, даты, типы, языки и тексты записей истории, SHA/размер аудиовложения;
- новый реальный Text запрос создаёт ровно одну новую запись, сохраняя прежние записи и модели.

Опциональный rollback запускает сохранённый before-бинарник на candidate-created данных и проверяет их чтение, затем ещё один реальный Text запрос. Это ограниченная обратная совместимость этих собственных данных, не полноценный механизм восстановления production-приложения.

## Границы и сохранность

Используется один новый прямой дочерний путь принятого host parent:

`<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Update-20261201-r1`

Источники/DerivedData before и after раздельны, test-data общий. Bundle ID, project, signing xcconfig, entitlements и scheme копируются байт-в-байт из принятого host. Учётные записи, ключи, provisioning, TCC и настройки подписи не меняются. Фактические signed entitlements должны совпасть с прежними; чтение `codesign -d` не является повторной подписью.

До AppModel init тестовый startup hook сохраняет persistent domain disposable приложения в `update-control/original-defaults.plist`. Если уже есть чужая pending download queue, запуск останавливается; очередь не очищается. Главный window startup prepare пропускается только при явном update-fixture env. Существующий полный `mlxAcceptanceModel()` guard вызывается без ослабления в каждом тесте, включая cleanup: container/data/tmp,8 pinned Index weights и actual resource receipt.

Cleanup восстанавливает только объявленные затрагиваемые ключи; модели и историю сохраняет. Учтён `unfinishedAutomaticModelLoad`, который реальный AppModel.load может удалить. Root резервирует disposable container до cleanup, в том числе при функциональном сбое; другую acceptance-сессию с тем же bundle ID параллельно не запускать.

Сценарий не доказывает отсутствие всего сетевого трафика. Он проверяет отсутствие активных model-download/verification transfer состояний и receivedBytes=0 у реальных downloader objects, не инициируя start/download APIs.

## Предварительная проверка исходников

`source-checks-r3.json` (после узких поправок независимого review):

- Python AST PASS.
- Swift frontend parse нового combined Bn test source и startup source:2/2, exit0.
- Четыре точных selector; await внутри XCTest/require autoclosures не найден.
-12 используемых storage/API/catalog sources совпадают между Bn и current tree.
- Все9 файлов основного E11 manifest r4 неизменны.

Это self-review и syntax-level проверка. Swift typecheck, actual app build и XCTest здесь ещё не выполнены. Независимое source review отложено до завершения E09 blind review. Первые черновые checks сохранены отдельно, не подменены финальными.

## Рецепт подготовки после выбранного source commit

Все команды ниже — будущие операции root. Нельзя запускать одновременно с моделями, Simulator, другой сборкой или измерением. `selected-combination` берётся из HEAD при freeze; root сначала завершает/фиксирует применимые E09/E10 изменения. Freeze сохраняет фактический commit, дальнейшая смена HEAD его не подменяет.

```bash
cd <REPO>

KT_UPDATE_ROOT='<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Update-20261201-r1'
KT_RESEARCH='.build/translation-continuation-2026-12-01'
KT_HOST_HELPER='scripts/research/mac-index-runtime/e11_prepare_app_host.py'
KT_UPDATE_HELPER='scripts/research/mac-index-runtime/e11_update_fixture.py'

python3 -B "$KT_HOST_HELPER" freeze --variant bn-reconstruction \
  --host-root "$KT_UPDATE_ROOT" --output "$KT_RESEARCH/e11-update-before-freeze-r1"
python3 -B "$KT_HOST_HELPER" freeze --variant selected-combination \
  --host-root "$KT_UPDATE_ROOT" --output "$KT_RESEARCH/e11-update-after-freeze-r1"

python3 -B "$KT_UPDATE_HELPER" freeze \
  --before-freeze "$KT_RESEARCH/e11-update-before-freeze-r1/freeze.json" \
  --after-freeze "$KT_RESEARCH/e11-update-after-freeze-r1/freeze.json" \
  --output "$KT_RESEARCH/e11-update-plan-r1"

python3 -B "$KT_UPDATE_HELPER" prepare \
  --plan "$KT_RESEARCH/e11-update-plan-r1/plan.json"

python3 -B "$KT_UPDATE_HELPER" build \
  --prepared "$KT_UPDATE_ROOT/update-control/before-preparation.json"
python3 -B "$KT_UPDATE_HELPER" build \
  --prepared "$KT_UPDATE_ROOT/update-control/after-preparation.json"
```

Не вызывать обычный generic host `prepare` для этих двух freeze: нужен специальный update `prepare`, который создаёт before/after под одним root. Новый helper закрепляет core r4 SHA `227424f3a54763784edc219244bad0677a26e62e2e6c6afdfc502a844bc70658`; замена core helper требует новой reviewed recipe/freeze, не обхода проверки.

Prepare выполняет тяжёлую проверку runtime inventory, APFS clone в каждый owned source и исходный `validate_prepared`, не меняя runtime/validator. Build запускает только exact prepared `build-for-testing`, сохраняет argv/env/PID/start/end/exit/log и source/settings до/после в `before/root-build-r1`, `after/root-build-r1`. Build не запускает тесты или модели. Фиксированный output не перезаписывается; при необходимости исправления создать новый host/freeze с новой ревизией.

## Stage и seal

Вход stage — уже успешно созданный E11 public fixture stage, например B0-r2 `e11-inputs/stage.json`. Его SHA берётся из сохранённого успешного stage receipt; ниже `KT_FIXTURE_STAGE_SHA` необходимо задать фактическим значением, которого на момент подготовки ещё нет.

```bash
KT_FIXTURE_STAGE='<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-B0-20261201-r2/e11-inputs/stage.json'
python3 -B "$KT_UPDATE_HELPER" stage --host-root "$KT_UPDATE_ROOT" \
  --fixture-stage "$KT_FIXTURE_STAGE" --fixture-stage-sha256 "$KT_FIXTURE_STAGE_SHA"
```

Stage клонирует только заранее проверенные публичные model/audio fixtures в новый собственный root и заново сверяет размеры/SHA с pinned catalogs. Новые загрузки и чтение пользовательской истории не нужны. Нормальные package receipts появятся только после реального seed app restore.

Для каждого phase after успешного build: получить actual app path и единственный соответствующий `.xctestrun` из его DerivedData, не угадывать SDK basename. Expected app path — `PHASE/DerivedData/Build/Products/Release/Kat translator.app`; при отличии использовать фактический путь из build. Пример before:

```bash
KT_PHASE='before'
KT_APP="$KT_UPDATE_ROOT/$KT_PHASE/DerivedData/Build/Products/Release/Kat translator.app"
codesign -d --entitlements :- "$KT_APP" \
  > "$KT_UPDATE_ROOT/update-control/$KT_PHASE-signed-entitlements.plist" \
  2> "$KT_UPDATE_ROOT/update-control/$KT_PHASE-entitlements.log"

python3 -B "$KT_UPDATE_HELPER" seal \
  --prepared "$KT_UPDATE_ROOT/update-control/$KT_PHASE-preparation.json" \
  --app "$KT_APP" --xctestrun "$KT_ACTUAL_XCTESTRUN" \
  --signed-entitlements "$KT_UPDATE_ROOT/update-control/$KT_PHASE-signed-entitlements.plist"
```

Повторить с `KT_PHASE=after` и фактическим after xctestrun. Только считывание подписанных entitlements; не вызывать codesign без `-d`. Seal проверяет actual native sections, frozen worker bytes, весь pinned Index runtime и допустимые frozen bundler omissions. Полный resource map включает app binary, Frameworks, IndexPython, OpusPython, standalone Python stdlib и WayuPython. Immutable before/after resource/seal receipts не перезаписываются.

## Запуск фаз и доказательства

Activate не запускает XCTest. Он готовит exact one-method launch receipt/xctestrun и переключает только собственный active `resource-freeze.json`, сохраняя прежний receipt. Неизвестный активный receipt не перезаписывается. Старые E05/E06/E11 fixture env очищаются и в base, и в actual XCTest target; bundled Frameworks стоят первыми в DYLD paths.

```bash
python3 -B "$KT_UPDATE_HELPER" activate \
  --sealed "$KT_UPDATE_ROOT/update-control/before-sealed.json" --action seed
```

Root исполняет ровно `argv` из `update-launches/seed/launch.json` с его `cwd` и `environment`, без подмены xctestrun и без start_new_session. Сохранить operation start/end/PID/exit, полный stdout/stderr и native-load proof. Далее сохранить настоящий `xcrun xcresulttool get test-results summary --path …/test.xcresult` как `update-launches/seed/summary.json`. Требуются exit0, total1/passed1/failed0/skipped0 и immutable seed report/snapshot; одного exit0 или отсутствия skipped rows недостаточно. Поле окружения в launch receipt называется `environment` и содержит prepared command environment.

После успешного seed:

```bash
python3 -B "$KT_UPDATE_HELPER" activate \
  --sealed "$KT_UPDATE_ROOT/update-control/after-sealed.json" --action verify \
  --seed-summary "$KT_UPDATE_ROOT/update-launches/seed/summary.json"
```

Тот же порядок exact launch/полный log/actual summary; результат — `update-results/verify/report.json`, сохранённый candidate snapshot. Verify не переписывает source preference values перед сравнением. При failed seed/verify дальнейшее функциональное испытание остановить, evidence сохранить; cleanup выполнить отдельно.

Опционально, если root включает реальную rollback-проверку:

```bash
python3 -B "$KT_UPDATE_HELPER" activate \
  --sealed "$KT_UPDATE_ROOT/update-control/before-sealed.json" --action rollback \
  --verify-summary "$KT_UPDATE_ROOT/update-launches/verify/summary.json"
```

Запустить exact prepared rollback launch, получить ещё1 actual PASS/0skip и report. Не выдавать лишь наличие before binary за проверенный rollback.

Обязательное завершение, в том числе после функционального сбоя:

```bash
python3 -B "$KT_UPDATE_HELPER" activate \
  --sealed "$KT_UPDATE_ROOT/update-control/before-sealed.json" --action cleanup
```

Запустить exact cleanup launch и сохранить actual summary/report. Cleanup не требует успешного seed/verify summary, но требует original preference backup и полных fixture/resource guards. Если исходная проверка не дошла до backup, preference side effects не были разрешены; причину остановки записать. Если cleanup не запускается из-за реального fixture/launch blocker, не объявлять preferences restored: сохранить backup, blocker и точный следующий шаг, без правки guard/TCC.

В конце перепроверить small source/config/receipt pins, фактические модели/history records из reports и отсутствие неожиданных skipped/failed rows. Основная combined ASR→MT→TTS, memory,100warm и physical-device приёмка остаётся отдельной; этот сценарий не прибавляет ей PASS автоматически.

## Поправка r2: доказательства содержимого новых записей

Независимый reviewer обнаружил два false-PASS риска r1. В новом Swift усилены только assertions: seed связывает originalRecording с возвращённым saveOriginalRecording UUID, точными RU labels/source/target, kind и SHA/размером входного файла; каждая новая Text запись seed/verify/rollback теперь должна совпасть с фактическим source и translated output, EN→ES, kind=translation, без аудио/изображения. Для verify/rollback дополнительно выделяется ровно один новый UUID относительно сохранённых записей. Производственные APIs/данные и Python helper не менялись.

Exact r1 Swift/README сохранены в revisions/r1-before-history-assertions; старые manifest/checks не переписаны. Новый source-manifest-r2 закрепляет поправку, source-checks-r3 повторяет AST/Swift parse/9core pins. Узкое повторное независимое review запрошено; typecheck/build/runtime по-прежнему не выполнялись.
