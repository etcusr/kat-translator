# NativeLong: отдельная подготовка ограниченного document screen

## Текущее состояние

Подготовлено на подтверждённом M1 Max. NativeLong **ещё не допущен к weights/inference**: свежий Bn document gate не запускался и существенные остаточные дефекты на этом M1 ещё не установлены. Подготовка не меняет этот статус.

Пять новых helpers в scripts/research/mac-index-runtime:

- nativelong_profile.py — точные official pins, RU↔EN doc prompt, ограниченный parser actual GGUF metadata.
- nativelong_prepare.py — генерирует отдельный MTP0/greedy bridge из сохранённых d812 источников/архивов. Сам не компилирует.
- nativelong_runtime.py — будущая ctypes-обёртка, actual readback/EOG/token probes, partial/cancel/reuse/metrics.
- nativelong_document.py — prepare/render, будущие native smoke и whole-input document screen.
- nativelong_download.py — явная загрузка official Q4_K_M только по завершённому Bn admission receipt; без --execute печатает план.

Production, Hy30 и E03 frozen/generated источники не менялись. Не устанавливались environments/dependencies, не компилировались Swift/C++, не загружались модели, не запускались GPU/inference/device/signing операции. Из интернета получены только3 small official metadata файла суммарно10,863 байта.

## Закреплённые официальные входы

| Артефакт | Точный pin |
|---|---|
| Base | IndexTeam/Index-Nailong-9B @ b1eb976718173316d254756d73d5eb1a7d87ab61 |
| GGUF | IndexTeam/Index-Nailong-9B-GGUF @ 6a495efa273b70f41ac94ce649b1bdb2465dc520 |
| Первый quant | Index-Nailong-9B.Q4_K_M.gguf, 5,629,108,800 bytes |
| GGUF SHA256 | 8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7 |
| Official client/templates | bilibili/Index-Translate @ 5bc437dffea3a7605604e70e6a459c44e6fea19f |
| RU→EN template SHA | 1f9c89bc87ae0d3fb7dbf8fbf8ac47a16ab66a5597128966ea46c80513413f60 |
| EN→RU template SHA | 017a8d8238d8d768fa6a9c6fadb70829d43904fc4de490f78aeebb7844e4fda1 |
| config.json SHA | e673432d4090538b482fbce2701a61ddb15154d94253cfa1a7549978f58359b6 |
| tokenizer_config.json SHA | 353c083805d863719e54973335a38e252a92e1ac64d32b83bb0b333cc1644ef2 |
| chat_template.jinja SHA | a4aee8afcf2e0711942cf848899be66016f8d14a889ff9ede07bca099c28f715 |
| tokenizer.json SHA | 06b9509352d2af50381ab2247e083b80d32d5c0aba91c272ca9ff729b6a0e523; 19,989,325 bytes |
| Official license | Both pinned cards declare Apache-2.0; root LICENSE SHA c95bae1d1ce0235ecccd3560b772ec1efb97f348a79f0fbe0a634f0c2ccefe2c |

Все URLs/bytes/SHA сохранены в official-source-pins.json и metadata/fetch-receipt.json. Small base metadata дополнительно совпали по Git blob IDs из pinned API snapshots. Точный tokenizer уже был в public research Index9B MLX directory; его полный SHA совпал с NativeLong. Файл переиспользуется read-only, не скачан и не скопирован.

Ключевые первичные ссылки:

- [Base card](https://huggingface.co/IndexTeam/Index-Nailong-9B/blob/b1eb976718173316d254756d73d5eb1a7d87ab61/README.md)
- [GGUF card](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/blob/6a495efa273b70f41ac94ce649b1bdb2465dc520/README.md)
- [Official doc client](https://github.com/bilibili/Index-Translate/blob/5bc437dffea3a7605604e70e6a459c44e6fea19f/inference/llm/doc_translate.py)
- [Root license](https://github.com/bilibili/Index-Translate/blob/5bc437dffea3a7605604e70e6a459c44e6fea19f/LICENSE)

## Template и ограниченный профиль

Официальный doc client поддерживает ru-en/en-ru и заменяет ровно один marker полного источника. Нормализация источника: CRLF→LF и внешнее strip. Наши7 corpus sources уже совпадают с этой формой, поэтому ни символа содержимого при подготовке не меняется.

Один user message, без system/tools/history; add_generation_prompt=true, enable_thinking=false. Prompt заканчивается:

```text
<|im_end|>
<|im_start|>assistant
<think>

</think>

```

Official stop IDs248044/248046 — endoftext/im_end. Vocab248320, im_start248045, think248068/248069. Model config явно MTP0, train context262144. Исследовательский профиль отдельно объявлен **8192 total / prompt≤4096 / output≤4096 / MTP0 / greedy**. Он не подтверждает256K и не является прежним product2048 profile.

Temperature0/top_p1/top_k−1/min_p0/repetition1/presence0, обычный greedy sampler. Default стоп — exact official IDs. Native GGUF EOG остаётся отдельным stop-only контролем для smoke; он не подменяет EOS-профиль молча. Literal control strings внутри source в native wrapper токенизируются controls=false; для обычного корпуса требуется точное совпадение native и official HF IDs. Для literal strings это явно отдельная защищённая tokenization policy и не заявляется HF bit equivalence.

Первая строка official direction templates называет исходник романом. Слова не исправлялись для технических документов. Возможная другая document instruction — отдельный фактор с отдельной фиксацией.

## Свежая подготовка Bn после E05

Прежний e10-nativelong-bn-gate-prepared сохраняется, но его TranslationProgress source pin устарел после E05. Новый каталог:

`../e10-nativelong-bn-gate-poste05-r2/`

Plan SHA256: `75c66d7b66424481dc37176ec9c9eefe782e03ddf4a63cd358d75e404f443c19`.

Known/fresh corpus bytes и расписание полностью совпадают с прошлой подготовкой:
- known corpus SHA da6d7843ebd74e3c399e8c1a61952c456936d875788440bc5e36b103188a65b9;
- fresh corpus SHA485f1d7caa679c0f8479439fab3239801b8edfc2e853dccff8690a8ec3d9d6b8;
- 3 известных RU→EN +4 новых (RU/EN Text и OCR replay),2 прохода,14 document requests, seeds10071/10072;
- те же runtime0.32.5/worker/weights/MTP2/metrics/standalonePython;
- тот же настоящий production Swift planner/preflight/work split/joiner; обновлён только TranslationProgress source pin.

Root подтвердил завершение E05 app7/7, zero skip и отсутствие дальнейшего production fix перед этим prepare. Никакой Swift compile или перевод при новом prepare не выполнялся. Новая build-рецептура всё равно должна быть явно исполнена, а sources повторно совпасть при запуске.

### Будущий Bn gate: только root в последовательное окно

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-poste05-r2/build-planner.py

env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-context-terms/document_gate.py run \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-poste05-r2/plan.json
```

После этого разобрать полные ответы и source conditions до NativeLong output. Условие допуска — конкретная воспроизводимая существенная ошибка полноты/связности/терминологии нынешних chunks, а не только вариативный синоним. Сохранить результат на новом корпусе отдельно от известного. Runtime failure сначала диагностировать. Если существенных остатков нет, weights не скачиваются, NativeLong откладывается по проверенному условию.

## Что уже проверено без native inference

Подготовлен `bridge-r1/manifest.json` и build.py;35+ retained inputs проверяются против неизменяемого frozen-llama-d812-inputs/manifest.json. Source generator прошёл все unique-anchor проверки, C++ compile **не выполнялся**. В source явно mp.load_mtp=false, #error при KAT_IOS_MTP, фиксированные caps и readback. Generated source SHA e59620a7e477ceda5f51c8a1f83b7f646a21b5cad4695f6639bb16a729c1e015. Production library не заменяется.

Первоначальный `document-r1/plan.json` сохранён. Для будущего запуска после диагностической поправки отмены используется `document-r3/plan.json` (см. раздел ниже). Независимый Jinja3.1.6 render official template ранее совпал с nativelong_profile на7/7 документов; tokenizer0.23.3 использовал exact tokenizer.json. Это CPU-only чтение tokenizer, без Torch/MLX/model loads. Исходные render receipts/token IDs остаются в document-r1/render-checks.json; prompt/tokenizer/profile в r3 не изменены.

| Case | Direction | HF prompt tokens |
|---|---|---:|
| cooling | ru-en | 502 |
| logistics | ru-en | 487 |
| support_dialogue | ru-en | 529 |
| e10-new-ru-commissioning | ru-en | 1114 |
| e10-new-en-archive | en-ru | 1103 |
| e10-new-ru-ocr-courier | ru-en | 672 |
| e10-new-en-ocr-exhibit | en-ru | 539 |

Все входят в4096. Это input counts, а не оценка длины будущего перевода и не доказательство завершения по EOS. Actual GGUF/tokenizer/template/EOG ещё не проверены, потому что весов нет.

## Admission receipt

Это локальная запись исследовательского решения root после Bn review, не запрос нового пользовательского разрешения. Helpers сами её не создают.

Структура файла, **не готовое одобрение**:

```json
{
  "schema": "kat.nativelong.admission.v1",
  "decision": "run_limited_screen",
  "allow_weights": true,
  "allow_inference": true,
  "license_reviewed": true,
  "bn_plan": {"path": "ABSOLUTE_BN_PLAN", "bytes": 0, "sha256": "ACTUAL_SHA"},
  "bn_results": {"path": "ABSOLUTE_BN_RESULTS", "bytes": 0, "sha256": "ACTUAL_SHA"},
  "quality_review": {"path": "ABSOLUTE_REVIEW", "bytes": 0, "sha256": "ACTUAL_SHA"},
  "remaining_material_defects": [
    {"case_id": "ACTUAL_CASE", "evidence": "Actual source/output clauses, repeats and severity"}
  ]
}
```

Подставить реальные bytes/SHA/дефекты. Downloader требует allow_weights, license_reviewed, не пустые actual defects и завершённый Bn results; inference также требует allow_inference и точный Bn plan данного candidate plan. Наличие сценария или прежние M3 ошибки сами по себе не заполняют эту запись.

## После допуска: явная цепочка

Ни одна из этих команд пока не выполнялась. Execute только на M1 Max, последовательно с остальными этапами.

```sh
python3 -B scripts/research/mac-index-runtime/nativelong_download.py \
  --admission /ABSOLUTE/REVIEWED/ADMISSION.json \
  --model-directory model-store/research/nativelong9b-6a495efa \
  --receipt .build/translation-continuation-2026-12-01/e10-nativelong-prep/download-r1.json \
  --execute

python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-prep/bridge-r1/build.py
```

Downloader закрепляет URL/revision/bytes/SHA, не перезаписывает existing final/partial, сохраняет partial при ошибке. Проверяет существующий exact file вместо повторного скачивания. Build проверяет все frozen source/static/generated inputs и Apple M1 Max; не трогает production Dependencies.

Будущий actual metadata-only probe возможен до library load:

```sh
python3 -B scripts/research/mac-index-runtime/nativelong_profile.py probe \
  --model model-store/research/nativelong9b-6a495efa/Index-Nailong-9B.Q4_K_M.gguf \
  --output .build/translation-continuation-2026-12-01/e10-nativelong-prep/actual-gguf-r1.json
```

Он проверяет весь SHA5.6GB и читает bounded GGUF metadata: architecture, tokenizer IDs, context metadata, embedded chat template, tensor count. Нативное is_eog этим не подтверждается.

```sh
env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/nativelong_document.py smoke \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-prep/document-r3/plan.json \
  --admission /ABSOLUTE/REVIEWED/ADMISSION.json

env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/nativelong_document.py run \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-prep/document-r3/plan.json \
  --admission /ABSOLUTE/REVIEWED/ADMISSION.json
```

Перед model load фиксируется actual GGUF metadata. Native probe проверяет actual context8192/prompt4096/output4096/MTP0/vocab248320/train262144/threads4/GPU99/FA1. Все native corpus token IDs должны совпасть с exact HF tokenizer; embedded actual GGUF Jinja должен дать тот же single-user render. Перечень actual native EOG записывается полностью.

Smoke требует official/native stop-only parity в обоих направлениях, greedy repeat, pre-cancel, отмену после наблюдённого partial, последующий reuse, tiny-buffer/input cap, literal-control isolation, unload/reload. Отмена после partial не выдаётся за наблюдение конкретного Metal kernel. Load cancellation/concurrent free не поддерживаются; зависшая отмена помечает handle unresponsive, чтобы не освободить его при активном native call.

## Whole-document screen и критерии интерпретации

Candidate использует **ровно те же полные источники, known/new tags, schedule и repeats**, что Bn gate. Whole source — blocks joined with blank lines, включая OCR replay. Запрос не разбивается, не обрезается и не повторяется по другим budgets. Prompt>4096 сохраняется как budget-rejected; outputcap/code1/отмена сохраняют полный доступный partial и считаются неполнотой, а не успешным быстрым переводом. Полные ответы, final raw partial bytes base64, token/stop diagnostics, наблюдения latency/thermal/process memory и Bn counterpart сохраняются в results.jsonl.

OCR mode здесь не распознаёт изображение и не проверяет визуальную геометрию: это сравнение MT одного документа с прежней обработкой известных блоков. Оценивать порядок/полноту/числа/условия/participants/final instruction/terminology отдельно от byte equality.

Каждый native run включает warmup и одинаковые короткие controls before/after. Дрейф>5% запрещает точный вывод о скорости. **Этот маленький одиночный screen вообще не даёт точного относительного ускорения**: Bn gate и candidate пока не образуют3 чередующихся пар, модель/runtime/MTP/context/document policy различны. Чтобы заявить системный выигрыш, нужны свежие отдельные A/B,B/A,A/B блоки с одинаковыми corpus и контролем, затем отдельная сессия финалиста. Чтобы атрибутировать эффект весам, понадобятся дополнительные controls с одинаковыми runtime/template/context.

Измеряется sampled peak одного процесса, включая Python tokenizer/metrics, не app memory и не Metal whole-system peak. Для финалиста остаются100 уникальных RU↔EN/20 heldout, целевые Text/OCR app tests, общий ресурсный профиль и E11. Никакой helper не меняет каталог/Auto/production или не принимает модель автоматически.

## Повтор и сохранность

Все experiment/output files создаются эксклюзивно. Исправление helper/input требует нового bridge/plan/output каталога; старые freeze/result files не править. При изменении production planner sources заново подготовить Bn plan с теми же corpus и новый candidate plan. Root сохраняет исходные evidence и отдельно обновляет stage docs/handoffs/local commit.


## Диагностическая поправка отмены перед запуском: document-r3

Source-only review выявил дефект в прежнем `nativelong_runtime.py`: итоговый флаг `cancel_after_observed_partial` зависел от наличия любого partial к завершению запроса. Поэтому отмена по watchdog с partial, появившимся уже после cancel, могла пройти проверку наблюдаемой фазы. Нативного воспроизведения этого сценария не выполняли; это установленный дефект предиката, а не наблюдённый сбой модели.

Исправлен только Python runtime helper. Он отдельно сохраняет `cancel_reason` (`pre_cancel`, `observed_partial`, `watchdog` или null), `watchdog_fired`, `first_observed_partial_seconds` и `cancel_request_seconds`. Для проверки observed-partial исходный partial должен быть пустым; существующий smoke уже выполняет перед ней завершённый pre-cancel. Момент первого непустого partial фиксируется после чтения, момент запроса cancel — непосредственно перед вызовом flag_cancel. Watchdog имеет приоритет, если срок уже истёк. Строгий флаг фазы требует причины observed_partial, отсутствия watchdog и `0 <= observed <= request`; неизменённый document smoke дополнительно требует native code2. Time-based/watchdog cancellation эту проверку не проходит, даже если partial виден при завершении.

Это наблюдение доступного partial, а не доказательство прерывания внутри Metal kernel. Нативные ограничения load cancellation/concurrent free остаются прежними. Изменений prompt/template/tokenizer/EOS, sampler, context/budgets, model/revision/weights, native bridge/build inputs, корпуса или порядка запросов нет. Bn plan poste05-r2 и bridge-r1 сохранены; 14 небольших planner/context source pins Bn после E06 совпали. Старые receipts не переписывались.

- Исправленный runtime helper SHA256: `4acfe8729bf866b622f3f5776ccce7535b9555a725330aff533db35546fe2b8b`.
- Новый document-r3 plan SHA256: `41ca7a78f104745384702e8958c1611b246206b743a877adbe108176b6cc2b26`.
- До исправления runtime SHA256: `3e8e816c4e7949693dd470afcfa62150f2ed70dd720b2b41a75470466945f768`.
- Снимки, исходный plan, patch, source checks и итоговый manifest: `cancellation-evidence-r1/`.
- 12 целевых source-only predicate checks пройдены, включая watchdog с поздним partial, pre-cancel, отсутствующие timestamps и observation после request. Проверена AST; imports runtime, native/model executions, builds, downloads и большой повторный hashing не выполнялись.

Новый план меняет только pin этого helper, причину поправки и render destination для нового каталога; все научные входы остались прежними. Прежняя проверка Jinja/tokenizer не повторялась, потому что её входы не менялись. Фактический NativeLong smoke и document screen всё ещё **не выполнялись**, допуск по свежим полным Bn документам остаётся обязательным.
