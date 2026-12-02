# E11: Direct, Store и compatible — подготовка отдельных gates

Статус: **read-only/source-only подготовка**. Ни один новый product build, packaged runtime import, model smoke, запуск main app, установка или действие App Store в этой задаче не выполнялся. Все дальнейшие команды принадлежат отдельному последовательному окну root на M1 Max после фиксации выбранного source commit.

## Фактические входы

| Путь | Проект | Выбор упаковщика | Index runtime | Product minimum |
|---|---|---|---|---|
| Direct modern | apps/macos/KatTranslatorMac.xcodeproj | ENABLE_APP_SANDBOX=NO, KAT_MAC_PROFILE=modern; standalone Python | index-mlx,0.32.5,6574 файлов | Info27.0, deployment26.2 |
| Store modern | .build/macos-store-project/KatTranslatorMac.xcodeproj | ENABLE_APP_SANDBOX=YES, modern; CPython3.11.17 no-TLS | тот же modern0.32.5 | Info27.0, deployment26.2 |
| Direct compatible | .build/macos15-project/KatTranslatorMac.xcodeproj | ENABLE_APP_SANDBOX=NO, macos15; standalone Python | index-mlx-macos15,0.32.2,6561 файлов | Info/deployment15.0 |
| Уже принятый research host | отдельный accepted host project | **ENABLE_APP_SANDBOX=NO**, собственные sandbox entitlements | modern0.32.5 | research configuration |

У трёх обычных проектов совпадают90 source entries и149 resource entries app target. Единственное отличие Store в девяти framework entries — отдельная no-TLS libpython. Scheme строит один KatTranslatorMac app target; target dependencies и scheme pre/post scripts отсутствуют, remote SwiftPM packages отсутствуют. Все проекты уже существуют: генератор не нужен.

Research sandbox entitlement сам по себе не включает no-TLS ветку упаковщика: её выбирает именно ENABLE_APP_SANDBOX=YES. Поэтому accepted modern research host не является доказательством Store Python.

Modern inventory: `b898fbe348f151576f9f34dec594921023bc093df5ce01f1bd780fb107f9e8b0`; manifest file SHA `e6757e22b931444b33f5f765245ff982aa151361b3948c7e5ad43f256821f7d0`.

Compatible inventory: `203847d729fc7c34e03ca0f4a932a4cda7e828100e1c9866187d54b0fc6a87a0`; manifest SHA `563b5854b6ff429085bc01cc5f9e27d05e5dbb034930345e8b0c793b1eb7d63f`. Это отдельный compatible snapshot, **не B0**: immutable B0 содержит6587 файлов и другой inventory. Нельзя подставить B0 или modern дерево под compatible имя.

Prepared Store interpreter существует в `Dependencies/build/macos-store-python/3.11.17-no-tls-v1/python`. Сохранённая provenance закрепляет CPython3.11.17, sourceSHA `bfb74ad39efae27cda510f134ab408e00f9992c56851cfc0b1cdb5646da11599`, disabled _ssl/_hashlib/_tkinter, deployment15.0. Метаданные файлов подтвердили наличие helper/libpython и отсутствие этих extension filenames; это ещё не import/runtime/crypto-scan PASS.

## Новый E05 OpusRuntime и macOS15

`opus-macho-inputs.json` сохраняет реальные read-only lipo/otool результаты installed native input, retained E05 r2 и before-E05:

- новый input: arm64, LC_BUILD_VERSION **minos15.0, sdk27.2**;
- install ID: `@rpath/OpusRuntime.framework/Versions/A/OpusRuntime`;
- dependencies: только system Accelerate.framework, libc++.1.dylib и libSystem.B.dylib; non-system dylib dependencies и LC_RPATH не обнаружены;
- before-E05: minos15.0, sdk27.0, прежний shorter install ID.

Таким образом, конкретный новый native input не повышает объявленный Mach-O minimum выше15 и не добавляет внешнюю runtime closure. Это не выполнение на macOS15. После compatible build проверить **каждый фактический Mach-O в полном app bundle**, его arm64 slice, LC_BUILD_VERSION/LC_VERSION_MIN_MACOSX и замыкание зависимостей. Одного setting deployment15.0 недостаточно. Переупаковка должна сохранить новый versioned framework install ID и все разрешимые framework symlinks.

## Сохранённая подпись и границы

Обычные Direct/compatible проекты используют существующий Manual signing config `.build/macos-signing.xcconfig`. Store app target использует существующие Automatic/Apple Development settings и KatMacStore.entitlements. Рецепт не задаёт signing overrides и не меняет bundle ID, team, certificates, profiles или entitlements.

Соседняя сохранённая signing-readiness запись доказывает native development signing/verify и локальный export **исторического** Mac1.1.0(79); её `fresh_source_release_build=false`. Это не новый selected-source Store build. Текущие App Store доступы, аккаунты/ключи/profile stores не проверялись и для этих команд не нужны.

Store проект ссылается на существующий `.build/macos-appstore/1.1.0-79/Info.plist`. Direct/compatible Info сохраняют0.7.0(69). Существующие version/build bytes намеренно используются для build/runtime диагностики; это не выбор новой версии публикации. Ни archive, export, package install, upload, publish не входят в рецепт.

Обычный xcodebuild build всё же подписывает **новые output binaries** существующим механизмом. При реальном key/profile/automatic-signing blocker сохранить ошибку; не менять настройки, не добавлять provisioning flags и не обходить проверку. Исторический sign PASS не гарантирует сегодняшнюю новую сборку.

## Конкретный build-only рецепт

`build-recipes.json` содержит exact argv/env/output paths всех трёх обычных сборок. До запуска root задаёт завершённый selected source commit. Нынешние shipping sources чистые относительно HEAD; незакоммиченный E11 registered test лежит в tests и не включён в обычный app-only BuildAction.

`snapshot_product_inputs.py` — будущий stdlib-only helper. Он сверяет текущий HEAD с выбранным commit, каждый shipping input из существующего build-identity source list — с Git blob, сохраняет SHA256 actual sources и малых owner configs/runtime manifests. Existing signing config фиксируется только хэшем, его содержимое не печатается. Runtime trees, модели и account stores не читаются. После сборки сравнивает inputs с before snapshot. Сам helper сейчас не запускался; выполнена только AST-проверка.

```bash
cd <REPO>

KT_SELECTED_COMMIT="$(git rev-parse HEAD)"
KT_PROFILE_PREP='.build/translation-continuation-2026-12-01/e11-profile-gates-prep'
KT_PROFILE_ROOT='<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-Profiles-20261201-r1'

python3 -B "$KT_PROFILE_PREP/snapshot_product_inputs.py" \
  --expected-head "$KT_SELECTED_COMMIT" --output "$KT_PROFILE_ROOT/inputs-before.json"

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer PYTHONDONTWRITEBYTECODE=1 \
  /usr/bin/xcodebuild -project apps/macos/KatTranslatorMac.xcodeproj \
  -scheme KatTranslatorMac -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$KT_PROFILE_ROOT/direct/DerivedData" -jobs 4 build

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer PYTHONDONTWRITEBYTECODE=1 \
  /usr/bin/xcodebuild -project .build/macos-store-project/KatTranslatorMac.xcodeproj \
  -scheme KatTranslatorMac -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$KT_PROFILE_ROOT/store/DerivedData" -jobs 4 build

DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer PYTHONDONTWRITEBYTECODE=1 \
  /usr/bin/xcodebuild -project .build/macos15-project/KatTranslatorMac.xcodeproj \
  -scheme KatTranslatorMac -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$KT_PROFILE_ROOT/compatible/DerivedData" -jobs 4 build

python3 -B "$KT_PROFILE_PREP/snapshot_product_inputs.py" \
  --expected-head "$KT_SELECTED_COMMIT" --compare "$KT_PROFILE_ROOT/inputs-before.json" \
  --output "$KT_PROFILE_ROOT/inputs-after.json"
```

Запускать последовательно, на свежих output paths, с полным argv/env/PID/start/end/exit/build.log receipt каждого профиля. При первом build failure сохранить неудачу и проверить конкретную причину; независимые профили можно продолжить после освобождения процесса. Существующий output не переиспользовать как новую проверку. Source/config comparison обязателен и при failed build.

Упаковщик сам выполняет исходный validate_prepared для выбранного modern/macos15 runtime. Он не загружает пакеты; implicit prepare/install/download добавлять нельзя. Source ownership остаётся root: во время этих сборок product files не меняются. Отдельная source checkout здесь не нужна, если snapshot доказал точный selected commit; чужие изменения в Android/iOS-project/docs не затрагиваются.

Нельзя заменять команды на generate-macos-project.py, archive-macos-appstore.sh или build-macos15-26.sh: они генерируют settings, готовят runtime, архивируют/экспортируют или пакуют. В build argv нет archive/-exportArchive/-allowProvisioningUpdates/-allowProvisioningDeviceRegistration.

## Postbuild gates

Для каждого actual app: build exit0, source/config comparison, actual Info profile/minimum/bundle, BuildIdentity, read-only strict signature и actual signed entitlements. Отдельно сверить arm64 loadable sections фактического OpusRuntime с retained E05 r2 framework (ожидаемый input binary SHA0006f37353fe34225cc2e0142f639624c19834be053123cdb5abc7f5e5f34233 закреплён core E11 helper); возможная relocation/signature меняет whole-file SHA, но не должна менять loadable code/data sections. Проверка только minOS не доказывает правильную версию native ABI. Обычный app-only product не должен содержать test bundles.

Store дополнительно:

1. main app-sandbox=true; оба helper executables (OpusPython, torch_shm_manager) — app-sandbox+inherit. Не добавлять permissions для запуска теста.
2. Actual libpython/stdlib должны происходить из no-TLS profile. В app отсутствуют _ssl/_hashlib, libssl/libcrypto, hf_xet, ненужный protoc; выполнить read-only crypto marker/dependency scan, эквивалентный имеющемуся archive guard.
3. Только ожидаемые Mach-O executables, корректные nested code/resource signatures, отсутствие resource bundle с app bundle ID.
4. Реальные import/model смоуки ниже; static omissions не заменяют работу Index и OPUS.

Compatible дополнительно: actual MLX/metal0.32.2 +6561-file input, exact selected worker overlays, полный Mach-O minimum≤15.0/dependency closure, проверенный fallback liblzma. У текущего нового OpusRuntime min15 уже наблюдался, но весь app ещё не собран/проверен. Metal/metallib input pins и запуск на current OS не доказывают запуск на15.

Dynamic dependency closure: снять arm64 headers всех Mach-O и разрешить @rpath/@loader_path/@executable_path относительно **actual packaged executable/framework**. Non-system absolute paths вне bundle — failed gate; наличие исходного файла в Downloads/Homebrew не делает приложение переносимым. LC_ID_DYLIB самого framework не считать внешней зависимостью.

## Подготовленный packaged component smoke

`packaged_runtime_probe.py` имеет два будущих режима. `seal` сохраняет полный file inventory actual built app и проверяет profile/selected worker SHA по postbuild source snapshot. `probe` должен запускаться **самим packaged OpusPython** с exact PYTHONHOME и одним package path. До imports проверяет точное множество и bytes всех sealed files; незакреплённое добавление файла также rejected.

Index и Opus требуют отдельных процессов: их зависимости несовместимы. По умолчанию probe только импортирует actual modules и проверяет kernel availability/версии. Store проверяет отсутствие _ssl/_hashlib; Index использует существующий production offline SSL adapter и убеждается, что SSLContext невозможен, без сетевого запроса. Для Opus никакой дополнительный SSL stub helper не внедряет: проверяется реальный shipping import path.

Явный `--models` — отдельный inference gate. Он принимает существующий E11 public fixture stage/SHA, заново проверяет exact index8 или Big18 file set и hashes, затем:

- Index: два известных коротких RU↔EN inputs, production MTP2 Engine/1536 prompt/2048 context и полные outputs; никаких sampler overrides.
- OPUS: по два известных коротких input на RU→EN и EN→RU; scalar, ready batch2 и scalar reuse, точное равенство строк/порядка, MPS FP16. Выбранные generation params берутся из shipping worker.
- Сохраняет actual PID, Python/OS/machine, версии, import origins и полные ответы. Это не benchmark/quality100 и не полный Voice/ASR→MT→TTS.

После build input snapshot, static signature/closure gates и копирования **только helper text** в новый owned profile output:

```bash
KT_PROFILE='store'
KT_APP="$KT_PROFILE_ROOT/$KT_PROFILE/DerivedData/Build/Products/Release/Kat translator.app"
KT_COMPONENT="$KT_PROFILE_ROOT/$KT_PROFILE/component"
# Создать KT_COMPONENT только как новый owned output.
# Скопировать packaged_runtime_probe.py сюда; сверить SHA с final prep manifest.
KT_PROBE="$KT_COMPONENT/packaged_runtime_probe.py"

python3 -B "$KT_PROBE" seal --profile "$KT_PROFILE" --app "$KT_APP" \
  --snapshot "$KT_PROFILE_ROOT/inputs-after.json" --snapshot-sha256 "$KT_INPUTS_AFTER_SHA" \
  --output "$KT_COMPONENT/resources.json"
```

KT_INPUTS_AFTER_SHA и KT_RESOURCE_SHA — фактические хэши сохранённых receipt, не текущие предположения. Для каждого worker создать owned HOME и TMPDIR. Пример model-free Index:

```bash
env -i PATH=/usr/bin:/bin LANG=en_US.UTF-8 \
  HOME="$KT_COMPONENT/home-index" TMPDIR="$KT_COMPONENT/tmp-index" \
  PYTHONHOME="$KT_APP/Contents/Resources/python" \
  PYTHONPATH="$KT_APP/Contents/Resources/IndexPython" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 \
  "$KT_APP/Contents/MacOS/OpusPython" -S -B "$KT_PROBE" probe \
  --seal "$KT_COMPONENT/resources.json" --seal-sha256 "$KT_RESOURCE_SHA" --worker index
```

Для отдельного Opus процесса: PYTHONPATH=Resources/OpusPython, --worker opus, отдельные owned home/tmp. Root сохраняет полный stdout JSON, stderr и actual exit/timeout. Для functional stage добавить `--models --stage "$KT_PUBLIC_STAGE" --stage-sha256 "$KT_PUBLIC_STAGE_SHA"` в отдельном свежем процессе. Stage должен уже успешно существовать по основному E11 fixture recipe; новый downloader не нужен.

Минимально осмысленный набор: ordinary build/static gates всех трёх профилей; modern actual hosted E11 fullchain отдельно; actual Store и compatible packaged imports+Index/OPUS functional component gates. Direct component повторять только если actual packaging/resource distinction не покрывается полным hosted route. Exact minimum actual-app profile acceptance и physical/OS requirements остаются root decision по плану.

**Граница Store launch:** Store helper имеет inherited sandbox. При прямом запуске из research supervisor возможность этого способа ещё не испытана. Если inherited-sandbox/launch/TCC gate не проходит, сохранить точную ошибку, не менять подпись/entitlements/TCC и не переносить результат другого Python как PASS. Допустимый следующий путь — запуск exact sealed helper из уже принятого sandbox research parent через отдельный explicit test harness; он ещё не подготовлен/собран в этой задаче. Это будет hosted research proof packaged Store components, а не ordinary Store main-app acceptance. Обычный product main app не запускать ради изолированной проверки: он использует реальный product data root.

## Что доступно и чего пока нет

Все три owner projects/Info/configs, оба actual runtime directories, Store no-TLS prefix и15 проверенных требуемых native/helper/glossary paths существуют. Конкретного отсутствующего owner input не обнаружено; наличие не равнозначно integrity/import/signature PASS.

Ещё не созданы selected-source product outputs `.../KatMLXAcceptance-E11-Profiles-20261201-r1/{direct,store,compatible}/DerivedData/.../Kat translator.app`, их operation/resource receipts и successful public fixture stage для component runs. Они возникают только в последующем E11 execution window. Source commit ещё должен быть выбран после решений E09/E10.

Физический запуск на macOS15, реальный Store main-app sandbox workflow, production in-place update и физический iPhone этой подготовкой не проверены. Успешные source/static checks и будущий current-OS component smoke не заменяют эти уровни.

## Source review перед передачей

Независимый reviewer обнаружил два узких integrity gaps; оба закрыты до финального freeze. Snapshot теперь требует exact множество committed/current shipping identity paths, поэтому missing tracked source не может исчезнуть из обоих снимков незаметно. Собственный source build-identity helper сверяется с Git blob до stdlib-only runpy. Component probe сравнивает exact actual bundle file set с seal до runtime imports; model stage — exact8/18 file set до загрузки.

source-checks-r1.json: AST двух helpers PASS, изолированный pure path predicate на12 синтетических путях и missing-file set guard PASS. Actual snapshot helper, resource seal, runtime imports и модели не запускались. Результат source review не заменяет перечисленные выше execution gates.
