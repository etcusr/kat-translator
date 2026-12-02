# Интеграция проверенного MLX в Apple-сборки Kat

Дата: 2 декабря 2026 года, Europe/Moscow. Все сборки, подготовка runtime и проверки в этом отчёте выполнены на Apple M1 Max 64 GiB / macOS 27.2.1 / Xcode 27.2.

**Результат:** MLX/MLX-metal 0.32.5 включён в современные Mac build inputs. Шесть hosted-проверок приложения прошли без пропусков. Совместимый 0.32.2 подготовлен независимо и прошёл десять native-проверок. iOS arm64 Simulator собран и запущен; его GGUF runtime не менялся. Новый установленный или опубликованный выпуск этим отчётом не подтверждается.

## Область изменения

Современная macOS-сборка получает MLX и mlx-metal 0.32.5 вместе с двумя совместимыми пересобранными расширениями oMLX. Использованы те же Index 9B MLX 4-bit MTP-веса, MTP depth 2, mlx-lm и oMLX, которые прошли E01. Три пользовательские Metal-библиотеки сохранены побайтно. Изменение C++ API ограничено getter `get_max_ops_mb_per_buffer` → `get_default_max_ops_mb_per_buffer`.

Версия для macOS 15–26 сохраняет MLX 0.32.2. Она теперь готовится из отдельного закреплённого baseline, независимо от современного runtime. Минимальные версии ОС, model/package ID, SHA и расположение пользовательских моделей не менялись.

В iOS Index использует llama.cpp + Metal, включая существующий MTP2. Пакеты Python MLX и расширения oMLX в этот путь не входят. E01 не даёт переносимого ускорения iPhone: iOS runtime в данном изменении остаётся прежним. Выполнены сборка и проверка запуска симулятора; новая физическая производительность iOS не измерялась.

## Что подтверждал предыдущий E01

В трёх парных блоках M1 Max средние суммы полного перевода ordinary29 уменьшились с 47,26 до 38,54 секунды, примерно на 18,5%. Отдельная подтверждающая пара показала −21,6%; дрейф baseline составил +3,5%. Это результаты E01 от 1 декабря, а не новые замеры упакованного приложения.

У 27 обычных входов ответы совпали побайтно, у двух сохранился смысл с другими формулировками. Общая ошибка перевода `nucleobases` и неполный повторяющийся стресс остались у обоих вариантов. Первое непустое partial-событие не равно законченной голосовой фразе; существенной экономии памяти E01 не показал. Подробные данные и границы находятся в соседнем отчёте `translation-e00-e01-2026-12-01`.

## Подготовка и упаковка runtime

`prepare-index-mlx.py` теперь принимает явно выбранный профиль, исходный frozen runtime и его manifest. Перед копированием он проверяет полный inventory, версии core/metal, native ABI и SHA шейдеров. Новый набор готовится в отдельном staging-каталоге; предыдущий parent сохраняется для отката. При ошибке publish прежний target восстанавливается. Immutable baseline повторно не перезаписывается.

`prepare-macos15-runtime.py` больше не использует активный modern runtime как основу. Прежняя схема после обновления modern смешала бы новые расширения с ABI старого MLX. Теперь compatible получает независимый B0, затем целиком заменяет MLX tree и dist-info точными payloads двух закреплённых macOS 15 wheels. Полный runtime и текущие worker-файлы проверяются отдельно.

При независимом review найден и исправлен дополнительный дефект: самосогласованный производный manifest мог заявлять прежний baseline, не доказывая сохранность его зависимостей. Теперь 6 559 dependency rows имеют отдельный digest в tracked lock. Из него исключены только два worker-файла, которые сверяются с актуальными исходниками. Подмена retained library или worker с пересчитанным manifest отвергается.

`bundle-macos-runtimes.py` проверяет профиль и полный manifest до первого изменения app bundle. Текущий default в lock — 0.32.5; сведения прежней проверки M3/0.32.2 перенесены в явно исторический объект. Новые результаты M1 не выданы за проверку других чипов.

| Набор | Каталог относительно проекта | Полный canonical inventory SHA-256 |
|---|---|---|
| Исходный B0 | `.build/translation-experiments-2026-12-01/baseline/IndexPython` | `8301ecd4554047cdd837e7ba6706cb6b2d1a8809c38616ae79f5ad96c53d5059` |
| Основа compatible | `Dependencies/build/index-mlx-base-0.32.2/IndexPython` | `8301ecd4554047cdd837e7ba6706cb6b2d1a8809c38616ae79f5ad96c53d5059` |
| Modern 0.32.5 | `Dependencies/build/index-mlx/IndexPython` | `b898fbe348f151576f9f34dec594921023bc093df5ce01f1bd780fb107f9e8b0` |
| Compatible 0.32.2 | `Dependencies/build/index-mlx-macos15/IndexPython` | `203847d729fc7c34e03ca0f4a932a4cda7e828100e1c9866187d54b0fc6a87a0` |

Отдельный dependency digest compatible: `0ed7fca506528a38e9aaa9ce3d8cf39ebd183130a838a089826e32bff3f6e4b4`.

Скрипты используют закреплённые frozen inputs. Полный bootstrap всех Python-зависимостей из пустого checkout в это изменение не входит; прежний процесс также зависел от заранее подготовленного lab-окружения. Повтор E01 должен явно использовать сохранённый B0: активный modern-каталог уже содержит 0.32.5.

## Проверки compatible

После modern promotion совместимый runtime действительно заново подготовлен из permanent B0 и cached verified wheels. Все profile gates прошли. Новых загрузок или компиляции native/XZ в этом шаге не было.

Затем неизменённые production C bridge и embedded Python прошли 10 из 10 native случаев: загрузка, limits, pre-cancel, streaming, отмена из первого partial, отмена из другого потока, повторное использование и смена направления. Реально загружены core и оба native kernels именно из compatible 0.32.2; modern 0.32.5 не подхватился. MTP2 активен; обычные переводы дали по 20 partial callbacks, отмена из partial — ровно один. После отмены следующий перевод совпал с первым ответом этого же engine.

Это функциональная проверка на macOS 27.2.1. Она не доказывает запуск на macOS 15 или скорость другой машины.

## Приёмка Mac-приложения

Финальная тестовая сборка r3: build-for-testing exit 0 за 148,43 секунды. Повтор всех шести hosted-тестов завершился exit 0; xcresult содержит 6 passed, 0 failed, 0 skipped. Время подготовки и длительность тестов не используются как сравнительный бенчмарк скорости перевода.

| Проверка | Результат |
|---|---|
| `testHostedTestsDisableAutomaticModelLoad` | PASS |
| `testMainTextRequestLeavesImageAndCancellationReleasesControls` | PASS |
| `testChunksDefaultOnAndPreserveExplicitChoice` | PASS |
| `testGlossaryDefaultOffAndSavedChoice` | PASS |
| `testIsolatedAppModelTranslationLifecycle` | PASS |
| `testPackagedRuntimeCancellationLimitsAndRouting` | PASS |

Реальный AppModel прошёл RU→EN и EN→RU, отмену из partial, последующий перевод, смену направления без повторной загрузки, явную выгрузку/перезагрузку и shutdown. В packaged native/routing проверке зарегистрирован 21 partial; MTP2, отмена и повторное использование подтверждены. После тестов strict verify повторно проверил 1 409 файлов источников, native inputs, модель, ресурсы и фактические entitlements. Собственные процессы завершены.

SHA-256 исполняемого файла проверенного тестового приложения: `a67ab451a01bc39d113090b2f97d3da7c2862db428a157a0569f3f47e5521f2e`. Это одноразовый test host, не подписанный production release.

Тестовая копия содержит текущие исходники AppModel, RoutedTranslationBackend, MLXTranslationBackend и production bridge. Исследовательские веса клонированы и проверены. У копии отдельный bundle ID, данные и временный каталог; исходники и installed app не заменяются. Значимые byte-identical ресурсы, модель, metadata версий и source/native inputs проверяются по SHA. Для Mach-O проверены исходные native inputs и подпись готового app bundle; после релокации/подписи их SHA не приравнивался к исходному. Отдельный dladdr/import-origin dump из этого app host не снимался. Фактическое происхождение загруженных библиотек установлено отдельно в compatible native-проверке и не переносится автоматически на app host.

Проверяются два defaults-контракта, существующий packaged-runtime routing/cancellation test, настоящий AppModel text lifecycle и две существующие регрессии hosted startup/cancellation controls. Новый сценарий использует реальный переводчик и fail-if-used doubles для ASR, TTS и воспроизведения. Это проверка Swift/AppModel и native runtime; клики GUI и полная голосовая цепочка в неё не входят.

Первый hosted запуск остановлен guard до AppModel: на этом macOS Foundation `temporaryDirectory` игнорирует `TMPDIR` и указывает на общий user temp. Самостоятельный Foundation probe подтвердил причину. Следующий host использует отдельный sandbox container; точный временный путь проверяется до создания AppModel. Временная тестовая конфигурация не является Store-профилем или изменением production signing. У фактической подписи включён app sandbox; единственное временное read-write исключение ограничено точным каталогом этой копии. Стандартные readonly/debugger/testmanagerd entitlements XCTest сохранены и проверены.

Первая серия r3 дала 4 PASS и два отказа preference-unit тестов: переданные helper-ом `-macExperimentalTranslationChunks YES` и `-macExperimentalTranslationGlossary NO` перекрывали тестовые записи через NSArgumentDomain. Оба реальных MLX сценария уже тогда прошли. Повтор на том же app binary и окружении убрал только эти две опции и дал 6/6 PASS. Исходные логи и xcresult сохранены. Для существующего controls-теста в отдельном data root подготовлен обычный пакет из восьми проверенных файлов и catalog receipt; verification cache не подделывался — PackageStore штатно проверил файлы.

Воспроизводимый helper отражает окончательную конфигурацию: отдельный контейнер, подготовка собственного пакета и отсутствие argument overrides для двух тестируемых настроек. После frozen-прогона 6/6 helper изменён только для воспроизведения catalog seed и удаления двух argument overrides: четыре CPU-проверки прошли, нового app rebuild или inference не было. Поэтому исходный receipt сохраняет SHA прежней версии helper, а protocol-followup отдельно связывает его с новой. Последующая правка bundler меняет только подсказку при отсутствии runtime; успешная ветвь упаковки прежняя. Сами production AppModel, root пользовательских моделей и signing policy не менялись.

## iOS

Физический iPhone к M1 не подключён. Во время проверки штатная подписанная generic-device сборка завершилась exit 65 до компиляции из-за недоступных provisioning profiles. Последующий отдельный аудит обнаружил локальный Apple Development key и подходящие профили, но тестовая подпись через SSH получила errSecInternalComponent: доступ к ключу в этом контексте заблокирован. Проба через Xcode также не подтвердила успешную подпись. Это ограничение доступа в текущей сессии, а не утверждение об отсутствии ключей на Mac. Новый подписанный device-пакет не создан.

Первая generic simulator-команда также запросила x86_64; линковка этой архитектуры не нашла Whisper symbols. Для целевого M1 задан arm64, после чего Release-сборка завершилась exit 0. Подпись полученного simulator app проверена `codesign --verify --deep --strict`; main executable — arm64. В iOS bundle нет IndexPython или MLX shared libraries.

В новом отдельном iPhone 18 Pro / iOS 27.2 Simulator выполнены install, launch, screenshot, terminate и shutdown. На первом кадре через 8 секунд ещё выполнялась проверка моделей. При отдельном повторном запуске через 40 секунд показан обычный экран Voice, Russian → English и ожидаемые подсказки для пустого каталога моделей. Эти ожидания не являются измерением времени запуска. Перевод/микрофон/озвучка в симуляторе не запускались. После проверки временный simulator удалён, прежние симуляторы не использовались.

Собранная iOS-версия остаётся 1.2.0 (75); это проверка исходников, а не новый установленный выпуск.

## Сохранность и границы

Четыре исходных чужих изменения — два Android-файла и два CSV — сохранили SHA до/после каждого promotion и native шага. Каталоги и хеши существующих моделей не менялись. Установленные приложения, пользовательские настройки/история, Store-пакеты и публикации не изменялись. Для одноразового Mac test host применена ad-hoc подпись; production signing settings и ключи не менялись. Другие незавершённые изменения Xcode project также сохранены и исключены из этого изменения.

Лицензии MLX и mlx-metal 0.32.2/0.32.5 совпадают побайтно: 1 066 байт, SHA `ccfab7ccb2ea306f71531c8ca77bb55507606cd90768b1e32b8b52ab5b48cf01`. В новых runtime сохранены их собственные license-файлы; историческое обозначение 0.32.2 в исходном сборнике notices не выдано за version manifest нового runtime.

Не подтверждены: физическое iOS-ускорение, macOS 15, NAX-capable Mac, полный ASR→MT→TTS, установочный upgrade и новый signed/Store release. NAX capability branch и его shaders не отключались; проверенный выигрыш относится к M1 Max.

## Доказательства и воспроизведение

- `mac-acceptance.json`: очищенная сводка app-level приёмки, источники и SHA локальных полных receipts.
- `compatible-native.json`: десять functional случаев и проверка реально загруженного 0.32.2.
- `ios-verification.json`: arm64 Simulator build/launch и точные ограничения.
- `verification.json`: целевые CPU-проверки, профили, сохранность и перечень исходных evidence SHA.
- `ios-simulator-settled.png`: обычный экран после отдельного запуска пустого тестового симулятора.
- `REPRODUCE.md`: команды и точные входные каталоги. Полные локальные логи/xcresult остаются под `.build/apple-mlx-integration-2026-12-02`.

## Следующий этап

E02: Hy-MT3 1.8B Q4_K_M. Веса загружены непосредственно на M1, SHA и встроенные tokenizer/template/EOS проверены. Два функциональных перевода прошли через существующий GGUF runtime. Парные серии и выводы качества публикуются отдельно; модель не добавляется в каталог приложения только на основании smoke.
