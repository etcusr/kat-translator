# E11 selected после E09: отдельная исходная ревизия

**Source-only.** Эти файлы не применялись к registered sources, старым helpers, built B0/Bn hosts или receipts. Никаких build/runtime/model/device операций при подготовке не было. Следующее исполнение — только в выделенном root окне после принятия E09 app gate, решений E10 и фиксации selected HEAD.

## Изменения и границы

Новый e11_prepare_app_host.py допускает только selected-combination и читает shipping sources из **committed HEAD**. Перед созданием freeze он требует ровно принятый E09 worker SHA db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8. Live overlay worker не допускается. Сохраняются прежние project/settings/entitlements, E05 native r2, полный Bn runtime inventory, APFS clone и точный historical validator.

Новый common harness описывает Big scalar RU↔EN beam3, остальные scalar routes beam5, ready beam5 и отдельный native scalar5. Все строки измеряемого fullchain suffix, начиная с первого report("running") перед циклом профилей, **byte-identical прежнему harness**. Четыре fresh closed-audio cases и общий staged audio/model file inventory также byte-identical. Исторический common в B0/Bn остаётся прежним beam5.

Known oracle metadata добавляется inline в selected input receipt. Поэтому старый e11_compare_app.py по-прежнему требует полное равенство files/fixtures/index_model_files между arms; исключений из этого сравнения не добавлено. Selected app получает небольшой дополнительный объект метаданных до измерения; полное равенство compiled app/harness bytes не заявляется.

Candidate interaction test разделяет:

- шесть exact scalar outputs из actual bridge;
- known E05 Text8 с независимыми actual batch8/beam5 outputs;
- actual Vision: самостоятельно отрисованное изображение восьми широких строк; требуется точное восстановление восьми исходных строк в порядке, затем исходные actual OCR blocks передаются в ImageTranslationSession; сохраняются actual recognized text/boxes и точный translation order/boxes;
- fresh native directions Text/OCR при неизменном scalar5/ready2 contract;
- прежние actual ASR/TTS, scalar Voice, наблюдение двух resident contexts и explicit lifecycle checks.

При отличии actual OCR тест сохраняет фактическое распознавание и завершается ошибкой. Known inputs не подставляются вместо распознанных. Audio остаётся synthetic/file, PCM — captured, lifecycle callbacks — injected, без claim live mic/audible/actual OS pressure.

## Самостоятельные контрольные ответы

opus_selected_oracles.json SHA:
9bb2fcf15813138932a870bf17b0ca7b523057cceed9ef1148d6c66c86b76306.

Внутри закреплены два независимых источника: successful scalar bridge r2 и retained actual E05 batch8/beam5. Также закреплены 18 одинаковых model-file pins. Helper freeze/seal, selected app guard и новый profile probe проверяют соответствие worker и моделей. Для другого batch shape готового oracle здесь нет.

Fullchain fresh voice outputs заранее не объявляются равными B0/Bn: фактические ASR/MT/PCM нужно сохранить и отдельно оценить. Скорость E09 не складывается с процентами E05/E06.

## Selected host: минимальные будущие команды

Все команды из корня <REPO>. Переменные ниже — только task-local пути; старые hosts не переиспользуются под новую конфигурацию.

~~~sh
KAT_E11_NEW=.build/translation-continuation-2026-12-01/e11-selected-e09-prep
KAT_E11_SELECTED=<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Selected-E09-20261201-r1

python3 -B "$KAT_E11_NEW/e11_prepare_app_host.py" freeze \
  --variant selected-combination \
  --host-root "$KAT_E11_SELECTED" \
  --output .build/translation-continuation-2026-12-01/e11-selected-e09-freeze-r1

python3 -B "$KAT_E11_NEW/e11_prepare_app_host.py" prepare \
  --freeze .build/translation-continuation-2026-12-01/e11-selected-e09-freeze-r1/freeze.json

python3 -B .build/translation-continuation-2026-12-01/e11_build_from_preparation.py \
  --preparation "$KAT_E11_SELECTED/preparation.json"
~~~

В отличие от E05 helper, E11 freeze --output здесь именно **новый каталог**, содержащий freeze.json. Первый шаг не собирает приложение; prepare включает полный runtime verification/clone, build запускается последней отдельной командой. Root build wrapper уже допускает selected-combination и закрепляет собственный operation_helper. Он не меняет заданные signing settings.

Общий audio manifest создаётся один раз старым или byte-identical новым fixture helper и затем используется всеми arms:

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_prepare_fixtures.py audio \
  --output .build/translation-continuation-2026-12-01/e11-shared-audio-r1

python3 -B "$KAT_E11_NEW/e11_prepare_fixtures.py" stage \
  --prepared "$KAT_E11_SELECTED/preparation.json" \
  --audio-manifest .build/translation-continuation-2026-12-01/e11-shared-audio-r1/audio-manifest.json
~~~

Если root уже создал общий audio manifest, использовать его и не генерировать повторно. Original fixture helper в новом каталоге byte-identical; модели клонируются только в новый research host.

После build exit0 и повторной проверки sources/settings определить единственный фактический xctestrun нового host. KAT_E11_XCTESTRUN ниже — именно этот абсолютный путь:

~~~sh
rg --files "$KAT_E11_SELECTED/DerivedData/Build/Products" -g '*.xctestrun'

codesign -d --entitlements :- \
  "$KAT_E11_SELECTED/DerivedData/Build/Products/Release/Kat translator.app" \
  > "$KAT_E11_SELECTED/signed-entitlements-r1.plist" \
  2> "$KAT_E11_SELECTED/signed-entitlements-r1.log"

python3 -B "$KAT_E11_NEW/e11_prepare_app_host.py" seal \
  --prepared "$KAT_E11_SELECTED/preparation.json" \
  --app "$KAT_E11_SELECTED/DerivedData/Build/Products/Release/Kat translator.app" \
  --xctestrun "$KAT_E11_XCTESTRUN" \
  --signed-entitlements "$KAT_E11_SELECTED/signed-entitlements-r1.plist" \
  --fixture-stage "$KAT_E11_SELECTED/e11-inputs/stage.json" \
  --output-name e11-functional-selected-e09-r1
~~~

Перед redirects требовать отсутствие новых output files. codesign -d — просмотр существующей подписи, не изменение. Seal сверяет actual entitlement plist с принятым parent, источники, модели, native sections, packaged MLX, stdlib/ASR/TTS и worker; добавляет verified embedded Frameworks первыми в DYLD.

Root выполняет по одному exact launch из e11-functional-selected-e09-r1/launch.json. Каждый требует 1PASS/0FAIL/0SKIP, свежий AppPID, actual embedded-native DYLD evidence и полные report/PCM/event/memory files. Prepare/seal — не app acceptance.

### Парные серии с уже построенными controls

B0-r2 и Bn-r3 не пересобирать из-за этой ревизии. Их fixture stage/seal делаются прежними pinned helpers, затем подставляются фактические control launch paths в KAT_E11_B0_LAUNCH и KAT_E11_BN_LAUNCH.

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_compare_app.py schedule \
  --control-launch "$KAT_E11_B0_LAUNCH" \
  --candidate-launch "$KAT_E11_SELECTED/e11-functional-selected-e09-r1/launch.json" \
  --warm-passes 6 \
  --output .build/translation-continuation-2026-12-01/e11-selected-e09-vs-b0-r1

python3 -B scripts/research/mac-index-runtime/e11_compare_app.py schedule \
  --control-launch "$KAT_E11_BN_LAUNCH" \
  --candidate-launch "$KAT_E11_SELECTED/e11-functional-selected-e09-r1/launch.json" \
  --warm-passes 6 \
  --output .build/translation-continuation-2026-12-01/e11-selected-e09-vs-bn-r1
~~~

Каждый schedule: семь свежих AppPID, три пары, 108 paired warm mixed rows/arm и 36/profile. Это не 100/profile и не основание объявлять per-profile p95. Run и audit — отдельные root-команды оригинального compare helper по schedule.json, последовательные. Нового reseal/build/copy между blocks не требуется.

## Owned update-preservation

Оригинальный e11_update_fixture.py и e11_update_preservation.swift остаются без изменений. Source review показывает совместимость: он читает freeze schema v1 и проверяет каждый helper input, а стадии before/after используют соответствующий source_tree. Оригинальный helper предоставляет runtime/packaging функции; new selected freeze уже содержит новый common/candidate в своём дереве. Update tests не вызывают e11Context и не требуют fullchain input receipt.

Требуются два новых freeze с **одним и тем же** dedicated root, а не переименование существующих Bn/selected hosts:

~~~sh
KAT_E11_UPDATE=<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Update-E09-20261201-r1

python3 -B scripts/research/mac-index-runtime/e11_prepare_app_host.py freeze \
  --variant bn-reconstruction --host-root "$KAT_E11_UPDATE" \
  --output .build/translation-continuation-2026-12-01/e11-update-e09-before-freeze-r1

python3 -B "$KAT_E11_NEW/e11_prepare_app_host.py" freeze \
  --variant selected-combination --host-root "$KAT_E11_UPDATE" \
  --output .build/translation-continuation-2026-12-01/e11-update-e09-after-freeze-r1

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py freeze \
  --before-freeze .build/translation-continuation-2026-12-01/e11-update-e09-before-freeze-r1/freeze.json \
  --after-freeze .build/translation-continuation-2026-12-01/e11-update-e09-after-freeze-r1/freeze.json \
  --output .build/translation-continuation-2026-12-01/e11-update-e09-plan-r1

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py prepare \
  --plan .build/translation-continuation-2026-12-01/e11-update-e09-plan-r1/plan.json

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py build \
  --prepared "$KAT_E11_UPDATE/update-control/before-preparation.json"

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py build \
  --prepared "$KAT_E11_UPDATE/update-control/after-preparation.json"

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py stage \
  --host-root "$KAT_E11_UPDATE" \
  --fixture-stage "$KAT_E11_SELECTED/e11-inputs/stage.json" \
  --fixture-stage-sha256 "$KAT_E11_SELECTED_STAGE_SHA256"
~~~

KAT_E11_SELECTED_STAGE_SHA256 берётся из фактического stage.json, не из текущей подготовки. После build каждого phase выполняется прежний seal с его app/xctestrun/read-only signed-entitlements. Outputs: update-control/before-sealed.json и after-sealed.json.

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py activate \
  --sealed "$KAT_E11_UPDATE/update-control/before-sealed.json" --action seed

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py activate \
  --sealed "$KAT_E11_UPDATE/update-control/after-sealed.json" --action verify \
  --seed-summary "$KAT_E11_UPDATE/update-launches/seed/summary.json"

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py activate \
  --sealed "$KAT_E11_UPDATE/update-control/before-sealed.json" --action rollback \
  --verify-summary "$KAT_E11_UPDATE/update-launches/verify/summary.json"

python3 -B scripts/research/mac-index-runtime/e11_update_fixture.py activate \
  --sealed "$KAT_E11_UPDATE/update-control/before-sealed.json" --action cleanup
~~~

Между activate-командами root выполняет **соответствующий** exact launch, сохраняет xcresult summary и проверяет 1/0/0. Это последовательность, а не четыре activation подряд. Cleanup восстанавливает прежние disposable preferences и выполняется явно даже после функциональной ошибки; models/history evidence остаются. Existing guards требуют одинаковые model catalogs. Если решения E10 изменят catalog, это конкретный дополнительный review, а не повод молча ослаблять проверку.

Это собственный Bn→selected→Bn fixture в одном disposable container. Он не доказывает обновление отсутствующей/необнаруженной production installation.

## Direct / Store / Compatible

Прежние e11-profile-gates-prep/snapshot_product_inputs.py и build-recipes.json не изменены. Их source snapshot, owner settings, actual compiled identity, signature, Mach-O minimum OS / dependency closure остаются обязательными. Новый packaged_runtime_probe.py заменяет **только новую будущую** component-probe ревизию; старый frozen probe/receipts не редактируются.

Сначала selected source должен быть committed. Root подставляет точный commit и использует snapshot до и после каждого обычного product build:

~~~sh
KAT_E11_PROFILES=<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Profiles-20261201-r1

python3 -B .build/translation-continuation-2026-12-01/e11-profile-gates-prep/snapshot_product_inputs.py \
  --expected-head "$KAT_E11_SELECTED_COMMIT" \
  --output "$KAT_E11_PROFILES/inputs-before.json"
~~~

Далее по одному exact argv/environment из сохранённого build-recipes.json:

| Profile | Существующий project | DerivedData |
|---|---|---|
| direct | apps/macos/KatTranslatorMac.xcodeproj | $KAT_E11_PROFILES/direct/DerivedData |
| store | .build/macos-store-project/KatTranslatorMac.xcodeproj | $KAT_E11_PROFILES/store/DerivedData |
| compatible | .build/macos15-project/KatTranslatorMac.xcodeproj | $KAT_E11_PROFILES/compatible/DerivedData |

Общий exact command shape: /usr/bin/xcodebuild -project ABSOLUTE_PROJECT -scheme KatTranslatorMac -configuration Release -destination platform=macOS,arch=arm64 -derivedDataPath ABSOLUTE_DERIVED_DATA -jobs 4 build. DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer, PYTHONDONTWRITEBYTECODE=1. Никакого project generator/archive/export/provisioning/signing override. Root supervisor сохраняет argv/env/PID/full log/exit и сравнение source/settings после.

~~~sh
python3 -B .build/translation-continuation-2026-12-01/e11-profile-gates-prep/snapshot_product_inputs.py \
  --expected-head "$KAT_E11_SELECTED_COMMIT" \
  --compare "$KAT_E11_PROFILES/inputs-before.json" \
  --output "$KAT_E11_PROFILES/inputs-after.json"
~~~

После успешного identity/dependency/signature gate скопировать два малых source файла новой ревизии в новый gate-source каталог под этим owned root, проверить их manifest pins. Probe и opus_selected_oracles.json должны находиться рядом. Product app main не запускать для fixture: его реальный user-data root не изолирован.

Для каждого фактически построенного profile:

~~~sh
python3 -B "$KAT_E11_PROFILES/gate-source/packaged_runtime_probe.py" seal \
  --profile "$KAT_E11_PROFILE" --app "$KAT_E11_PROFILE_APP" \
  --snapshot "$KAT_E11_PROFILES/inputs-after.json" \
  --snapshot-sha256 "$KAT_E11_PROFILE_INPUT_SHA256" \
  --output "$KAT_E11_PROFILES/$KAT_E11_PROFILE/resources-selected-e09.json"
~~~

Затем запускать actual packaged Contents/MacOS/OpusPython -S -B с PYTHONHOME=Contents/Resources/python и **одним** PYTHONPATH=Contents/Resources/IndexPython либо OpusPython. Все HF offline flags=1, PYTHONNOUSERSITE=1, TOKENIZERS_PARALLELISM=false, PYTORCH_ENABLE_MPS_FALLBACK=0, PYTORCH_MPS_FAST_MATH=0. Точные значения app/seal SHA берутся из успешного seal, не заменяются заглушками.

~~~sh
"$KAT_E11_PROFILE_APP/Contents/MacOS/OpusPython" -S -B \
  "$KAT_E11_PROFILES/gate-source/packaged_runtime_probe.py" probe \
  --seal "$KAT_E11_PROFILES/$KAT_E11_PROFILE/resources-selected-e09.json" \
  --seal-sha256 "$KAT_E11_PROFILE_RESOURCE_SHA256" --worker opus

"$KAT_E11_PROFILE_APP/Contents/MacOS/OpusPython" -S -B \
  "$KAT_E11_PROFILES/gate-source/packaged_runtime_probe.py" probe \
  --seal "$KAT_E11_PROFILES/$KAT_E11_PROFILE/resources-selected-e09.json" \
  --seal-sha256 "$KAT_E11_PROFILE_RESOURCE_SHA256" --worker opus --models \
  --stage "$KAT_E11_SELECTED/e11-inputs/stage.json" \
  --stage-sha256 "$KAT_E11_SELECTED_STAGE_SHA256"
~~~

Аналогичные два explicit passes с --worker index используют ровно IndexPython path. При opus --models новый probe проверяет scalar6 по bridge, ready8 по старому actual E05 oracle и scalar reuse после ready; полный raw output пишет также в stderr до assertions. Source policy — метаданные от проверенного worker SHA, не поддельное наблюдение generate. Actual generate observation остаётся отдельным E09 app evidence.

No-TLS и exact full bundle inventory guards сохранены. Store imports и modified helper packaging требуют фактической проверки своего продукта. Compatible expected MLX0.32.2 сохраняется. Исполнение на текущей M1 OS не доказывает macOS15; actual OpusRuntime minimum OS/dependency closure проверяется отдельно.

## Отдельное предложение для живого старого Big test

OpusGPUIntegrationTests.live-contract-r1.patch — **не применён**. Он меняет только тело существующего testRealReadyBatchesTextOCRAndScalarVoiceParity, сохраняет selector, original opt-in и E05 resource guard. Восемь ready outputs закреплены литералами из actual E05; две scalar RU↔EN cards закреплены независимыми bridge outputs; recovery сверяется со своим scalar oracle. Exact selected worker SHA — обязательное условие, а не skip. Добавлен cleanup при throw.

Перед применением root сверяет before pin из live-contract-patch-r1.json, делает обычный review diff, применяет patch только к live source и фиксирует новый committed HEAD. Текущий E09 frozen host и historical E05 source не обновляются. Затем для actual запуска этого метода нужен новый source freeze/host с обычным E05 resource guard и explicit selection; текущие frozen launches под новую версию не переиспользуются.

Оригинальные helper/factory/common/candidate/profile-probe files и registered MacMLXIntegrationTests.swift во время этой подготовки не менялись.
