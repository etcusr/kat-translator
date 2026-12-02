# E09: отдельный функциональный gate в настоящем Mac host

Статус этой подготовки: **source-only**. Тесты не добавлены в зарегистрированный файл; новый host не создан; Swift frontend/typecheck, сборка, staged fixture hashing и инференс здесь не выполнялись. Успешный scalar bridge — уже полученное отдельное свидетельство, не результат этих app-тестов. Допуск product beam3 и следующего запуска остаётся решением root после фактической серии скорости.

## Что подготовлено

| Файл / тест | Проверяемый контракт |
|---|---|
| `install_test_append.py` | Будущая точная добавка к уже зарегистрированному OpusGPUIntegrationTests.swift. Текущий префикс 34 166 байт / SHA32eb8a5d… и текст добавки фиксированы; before/after snapshots; чужие изменения приводят к отказу. Проект не меняется. |
| `testE09DefaultScalarProfilesAndRecovery` | Настоящий OpusGPUTranslationBackend() с default bundled worker: шесть полных ответов RU↔EN3 и EN↔UK/BE5 по успешному bridge; request-level cancel, точный следующий ответ, тот же worker PID, unload. |
| `testE09ObservedGenerateProfilesAndTextParity` | Отдельный existing init(script:) pass. Наблюдатель загружает ровно запечатанный bundled worker, вызывает исходный generate с теми же args/kwargs и возвращает тот же результат. Фиксирует реальные beams3/5, max512, no-sampling, stopping-object identity, MPS/FP16, shape, raw token IDs и ответы; затем batch8 beam5. |
| `testE09ReadyBigTextOCRCancellationAndReuse` | Default bundled worker через настоящий router и ImageTranslationSession: Text и 8 готовых OCR-блоков, точные старые actual batch8/beam5 outputs, порядок и boxes, request cancellation, точное scalar3 recovery, PID reuse/unload. OCR здесь означает ready blocks, без нового Vision recognition. |
| Existing `testRealDirectionsReadyBatchAndScalarParity` | Настоящий native CPU directions batch2. Его прежний scalar/ready parity остаётся применимым: native generation не меняется. |
| `stage_oracles.py` | Связывает успешные actual bridge220 + оба exits/argv/environment/helper/source pins, сохранённый E05 7PASS и 18 файлов одной Big-модели. Только будущий root-run сверяет фактические модельные bytes. |
| `prepare_launch.py` | Новый launch JSON/xctestrun для четырёх тестов, прежние E05 guards и запечатанные ресурсы, добавка E09 env, verified embedded Frameworks первыми в DYLD. Сам ничего не запускает. |

`source-manifest-r3.json` фиксирует пять исходников, новый template и два маленьких oracle preview. Python AST разобраны; это не Swift typecheck и не runtime PASS.

### Контрольные ответы

`scalar-oracles-bridge-r2.json` содержит только шесть собственных routing cards из candidate requests успешного bridge r2. Подготовка проверила decision SHA `2dd6ec1659caf4e714290f17494a59f500036b7fce2b90ef0a8f1433e9f8a30c`, prepared SHA `4361a928bfd312349d883936bbfb7bb647d00616aec54a2cefa914b03e7dd07f`, оба actual exits и соответствие reviewed helper. Confirmation100 строки не выбирались в fixtures и не разбирались как JSON.

`ready-oracles-e05.json` содержит восемь сохранённых outputs настоящего E05 ImageTranslationSession и объединённый Text output. Его источник — E05 7PASS/0FAIL/0SKIP, original app-outputs SHA `4af199ecff48aa87136c261667837cdb9bfa3e07960b25315dfc176ecd291277`. Это прежние **batch8 с beam5**. Новые batch-ответы из scalar5 или scalar3 не выводятся.

Preview не заменяет staging: непосредственно перед будущим app-run `stage_oracles.py` заново связывает receipts и фактический model inventory. Candidate worker берётся по prepared input pin; сейчас это `db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8`. Прежний live production worker при staging намеренно не обязан иметь baseline SHA: root сможет применить проверенный candidate.

## Минимальный маршрут root после допуска

Все команды ниже — будущий последовательный маршрут на M1 Max. Во время timed series не выполнять. Старые E05/E06/B0/Bn hosts и source manifests сохраняются. Новые имена ниже не должны существовать; при повторе использовать следующую ревизию, не удалять прошлые evidence.

1. Зафиксировать положительное решение actual scalar timing и конкретную область production patch: только Engine.run для {(en,ru),(ru,en)} → 3; остальные scalar routes и run_batch остаются 5. Root применяет **ровно** worker из bridge prepared. Ложную ready-строку «Metal FP16 beam5» в Swift заменить нейтральным описанием readiness отдельной узкой правкой; эта строка не доказывает actual beam.

2. После проверки принадлежности зарегистрированного файла применить подготовленный append:

```sh
python3 -B .build/translation-continuation-2026-12-01/e09-app-gate-prep/install_test_append.py apply \
  --output .build/translation-continuation-2026-12-01/e09-app-gate-prep/registered-append-r1
```

Этот шаг не применяет worker и ничего не собирает. При отличии prefix helper прекращает работу. Before snapshot и receipt сохраняются в новой собственной директории. Нужен обычный review итогового git diff перед freeze.

3. Использовать прежний E05 builder, который фиксирует **current allowlisted source bytes**, поэтому не требует предварительного E09 commit. E11 selected helper читает git HEAD и для precommit gate не подходит.

```sh
python3 -B scripts/research/mac-index-runtime/e05_prepare_app_host.py freeze \
  --template .build/translation-continuation-2026-12-01/e09-app-gate-prep/host-template-proposed.json \
  --host-root <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1 \
  --opus-framework .build/translation-continuation-2026-12-01/e05-native-production-r2/OpusRuntime.framework \
  --output .build/translation-continuation-2026-12-01/e09-app-host-freeze-r1.json

python3 -B scripts/research/mac-index-runtime/e05_prepare_app_host.py prepare \
  --freeze .build/translation-continuation-2026-12-01/e09-app-host-freeze-r1.json
```

Builder SHA `9c328a243ca5e308d9b203cdb141f9f7cbbe85c7113041312c5566366b52c936`. Новое имя — дочерний путь прежнего accepted parent; прежнее sandbox исключение уже охватывает его. Template сохраняет project/settings/bundle/entitlements, меняет только будущую selection на четыре указанных теста. Freeze откажет, если append ещё не применён.

Используется удержанный E05 r2 framework, а не новый native build. Полное подтверждение source/settings в новом clone обязательно до и после build. Исходные inputs и модели пользователей не копируются и не меняются.

4. Root build-only wrapper должен выполнить **ровно** `preparation.json.build_argv` с добавкой `command_environment` к текущему окружению, сохранив started/finished, argv/environment, PID, log, exit и source/settings receipts. Не применять E11-specific wrapper к E05 schema. Не вызывать project generator/archive/export/provisioning. Прежние adhoc signing settings остаются частью принятого host; их не менять. Сборка не может считаться успешной без exit0 и повторной проверки frozen source/settings.

5. В свободном M1 окне подготовить fixtures. Это первый шаг данного рецепта, который хеширует 18 модельных файлов; копирования модели нет.

```sh
python3 -B .build/translation-continuation-2026-12-01/e09-app-gate-prep/stage_oracles.py \
  --bridge-completed .build/translation-continuation-2026-12-01/e09-scalar-bridge-execution-r2/completed.json \
  --host-root <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1 \
  --output-name e09-app-inputs-r1
```

Big root уже принадлежит прежней исследовательской приёмке:
`.../KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/opus-big`.
Directions root:
`.../KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/TranslationPackages`.
После тестов root повторно проверяет те же 18 Big pins и direction pins из E05 acceptance. Staging не выдаёт разрешения менять эти файлы.

6. Считать существующие signed entitlements из нового app и сохранить **новый** plist/log. Это read-only просмотр подписи. Использовать фактически созданный свежий xctestrun из этого host, не старый. При выборе файла требовать ровно один подходящий MacRuntimeTests target с TestHostPath нового app.

```sh
codesign -d --entitlements :- \
  '<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/DerivedData/Build/Products/Release/Kat translator.app' \
  > .build/translation-continuation-2026-12-01/e09-app-gate-prep/signed-entitlements-r1.plist \
  2> .build/translation-continuation-2026-12-01/e09-app-gate-prep/signed-entitlements-r1.log
```

Проверить, что файлы ещё отсутствуют; эта команда показана как явный пример root-read. Затем seal (значение --xctestrun подставляется из фактической новой сборки):

```sh
python3 -B scripts/research/mac-index-runtime/e05_prepare_app_host.py seal \
  --prepared <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/preparation.json \
  --app '<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/DerivedData/Build/Products/Release/Kat translator.app' \
  --xctestrun /ABSOLUTE/NEW/e05-e09-20261201-r1/DerivedData/Build/Products/FRESH.xctestrun \
  --signed-entitlements .build/translation-continuation-2026-12-01/e09-app-gate-prep/signed-entitlements-r1.plist \
  --opus-path <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/opus-big \
  --directions-path <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/TranslationPackages \
  --output <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/e05-e09-sealed-r1 \
  --result-name E09AppAcceptance-r1.xcresult
```

7. Добавить E09 fixture env и уже проверенную E06 r2 политику embedded Frameworks в отдельный launch:

```sh
python3 -B .build/translation-continuation-2026-12-01/e09-app-gate-prep/prepare_launch.py \
  --sealed-launch <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/e05-e09-sealed-r1/launch.json \
  --staging <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1/e09-app-inputs-r1/staging.json \
  --output-name e09-app-launch-r1 \
  --result-name E09AppAcceptance-r1.xcresult
```

Это переиспользует только три чистые metadata-функции frozen E06 helper SHA `9a2f14f0b2dfaee4c1652082903ff1732d543d85267cc368ea955380054293fa`. E06 schedule, guard и 40-case series не запускаются. Оба xctestrun environment dictionaries получают те же E09 values и DYLD. Подпись, TCC и права не меняются.

8. Root запускает exact argv/environment из нового `e09-app-launch-r1/launch.json` один раз последовательным supervisor. Требуются **4PASS, 0FAIL, 0SKIP**, exit0, все полные E09_APP_JSON ответы и сохранённый sidecar trace. Проверить AppPID (записан каждой строкой E09_APP_JSON) против DYLD_PRINT_LIBRARIES: фактически загруженный OpusRuntime должен быть запечатанным `Contents/Frameworks`, а не symlink в Downloads. Сохранить xcresult, raw log, source/settings/resource/model before/after и PID evidence. Не объявлять тест успешным по одному nonempty output.

## Границы интерпретации

Default-worker pass доказывает actual app routing и полные outputs. Observation pass отдельно показывает actual generate kwargs/tensor shape/token IDs того же запечатанного source/runtime; дополнительный sidecar и tensor-to-list overhead исключают выводы о скорости из этого прохода. Ready/OCR output проверяется по независимому retained actual batch8 oracle. Request cancellation через 100 ms не доказывает конкретную фазу native decode; active cancellation scalar bridge уже имеет отдельное свидетельство.

Host — исследовательский sandbox с собственными test-data и прежними settings. Это не production install/update и не полная E11 комбинация с ASR/MLX/TTS. В этой подготовке не используются live mic, пользовательские history/models, accounts, keychain, profiles, новые entitlement исключения или iOS project.

## Применимость ко всем Mac профилям

`scripts/bundle-macos-runtimes.py` SHA `ee5d5e26e005748d71b8b316a5f5066e1497d9f12238a6391cde4c9da5217658` безусловно копирует `shared/native/OpusGPU/opus_gpu.py` поверх `Resources/OpusPython/opus_gpu.py`. Modern/Compatible выбирают разный Index runtime, Store — отдельный no-TLS CPython/sandbox closure и helper processing. Источник Opus worker и подготовленное дерево OpusPython общие. Поэтому будущая source patch затрагивает **Direct, Store и Compatible**, а не только modern benchmark. Различия упаковки запрещают приписывать всем профилям runtime PASS одного modern host.

Минимальные оставшиеся E11 profile gates уже описаны в неизменном `e11-profile-gates-prep`: ordinary product build-only по фактическим проектам, signature/source/resource provenance, actual packaged imports/no-TLS, Mach-O minimum OS/dependency closure и модельный smoke отдельно. Current-OS execution не доказывает запуск на macOS15.

Конкретные старые контракты, которые нельзя молча сохранить для selected beam3:

- `OpusGPUIntegrationTests/testRealReadyBatchesTextOCRAndScalarVoiceParity` сравнивает ready/OCR со scalar. Для E09 selected он исключён и заменён точными независимыми outputs; старый тест и E05 evidence сейчас не переписываются.
- `e11_candidate_checks.swift` содержит аналогичную selected scalar/ready parity; для будущей E11 selected нужен новый versioned harness с независимым batch5 reference, не ослабление до nonempty.
- `e11_fullchain_common.swift` хранит provenance beam5. Исторические B0/Bn receipts и уже собранные hosts остаются правильными. Новый selected metadata должен явно описывать условный scalar3/5 + ready5.
- Frozen `e11-profile-gates-prep/packaged_runtime_probe.py` тоже использует scalar==ready для RUEN. Для новой selected policy нужен отдельный reviewed revision модельного smoke с независимыми scalar3/ready5 oracles. Старые import/no-TLS/resource/closure gates и receipts сохраняются.

В эту подготовку не включены автоматическое продвижение worker, изменение исторических controls или редактирование frozen E11 helpers.
