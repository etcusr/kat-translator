# E05 — независимая проверка исходных результатов

Метрики пересчитаны из полных JSONL: сверены SHA с receipts, exit, закреплённые входы, порядок и полнота сегментов. Модели не загружались, крупные модельные файлы не хешировались, исходные результаты не менялись.

«Независимая» здесь означает самостоятельный пересчёт сохранённых raw-данных и receipts. Автор этого аудита также подготовил часть harness. Это не независимая слепая оценка качества и не независимая экспертная панель; первоначальный masked review и последующая проверка raw — разные действия.

## Прямое подтверждение production API

| Путь | Пары Δ времени | Дрейф | Paired baseline/candidate | p50/p95 baseline → candidate |
|---|---|---:|---:|---|
| Big PyTorch scalar→batch8 | -60.951%/-61.098%/-61.037% | +0.102% | 108/108 | 605.46/1220.84 мс → 286.00/385.70 мс |
| CT2 CPU4.6 scalar→batch2 | -26.734%/-30.969%/-25.499% | +4.308% | 120/120 | 628.87/747.02 мс → 447.02/571.87 мс |

Квантили nearest rank по трём парным процессным блокам; заключительный drift-блок исключён. Это описательные распределения повторных запросов, без CI или независимых quality samples.

## Первый готовый batch и память

- **Big first completed batch p50/p95:** 133.95/166.63 → 285.99/385.69 мс.
- **Big sampled process peaks, MiB:** footprint 1430.24→1585.02; RSS 558.03→559.11; Metal 1043.77→1201.92.
- **Directions first completed batch p50/p95:** 193.00/212.84 → 253.15/340.35 мс.
- **Directions sampled process peaks, MiB:** footprint 558.17→574.11; RSS 572.86→588.81; Metal 0.06→0.06.

Во всех измеряемых строках first_token_seconds=null. Первый готовый batch не является первым токеном, Voice-фразой или слышимой TTS. Память относится к процессу, снимается выборочно, может пропускать краткие пики и не складывается между метриками; whole-app RAM не измерялась.

## Полнота, качество и ограничения

- Все семь серий E05: 49 process blocks, 784 measured, 672 warmup/conditioning, 147/147 функциональных проверок; пропусков0.
- Каждый process exit=0 и measured code=0; thermal measured/warmup=0. SHA raw JSONL совпали с receipts; полные исходные документы и порядок сегментов сохранены.
- Big confirmation: полная byte parity;252 measured+182 warm/conditioning,21/21 checks.32 уникальных сегмента/8 исходных документов; четыре объединения дают12 shapes, не новые quality cases.
- Native confirmation:280 measured+140 warm/conditioning,21/21 checks. Единственное изменение совпадает с закреплённым review и exact whitelist: zeigt6,4Volt. → zeigt6,4Volt an. в e05-ru-de-equipment-1. Общая терминологическая проблема Zeitschrift сохраняется.
- Native batch4 discovery добавлял minor noun-phrase дефект rental; выбранbatch2. Gate native batch8 остался false из-за отсутствия exact parity. Big batch2 discovery drift−6,608% исключает точный speed claim для той серии; этот результат сохранён.
- Big real decode: ordinary cancellation criterion наблюдал flag на третьем шаге, outer2 без partial; same-input recovery byte-exact, model load count1→1. Отдельный настоящий worker subprocess проверил wire/cancel/watermark/late-cancel/reuse, exit0, лишних responses0; его timer не доказывает decode phase.
- Native16/16 functional: scalar/production/trace output parity, порядок, mixed limits, invalid group/budget, pre-cancel, observed decode3, same-input recovery, unload/reload. Trace не использовался в timing.
- Применимость: готовые Text/OCR сегменты; scalar Voice отдельный путь. App/UI/TTS, OS memory pressure, физические устройства и E11 финально не приняты.

## E06 — source review

- Pilot uses native load_count deltas around prepare; gate is loaded-request prepare time / all request time >=10%, with actual loads>0.
- Native load_count increments after successful creation in prepare; unload clears model/replica/loaded pointer and preserves monotonic counter.
- One bidirectional pair alternates across repetitions; full10x4 requests/block supplies120 paired requests per variant.
- Residency2 candidate requires zero measured actual loads, cache_hit on every measured request and max2 live contexts.
- OrderedDict moves hits to MRU and evicts LRU before replacement creation; live contexts are bounded at2.
- Two-direction corpus never exercises third-route eviction. Separate A,B,A,C,B functional probe should verify B then A eviction and exact reuse/recovery.
- Explicit unload/reload is covered; OS memory pressure, app dispatch and device acceptance remain separate.
- Research cache has one fixed package root; app cache identity and actual whole-app RAM require integration acceptance.

Обязательного исправления до screening не найдено. Отдельный LRU functional probe A,B,A,C,B нужен до интеграционного принятия; это не новый performance прогон.
