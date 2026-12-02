# E11 — подготовленные исходники, хосты и парная приёмка

Статус на 2026-12-01: исходники r3 подготовлены и закреплены. Root B0 r1 build завершился ошибкой компиляции до тестов; r3 исправляет только два await в XCTest autoclosure. **Успешная сборка, inference и приёмка пока не подтверждены**. Работа через Commander host_id=m1-max. Root выполняет тяжёлые шаги последовательно в отдельном окне. Подготовка не меняет проект, настройки подписи, entitlements, аккаунты, ключи, профили, production data roots, iOS-проект или runtime dependencies.

Исходный проектный разбор сохранён отдельно: DESIGN.ru.md. Его начальный статус относится к моменту проектирования. Текущая реализация описана ниже.

## Заморозка исходников

Актуальный manifest: source-manifest-r3.json, SHA256 b6f6958e430ff3b05f0b4c398915973f718f225cdcd1b00479e6f6c39de2b2cb.

- e11_prepare_app_host.py: c561cbccd548cc0fe9499b0f68aa260f7717e14c1b2ffd1b50daf07fe14c2855.
- MacMLXIntegrationTests.swift: a0d2d89475c0a3b075272b486c540af8de156b5d3b1a54fff03bd6ee1aa84ebe.
- e11_fullchain_common.swift: 5000caef652ee829f420d70ace5a4e72c9d5d05c84e4bfa24fec4c7bd34fc49c.
- e11_candidate_checks.swift: 25e26e0b6ea65892b284d73ac8ce8ba6bd4c4b27a51dc8e033afad6c12b50be1.
- e11_baseline_factory.swift: 3d9ce3b8e48aba66dd23cf164172299f20ebf862f1734ad1b15b3c3a494b6cf3.
- e11_guard_support.swift: 561226deb889987d38e5ba2b9868b60a5de96b02a3fe2cd06d6a664cdadd9ffb.
- e11_prepare_fixtures.py: 55dd24548e3106d787abea6d074e5f0582b3e637330fa331acd096858d39eafd.
- e11_compare_app.py: 42c14b60f72b8cde0fdb9df071acb200eb298c353d71badc7098b5c779aa67e0.
- e11_closed_audio_cases.json: ab59199fad11cd1160983b445f717947633e9189ed61d13b7fa35ec6711c992c.

Все helper/corpus files находятся в scripts/research/mac-index-runtime/. Registered file — apps/macos/tests/runtime/MacMLXIntegrationTests.swift. Его исходный префикс 31 137 байт сохранён побайтно (SHA187a4ee926f5dac3d99d533d08071142bb531a1579270d6e1913f36e9e80b791); прежние методы E01/E05/E06 не менялись. Новый код добавлен в уже зарегистрированный файл: project.pbxproj не редактируется.

r1 manifest и r1 host adapter сохранены. Единственная поправка r2 — учитывать существующую операцию packager: index_mlx.py поверх immutable runtime копируется из выбранного source revision. После возможной интеграции E08 этот worker может измениться у selected; seal обязан сравнивать его с точным frozen source SHA, а базовые runtime6574 файлов проверяются отдельно. B0/Bn worker остаётся историческим.

Source checks: source-checks-r1.json, 3 Python AST, структура нового корпуса, common API без TranslationReady/OpusCacheSnapshot, initializer обеих исторических MLX версий, canonical saved-inventory hashes и сохранность исходного префикса. Swift frontend parse и git diff --check завершились с exit0 после сборки исходного файла. На момент r1/r2 source checks full typecheck/build не выполнялся; последующая ошибка реальной root сборки и поправка r3 описаны ниже. Ранее слишком широкий символический matcher принял поле receipt directionCapacity за новый API; matcher исправлен, production code не менялся по этой причине.

### Поправка r3 после реальной компиляции B0 r1

Root build B0 r1 завершился exit65: две async diagnostics находились внутри XCTUnwrap autoclosure. Теперь diagnostics сначала await в локальные Data, затем синхронный XCTUnwrap; порядок diagnostics→memory→diagnostics прежний. Изменены только common harness и точная mirrored вставка registered file. Прежние source copies и patch сохранены в revisions/r2-before-async-autoclosure-fix/. Frozen B0/Bn r1 hosts, source pins и raw failed build не менялись.

source-checks-r3.json: Python AST3 PASS; 159 XCTest calls по пяти Swift файлам просмотрены, await внутри аргументов отсутствует; original31137-byte prefix и обе mirrored вставки точные; frontend parse и diffcheck exit0. Это source/syntax проверки, не Swift typecheck или runtime PASS. Следующий полный typecheck — только новый root build.

Ниже CLI B0/Bn использует новые host/freezes r2. Не повторять prepare поверх r1. Root сохраняет build receipt/log и before/after source verification в каждом новом host.

## Что запускается

Только два точных фильтра:

1. MacRuntimeTests/MacMLXIntegrationTests/testE11ClosedAudioSelectedBackendsAndCombinedMemory
2. MacRuntimeTests/MacMLXIntegrationTests/testE11ReadyTextOCRAndLifecycleAfterSpeech

Первый общий для B0, Bn и selected. Второй компилируется/выбирается только для selected. В исторические хосты не добавляются новые ready/cache API.

Общая цепочка использует RoutedASRBackend с явным Whisper F16 → настоящий RoutedTranslationBackend → настоящий SherpaSpeechBackend Lessac через ConversationPipeline. Вход — AudioFileImport из собственного WAV. Ground truth сохраняется только как reference; перевод получает фактический transcript ASR. Результат TTS — реальный PCM, сохранённый в WAV. CapturedSpeechPlayer фиксирует именно переданные на playback данные, но не воспроизводит звук.

Профили:

| Профиль | Аудио | MT → TTS | Контроль |
|---|---|---|---|
| Index9B | 2 собственных RU записи → EN | MLX MTP2 → Lessac | greedy, chunking on, glossary off |
| OPUS Big | те же 2 RU записи → EN | PyTorch MPS scalar → Lessac | фактический отдельный worker PID |
| OPUS directions | 2 собственных ES записи → EN | CT2 CPU scalar → Lessac | перед каждой парой прогрет EN→ES text; selected держит оба направления |

Factories задают обычные принятые MLX chunk/glossary параметры через параметры экземпляра; persistent defaults не меняются. Index worker сам требует активации MTP2. Voice обязан вызвать ровно один scalar request и ни одного ready request.

По умолчанию warmPasses=1: первый проход после prepare, один тёплый проход, повтор после явной unload/reload; 18 chains. KAT_E11_WARM_PASSES ограничен1…18. При6 получаются48 chains на блок, из них36 тёплых. First-after-prepare и after-explicit-unload сохраняются отдельно и в основной warm estimator не входят.

Второй тест после настоящей speech-цепочки проверяет:

- новый Text из восьми собственных сегментов через реальный ready API и совпадение с scalar теми же сегментами;
- собственное изображение, **настоящий HybridOCR/Apple Vision**, затем ImageTranslationSession; сохраняются исходный PNG, raw OCR, boxes/order и полные переводы;
- наблюдаемый busy MLX partial → вызов AppModel.background() → drain без поздних partial → recovery;
- явный AppModel.memoryWarning() с освобождением ASR при сохранении большого MT; восстановление, unload/reload и terminal shutdown;
- сохранность собственного data/default sentinel. Это не production migration test.

Lifecycle calls явно injected, а не OS delivery. Стресс для отмены отделён от свежего quality corpus. Whole old class не выбирается.

## Память и время

Периодическая выборка100ms плюс ASR/MT/TTS load/start/finish/PCM boundaries записывают app TASK_VM_INFO footprint/RSS и отдельный child PROC_PIDTASKINFO RSS. Они не суммируются как unique RAM. Lifetime peaks и observed interval maxima не смешиваются. Stage overlap виден по монотонным timestamps; память процесса не приписывается одному компоненту при перекрытии работы.

У selected directions каждый completed voice bracketed diagnostics → memory sample → diagnostics обязан показать2 prepared/live contexts, capacity2, normal pressure, активный listener, отсутствие active pin и изменения frees/prepare. B0/Bn оставляют один context по историческому router и не требуют новых diagnostic APIs.

Worker PID читается только между операциями, чтобы queue.sync не заблокировал inference. Самые ранние allocations Big worker во время startup до получения PID не охвачены child RSS; app footprint в это время собирается. Ошибка получения child RSS не превращается в «полная память измерена»: тест сохраняет failure, после чего root может организовать допустимый внешний probe.

runWallSeconds — от готового CapturedAudio до завершения ConversationPipeline с capture-player. Он исключает чтение/декодирование исходного WAV, hash guards и запись output WAV. prepareSeconds измеряется отдельно и относится только к первой строке после загрузки. firstPCMScheduledSeconds не равен audible first phrase; capture-player не ждёт реальную длительность проигрывания. Новый процесс не означает очищенный файловый/kernel cache.

## Три конфигурации

| Arm | Source basis | MLX | OPUS native | Worker/cache policy |
|---|---|---|---|---|
| b0-reconstruction | 50c22c5 | immutable0.32.2 | before-OpusRuntime.framework cf550b3d… | exact old worker; scalar; context1 |
| bn-reconstruction | 7539b10 | accepted0.32.5 | тот же before cf550b3d… | exact old worker; scalar; context1 |
| selected-combination | HEAD при отдельном freeze после E08/E09 | accepted0.32.5 | E05 r2 0006f373… | accepted ready paths; scalar Voice; context2 |

Это **свежая реконструкция закреплённой конфигурации**, не прежний исторический app binary. Три app собираются одним текущим toolchain. Сохранённые native dependencies сохраняют собственную исходную build provenance; не следует объявлять все их компоненты заново собранными одним SDK.

B0 runtime:
.build/translation-experiments-2026-12-01/baseline/IndexPython
manifest .build/translation-experiments-2026-12-01/baseline/runtime-files.json
file SHA e9bfd114193a06087dab834aed61c8ac7b9f7ecec9424c58f93cf2a8dd2c97de
6587files, inventory SHA8301ecd4554047cdd837e7ba6706cb6b2d1a8809c38616ae79f5ad96c53d5059.

Bn runtime:
Dependencies/build/index-mlx/IndexPython
manifest Dependencies/build/index-mlx/runtime-files.json
file SHA e6757e22b931444b33f5f765245ff982aa151361b3948c7e5ad43f256821f7d0
6574files, inventory SHAb898fbe348f151576f9f34dec594921023bc093df5ce01f1bd780fb107f9e8b0.

Нельзя доверять старому source path внутри inventory вместо фактически закреплённого дерева. prepare проверяет всё дерево, seal — packaged файлы и разрешённые frozen bundle-script omissions. Mach-O после обычной relocation/signing сравнивается по arm64 loadable sections; universal source учитывается. ASR/TTS/native libs, app executable, standalone stdlib, IndexPython и OpusPython входят в новый resource receipt.

B0 source lookup нашёл9 отсутствующих поздних scripts/research и scripts/validation files; они явно исключаются и перечисляются в freeze. Ни один production/build source из1413-file accepted host snapshot не оказался отсутствующим. Два старых test-only startup/data-root hooks и четыре принятных project/signing/config файла сохранены как явные общие fixture adaptations. Текущий worktree не переключается, checkout/reset/clean не используются.

E07 llama1.1 не входит в этот modern Mac комплект. Его отдельный generic iOS artifact сохранён для возможного physical-device memory gate; нынешний Mac MLX / iOS product llama selection не меняется этой подготовкой.

## Минимальный baseline prepare/build в свободное окно

Команды выполняет root из <REPO> после Commander get_config host_id=m1-max. Ни одна команда ниже этой подготовкой не исполнялась.

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_prepare_app_host.py freeze \
  --variant b0-reconstruction \
  --host-root <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-B0-20261201-r2 \
  --output .build/translation-continuation-2026-12-01/e11-b0-freeze-r2

python3 -B scripts/research/mac-index-runtime/e11_prepare_app_host.py prepare \
  --freeze .build/translation-continuation-2026-12-01/e11-b0-freeze-r2/freeze.json
~~~

Для Bn: variant bn-reconstruction, host KatMLXAcceptance-E11-Bn-20261201-r2, output e11-bn-freeze-r2. Selected отдельно позднее: variant selected-combination, новый KatMLXAcceptance-E11-selected-* host и новый freeze directory; B0/Bn не перезаписываются.

freeze читает source/metadata и небольшой native binary; prepare дополнительно хеширует6587/6574 frozen runtime files, копирует только source/config и создаёт dependency overlays. Модели не копируются. Оценка длительности prepare — десятки секунд с зависимостью от filesystem; build — несколько минут без гарантии. Root сохраняет фактические времена и exit status.

Сборка по точному build_argv нового HOST/preparation.json, command_environment unchanged. Например:

~~~python
import json, os, subprocess
from pathlib import Path
host = Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-B0-20261201-r2")
r = json.loads((host / "preparation.json").read_text())
with (host / "build.log").open("xb") as log:
    code = subprocess.run(r["build_argv"], env=dict(os.environ, **r["command_environment"]),
                          stdout=log, stderr=subprocess.STDOUT).returncode
with (host / "build-status.json").open("x") as f:
    json.dump({"exit_code": code, "argv": r["build_argv"]}, f, indent=2)
raise SystemExit(code)
~~~

Этот build не является acceptance. Во время него не выполнять измерения/другую сборку/Simulator/GPU работу. При compiler или recipe ошибке сохранить failed attempt; новые source bytes требуют нового freeze/host/result, без подмены старого evidence.

## Общие аудио и model fixtures — только на этапе E11

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_prepare_fixtures.py audio \
  --output .build/translation-continuation-2026-12-01/e11-shared-audio-r1
~~~

Это один раз создаёт четыре собственных WAV из source-controlled JSON, используя уже установленные Milena/Mónica; сохраняет voice inventory, text/AIFF/WAV pins и точные say/afconvert argv. Ни микрофон, ни speaker не используются. Если голос отсутствует, загрузка/замена не выполняется. Дальше все arms используют одни и те же bytes:

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_prepare_fixtures.py stage \
  --prepared <HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/KatMLXAcceptance-E11-B0-20261201-r2/preparation.json \
  --audio-manifest .build/translation-continuation-2026-12-01/e11-shared-audio-r1/audio-manifest.json
~~~

Повторить stage для Bn/selected. Только APFS clones существующих public research weights:8 Index files; Whisper1,624,555,275B SHA1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69; exact Lessac archive/files;18 Big files;10 EN/ES direction files+2 старых laboratory receipts. Normal production receipt admission не меняется. Voice archive extracts только pinned regular files, без tar path/symlink traversal. Пользовательские ModelStore/Application Support не читаются.

## Postbuild seal

Root инспектирует, но не меняет подпись:

~~~sh
codesign -d --entitlements :- "HOST/DerivedData/Build/Products/Release/Kat translator.app" \
  > HOST/signed-entitlements.plist
~~~

Сохранить stderr отдельно, XML должен остаться валидным. Подставить существующий реальный xctestrun из новой DerivedData; не гадать basename по прежнему SDK.

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_prepare_app_host.py seal \
  --prepared HOST/preparation.json \
  --app "HOST/DerivedData/Build/Products/Release/Kat translator.app" \
  --xctestrun HOST/DerivedData/Build/Products/ACTUAL.xctestrun \
  --signed-entitlements HOST/signed-entitlements.plist \
  --fixture-stage HOST/e11-inputs/stage.json \
  --output-name e11-functional-r1
~~~

HOST — конкретный новый host каждого arm. Seal одноразовый: пишет immutable HOST/resource-freeze.json, HOST/e11-inputs/receipt.json, отдельные exact-method xctestrun и e11-functional-r1/launch.json. Не повторять seal для каждого измеряемого процесса. Подпись/entitlements сравниваются с прежней принятой подписанной fixture; новые настройки не создаются.

Bundle Frameworks ставятся первыми в DYLD_FRAMEWORK_PATH/DYLD_LIBRARY_PATH. Это сохраняет исправление E06 r2: app использует упакованный OpusRuntime вместо BuildProducts symlink в Downloads. Требуется actual DYLD_PRINT_LIBRARIES proof для AppPID; отсутствие proof не считается PASS. Никаких TCC/quarantine/signing изменений.

Два functional entries selected launch.json root выполняет последовательно в fresh app processes, сохраняя log/xcresult/summary: один passed test на entry, zero fail/skip. Fullchain default=18; interactions имеет собственный report и generated PCM/PNG. Для B0/Bn последующие парные блоки уже вызывают общий fullchain test; whole old test class не нужна.

## Свежие парные сравнения

Schedule клонирует уже sealed абсолютный fullchain.xctestrun. Меняются только новый result/output path и bounded warm pass count. Build, model copies и resource receipts переиспользуются; repeat seal не нужен.

~~~sh
python3 -B scripts/research/mac-index-runtime/e11_compare_app.py schedule \
  --control-launch B0_HOST/e11-functional-r1/launch.json \
  --candidate-launch SELECTED_HOST/e11-functional-r1/launch.json \
  --warm-passes 6 \
  --output .build/translation-continuation-2026-12-01/e11-b0-vs-selected-r1

python3 -B scripts/research/mac-index-runtime/e11_compare_app.py run \
  --schedule .build/translation-continuation-2026-12-01/e11-b0-vs-selected-r1/schedule.json

python3 -B scripts/research/mac-index-runtime/e11_compare_app.py audit \
  --schedule .build/translation-continuation-2026-12-01/e11-b0-vs-selected-r1/schedule.json \
  --output .build/translation-continuation-2026-12-01/e11-b0-vs-selected-r1/audit.json
~~~

Для Bn — второй отдельный schedule с BN_HOST и новым e11-bn-vs-selected-r1. Proposed порядок каждой серии:

| Block | Arm | Назначение |
|---|---|---|
| 1 | control | первая сторона pair1, начальный drift control |
| 2 | selected | вторая сторона pair1 |
| 3 | selected | первая сторона reversed pair2 |
| 4 | control | вторая сторона pair2 |
| 5 | control | первая сторона pair3 |
| 6 | selected | вторая сторона pair3 |
| 7 | control | конечный drift, отдельно от paired estimator |

На серию336 complete chains:216 paired warm (108/variant),36 final-control warm и84 first/reload observations. По36 paired warm на профиль/variant; per-profile p95 предварительный. Смесь профилей заранее фиксирована, нельзя выдавать mixture108 за108 каждого профиля или за108 независимых quality examples.

Runner сохраняет argv/env/xctestrun pins, полный xcodebuild log, xcresult summary, actual AppPID, embedded-native proof, полные report/PCM/event/memory. Любая ошибка останавливает последующие блоки, без автоматического rerun/подбора. Source hashes проверяются до и после. App guard перед inference проверяет pinned model/resources. Root должен сохранить также post-run unchanged-input evidence по своему общему E11 harness; не принимать новый speed claim без рассмотрения изменившихся ответов/нагрева/нагрузки.

Audit считает пары1/2,4/3,5/6; drift1/7, отдельно общий и по профилям; per-profile precise gate требует оба drift≤5%. Он не принимает модель/продукт автоматически. Любая разница ASR или MT сохраняется полностью. Root отдельно рассматривает смысл, completeness и пиковую память. При drift>5% или эффекте на уровне разброса точная разница скорости неопределённа. Проценты E01/E05/E06 не складываются.

## Что ещё требуется E11

См. ACCEPTANCE_GATES.ru.md: read-only discovery installed apps/LaunchServices; конкретный baseline для production update; возможный отдельный owned update-preservation fixture; direct/Store/compatible/iOS gates, физический iPhone и E07 memory candidate. Live microphone, audible TTS, реальный OS foreground/pressure, длительный Voice и подписанный production release этой подготовкой/файловым тестом не подтверждаются.
