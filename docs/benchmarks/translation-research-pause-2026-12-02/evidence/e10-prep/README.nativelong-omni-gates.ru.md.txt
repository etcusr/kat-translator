# E10 NativeLong и Omni: предметные условия запуска

Подготовка на M1 Max; никаких новых весов, runtime installation, compilation, inference или device scans здесь не выполнялось. Решение принимает root на этапе E10. Старый gate-facts.json — исходный снимок метаданных; этот файл уточняет продуктовые сценарии и новый проверяемый gate.

## NativeLong: сценарий существует, остаточный дефект надо проверить на свежем Bn

Текущий apps/macos/MLXTranslationBackend.swift явно выбирает TranslationChunks.plan при включённом chunks. Default в MacTranslationOptions — true; фактическое личное сохранённое значение пользователя эта подготовка не читала и не меняла. Сам shared/packages/OfflineCore/Sources/OfflineCore/TranslationChunks.swift использует максимум128 исходных токенов, предпочтение границам предложений/строк/пробелов; соседний исходный контекст между вызовами не переносится.

Каждая часть дополнительно проходит настоящий TextSegments + TranslationPreflight: prompt<=1536 и запас ответа ceil(sourceTokens*1.5)+64 в контексте2048. Код1 вызывает TranslationWork.splitCurrent, завершённые части объединяет TranslationJoiner. Это надёжно покрывает исходные интервалы, но сохранение интервалов не гарантирует связность, правильные местоимения и общую терминологию перевода.

OCR передаёт общий TranslationDocument для опционального словаря. Это не добавляет весь документ в каждый обычный MT-запрос. Словарь выключен по умолчанию, ограничен RU→EN и может закрепить неверный термин. Отдельные прошлые контекстные эксперименты не являются действующим product path.

Есть конкретные исторические основания:

- mac-glossary-corpus-2026-10-20: cooling — water consumption вместо flow rate в обычном режиме; logistics — covers/lids, housings/casings/units; support_dialogue — keep backup until verification is complete превращалось в Save the backup before completing the verification.
- Там же: software — server has already shut down вместо завершения задания; standby — reservation и неясное разрешение записи одной стороне. Даже glossary не давал общего улучшения и мог распространить ошибку.
- mac-chunk-context-2026-10-20: перенос ближайшего контекста исправил женский род и значение bank на отдельных границах, но не удалил все ошибки более дальнего контекста.
- Текущий default-chunks.md честно сохраняет ограничение согласованности между частями.

Это результаты старого M3/MLX окружения, а не новые факты об ошибках M1 Bn0.32.5. Поэтому следующий конкретный шаг — свежий document screen текущего Bn до загрузки NativeLong. Отсутствие опубликованного RU↔EN long score не делает языковое условие ложным: закреплённый официальный doc client уже содержит ru-en/en-ru и два файла шаблонов.

## Подготовленный свежий Bn gate

Новые файлы:

- scripts/research/mac-context-terms/document_gate.py — отдельный prepare/run; старые corpus_runner.py, runner.py и архивные опыты не меняются.
- scripts/research/mac-context-terms/DocumentGatePlanner.swift — RPC-обёртка. При будущей явной компиляции линкует без правок настоящие TranslationChunks.swift, TextSegments.swift, TranslationPreflight.swift, TranslationProgress.swift. Python исполняет только count/run через явно указанный Bn Engine. Разбиение, повтор после code1, покрытие и join делает Swift.
- nativelong-fresh-documents.json — четыре новых синтетических документа до любых результатов: два RU→EN, два EN→RU; два Text, два replay распознанных OCR-блоков. Критерии не передаются модели.
- ../e10-nativelong-bn-gate-prepared/plan.json — замороженные inputs, исходники Swift, metadata и расписание; binary/build receipt/results отсутствуют.

Выбор по умолчанию: три известных документа cooling, logistics, support_dialogue из старого8RU корпуса + четыре новых. Два измеренных прохода дают14 document requests, отдельные короткие прогревы и одинаковые контрольные RU/EN запросы до/после. Все native попытки и полные ответы сохраняются, включая code1 перед split/retry; план содержит конкретный порядок по seed10071/10072.

Новые Text-документы имеют575RU и866EN слов; OCR replay267RU и351EN слов. Это не token counts. Фактические whole source/prompt tokens и fits2048 записывает будущий run настоящим tokenizer. Новые документы содержат независимые абзацы, разные участники, условия приёмки, численные расхождения и финальное указание; это не размноженный стресс-текст.

Полный повтор старой glossary-сетки не нужен: gate использует только chunks=true/glossary=false. Данные разнесены по known/new, Text/OCR, направлениям. OCR replay проверяет MT известных блоков; распознавание изображения, геометрию, cache и AppModel он не проверяет.

Существующего пригодного standalone planner с доказанным соответствием текущим production sources в исследовательских каталогах M1 не найдено. Подготовлена новая явная build-рецептура; никакой бинарник не назван проверенным без компиляции.

### Команды, которые ещё не выполнялись

Из корня проекта, только в свободное от других тяжёлых работ окно:

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-prepared/build-planner.py
```

build-planner.py проверяет SHA замороженных source inputs и M1 Max, отказывается перезаписывать binary и сохраняет planner-build-receipt.json. Подпись/профили Xcode не настраивает.

```sh
env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-context-terms/document_gate.py run \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-prepared/plan.json
```

Runtime, worker и исследовательские веса указаны явно в plan, без обращения к ~/Library/Application Support. Run заново проверяет полный runtime inventory против принятого Bn, модельные файлы, worker/metrics/lock, actual imported MLX0.32.5/MLX-metal0.32.5 и MTP2 активацию. Hash verification прогревает файловый кеш; cold-storage timing не заявляется. Старый E03 manifest используется как эталон ожидаемых SHA, а не переименовывается в свежий факт проверки.

Если текущие source pins изменятся к E10, подготовить новый каталог через document_gate.py prepare с теми же явными --runtime/--worker/--model/--metrics/--bn-manifest/--fresh-corpus/--python. Не изменять уже замороженный plan.

После выполнения требуется отдельный разбор полных результатов до запуска NativeLong. Проверить каждое исходное условие, участников, числа, терминологию на расстоянии, отсутствие сокращения/добавления/дублирования и финальное указание. Стабильная существенная ошибка связности/полноты/терминологии, особенно на новом документе, обосновывает NativeLong screen. Одни вариативные синонимы без потери смысла не достаточны. Runtime failure сначала диагностируется, он не доказывает превосходство другой модели. Если существенных остаточных проблем нет, условие запуска NativeLong отмечается невыполненным для проверенных сценариев.

Дрейф короткого контроля >5% запрещает точный вывод о скорости; здесь вообще нет кандидата или заявления об ускорении. Memory snapshots не являются пиком всего приложения. Python AST/--help и source-preparation проверки PASS; Swift ещё не компилировался, RPC/runtime gate ещё не выполнялся.

## Exact NativeLong inputs для возможного следующего screen

Официальные имена репозиториев сохраняют Nailong, хотя карточка называется NativeLong9Bv1.1.

| Вход | Pin |
|---|---|
| GGUF repo/revision | IndexTeam/Index-Nailong-9B-GGUF @ 6a495efa273b70f41ac94ce649b1bdb2465dc520 |
| Первый артефакт | Index-Nailong-9B.Q4_K_M.gguf, 5 629 108 800 байт |
| GGUF SHA256 | 8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7 |
| Base repo/revision | IndexTeam/Index-Nailong-9B @ b1eb976718173316d254756d73d5eb1a7d87ab61 |
| Architecture/profile | qwen35; MTP0, prediction head disabled; published context262144 shared input/output |
| Official client commit | 5bc437dffea3a7605604e70e6a459c44e6fea19f |
| RU→EN direction template SHA256 | 1f9c89bc87ae0d3fb7dbf8fbf8ac47a16ab66a5597128966ea46c80513413f60 |
| EN→RU direction template SHA256 | 017a8d8238d8d768fa6a9c6fadb70829d43904fc4de490f78aeebb7844e4fda1 |
| NativeLong tokenizer.json | 19 989 325 байт; SHA256 06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523 |
| Base small metadata | config.json blob5c68c9486c0489be9c59e7bd1fdb9f4642cecb04; tokenizer_config.json blobd6b53ef32096233f2f5f60477e1fb1eea02897d1; chat_template.jinja bloba585dec894e63da457d9440ec6aa7caa16d20860 |
| License | Apache-2.0 по pinned cards/root license; metadata snapshots рядом |

Официальный doc client заменяет ровно один marker полного источника в nailong_ru-en.txt/nailong_en-ru.txt, передаёт один user message, greedy temperature0/top_p1/top_k-1/min_p0, enable_thinking=false и stop_token_ids248044/248046. Шаблон требует полного перевода, одинаковых имён/терминов и порядка абзацев. Его первая строка называет исходник романом; для технических документов это реальная особенность исходного шаблона. Нельзя молча исправить её и объявить профиль официальным: при необходимости отдельный явно объявленный document-instruction вариант.

Сохранены direction templates и client source; base chat_template/config/tokenizer_config пока только закреплены API blob/revision, не загружены и не проверены локальным render. До smoke нужны точные байты, SHA/render, фактические GGUF token/EOG/context checks и лицензии. Не переносить Hy30 template/EOS либо предполагать MTP2.

Для ограниченного screen разумно отдельно объявить context8192 с резервом prompt<=4096/output<=4096, если фактические counts корпуса помещаются. Это исследование отдельного документного бюджета, не обещание работы на256K. Основной продуктовый контроль — текущий Bn MLX/MTP2 с фактическим Swift разбиением и тем же источником. Сравнение одновременно затрагивает модель, runtime и документный режим; не приписывать весь эффект весам. Удобный дополнительный короткий контроль — NativeLong на малом документе, который целиком помещается в оба режима. Любой расширенный контекст, sampler или quantization меняется отдельным фактором.

## Omni: релевантные Kat сценарии есть, M1 совместимость не доказана

Omni нельзя отклонять целиком только потому, что его audio API не объявляет русский. В Kat уже есть английский и китайский языки: LanguageSelection.swift содержит zh с whisperCode=zh и голосом; TranslationModel использует Chinese(Simplified); assets/catalogs/models.json содержит Huayan. ConversationPipeline выполняет ASR→MT→TTS, WhisperBackend распознаёт с translate=false. Поэтому EN↔ZH voice-to-translated-text и затем тот же TTS — существующие сценарии приложения.

Возможная гипотеза Omni: единый audio→translated-text уменьшит ошибки промежуточного ASR или стоимость двух моделей. Это гипотеза, не измеренный выигрыш. Полезный малый screen: заранее закреплённые чистые/шумные короткие клипы EN и ZH с проверенными текстами, числами/отрицаниями/именами; сравнить весь текущий ASR→MT и Omni audio translation. Для реального Voice результата добавить одинаковый TTS и измерить первую полезную/первую голосовую фразу, полную задержку и общую память. Сам ASR score или текстовая таблица Omni этого не доказывает. Русские/украинские/белорусские audio task отсутствуют в API; их не выводим из общего multilingual text claim.

Image translation тоже совпадает с существующим классом задач Kat. HybridOCR использует доступные на конкретной ОС Vision languages, а открытый fallback ограничен RU/EN; реальные supportedRecognitionLanguages здесь не вызывались. Для image screen нужен конкретный язык/вид документа и сравнение полной OCR→MT цепочки, порядка блоков/таблиц/чисел и полноты; обычный text score недостаточен. Для RU/UK/BE image качество не подтверждено просмотренными данными, что не равно доказанной неспособности.

### Наблюдаемые readiness ограничения

- Omni2B revision00303f1ec75bc736f81e3be0561e151ff0c4ec72; Omni9B revision9815a970b71f961064a4605fe4a6f6dd927f7769. Пакеты — отдельные native-format checkpoints с audio/vision modules, не замена URL обычного IndexGGUF.
- Loader требует transformers==5.6.0 строго. Имеющийся OpusPython содержит4.57.6, IndexPython5.17.0; оба не подходят без отдельного окружения. Существующие принятые среды менять нельзя.
- Publisher configuration: PyTorch2.11.0+cu129/Transformers5.6.0/Safetensors0.7.0. Имеющийся OpusPython — torch2.14.1/safetensors0.8.0. Совпадение или переносимость не доказаны.
- Default placement — GPU0; image path содержит torch.autocast('cuda', dtype=bfloat16). Это прямой непроверенный CUDA участок для M1, требующий отдельной совместимости.
- Audio-only API допускает device_map override и load_visual=false. Поэтому отсутствие CUDA не является доказанным запретом всех CPU/MPS audio путей; после source-аудита remaining frontends можно отдельно пробовать совместимость. Пока такого smoke нет.
- Для самого малого audio-only2B language/model.safetensors — 4 780 810 864 байт/SHA be79b148b97c00990a973eaa536671c002958e642070e4abb3f137e75666c474; modules/audio529.safetensors — 1 312 692 284 байт/SHA1241e5e8710579ad79a3a4cef3a627fe4993ed5f4fffe01a99f9fbe0be6e9d05. Суммарно только эти веса6 093 503 148 байт, не2GB. Visual297 добавляет1 325 699 152 байт/SHAbfbd22080f07f2fb2a83acad9508bfd78e4e297ee16fd0b18b64c4134f49e4a9.
- В package API/card нет отдельного LICENSE/license field, хотя root Index repository Apache-2.0. До принятия нужно явно сверить разрешение на пакет и компоненты; root license сам по себе не является завершённой проверкой package contents.
- Audio generation использует greedy и лимит256 новых токенов. Неполный ответ при длинном клипе — ошибка полноты, а не ускорение.

Предлагаемый статус: scenario relevance выполнена для EN↔ZH существующего voice path; потребность/ожидаемый выигрыш требует закреплённого chain-level baseline. M1 environment/runtime и package-license readiness не завершены. Если root допускает ограниченный compatibility stage, сначала отдельная среда/source/API проверка, затем минимальный audio-only2B smoke; без успешной совместимости не делать дорогую сравнительную серию и не заявлять интеграцию. Отложить с этими конкретными условиями честнее, чем объявить «Omni не относится к Kat».
