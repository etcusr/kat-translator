# E06 — отдельный пересчёт завершённых raw-результатов

Самостоятельный пересчёт исходных JSONL и receipts выполнен без загрузки runtime, inference, сборок и хеширования содержимого весов. Автор также подготовил часть harness: это не независимая слепая quality-панель.

## Результат

- Pilot: 12/12 фактических загрузок; loading-prepare 37.195% полного request time; gate пройден.
- Три пары полного времени: -38.615%, -37.097%, -37.786%; общий drift -1.075%.
- Per-case drift e06-en-es-two равен −5.276%; точный выигрыш на этом отдельном turn не заявляется. Общая контрольная серия остаётся в пределах 5%.
- В трёх парных блоках 120/120 запросов. Nearest-rank p50/p95: 159.973/200.180 → 92.974/137.365 мс.
- Все 292 measured +48 warm/conditioning записи завершены; 8 процессов exit0, skips0, thermal0. Lifecycle24/24 и отдельный pool27/27 PASS.
- Residency1 делает 40 measured loads/block; residency2 — 0 и 40 cache hits/block, два живых контекста.
- Полные paired inputs/token counts/outputs совпадают; SHA raw, расписаний и текущих небольших runtime/source artifacts сверены.

## Память и границы

| Метрика sampled process peak | Residency1 | Residency2 |
|---|---:|---:|
| Footprint | 456.298 MiB | 635.767 MiB |
| RSS | 471.156 MiB | 650.531 MiB |
| Metal counter | 0.0625 MiB | 0.0625 MiB |

Footprint растёт на 179.469 MiB. Метрики раздельны, не складываются; sampling может пропустить короткие пики. Это процесс native harness, не hosted app и не ASR+MT+TTS.
First-complete-batch p50/p95: 159.941/200.148 → 92.938/137.328 мс. first_token_seconds везде null; это не first-token/Voice/TTS.

## Качество и решение

Четыре фиксированных turn, все полные ответы побайтно равны при обеих ёмкостях. Повторы не добавляют quality examples. Root обнаружил общую существенную ошибку времени: e06-en-es-two, at ten past nine → a las diez y nueve вместо a las nueve y diez. Ошибка сохранена и не является регрессией кеша.
Отдельный pool probe подтверждает A,B,A,C,B с вытеснением B, затем A, максимумом двух контекстов, pre-cancel/recovery обоих handles и явным unload/reload. Active decode, OS delivery memory pressure и app lifecycle этим не подтверждены.
Допуск — candidate implementation и свежее подтверждение фактического Swift capacity1/2. Product acceptance остаётся открытой.
