# E04a — CT2 CPU 4.6.0 против 4.9.1

[English](README.md) | **Русский**

Дата: 1 декабря 2026 года. Испытательный хост: Apple M1 Max, 64 ГиБ, host_id=m1-max.

## Решение

**Сохранить production CT2 CPU 4.6.0.** CT2 4.9.1 не достиг заранее установленного порога улучшения времени запроса 10%. Кандидат 4.9.1 остаётся изолированным runtime для исследования MPS в E04b. Production runtime, веса и маршруты приложения на этом этапе не менялись.

Совместимость на проверенном известном корпусе подтверждена: полные ответы побайтово совпадают во всех парных сравнениях и начальном/конечном контроле. Это не результат на новых независимых примерах и не доказательство общего улучшения перевода.

## Закреплённые условия

- CT2 4.6.0: 617405f4b050e994e829d527da6caa0e0030afe7.
- CT2 4.9.1: 88e735ac42a2a97c7c10daec4e7ce9db49edf562.
- SentencePiece 0.2.1: 31646a467d2051eb904e0b45de3a73e91fe1c1e3.
- Те же существующие INT8-пакеты OPUS Big и четырёх направлений; 32 артефакта повторно сверены по размеру/SHA-256, преобразования весов не выполнялись.
- CPU int8_float32, beam5, threads4, без sampling; лимиты 480 входных и 512 выходных токенов.
- Свежая сборка baseline тем же compiler/SDK, что и candidate; существующий production bridge сохранён. Источники и разрешённые cancellation/deployment patches закреплены отдельно.
- По одному прогреву каждого направления; три пары блоков B1/C1, C2/B2, B3/C3, затем повтор B1 с тем же seed. Порядок внутри каждой пары совпадает.
- Основная метрика request_seconds включает token count, prepare/загрузку направления и полный перевод. Диагностические trace wrapper не участвуют во временных сериях.

## Парные результаты

Δ = 100 × (время кандидата / время baseline − 1). Отрицательное значение означает меньшее наблюдаемое время.

| Сценарий | Обычных случаев в блоке | Пара 1 | Пара 2 | Пара 3 | Дрейф контроля |
|---|---:|---:|---:|---:|---:|
| Legacy Big RU↔EN | 29 | −3,339% | −5,882% | +2,019% | +7,765% |
| Направленные EN↔ES и RU↔DE | 8 | −1,898% | −2,981% | −1,547% | −0,738% |

Для Legacy Big дрейф превышает допустимые 5%, поэтому **точный выигрыш скорости не установлен**. Порог 10% не достигнут и по наблюдаемым парам; одна пара оказалась медленнее. Направленная серия проходит порог дрейфа, но улучшения 1,55–2,98% недостаточно для принятия обновления.

Отдельный длинный stress-пример Legacy Big: −1,276%, −11,641%, +7,281%. Он не включён в основную группу 29 случаев; его повторы не являются отдельной независимой качественной выборкой.

Изменённых ответов нет: 30/30 совпадений, включая stress, в каждой из трёх Big-пар и 8/8 в каждой directional-паре. Все 266 измеренных запросов завершились code0; thermal state во всех measured/warmup записях — 0. Все 28 внутриблочных functional checks прошли.


Общий ответ на stress неполон: обе версии возвращают семь повторов «Ten books are on the library table.» для двенадцати исходных четырёхфразных блоков. Это общий дефект полноты, а не новая регрессия 4.9.1; побайтовое совпадение не доказывает смысловую правильность.

## Lifecycle и iOS

Отдельные проверки native ABI дали **27/27 PASS для каждой версии, всего 54/54**: отмена до/во время подготовки, cross-thread cancellation, восстановление, смена направления и возврат, лимиты входа/выхода, 12 повторов, выгрузка/повторная загрузка.

Trace wrapper ограничивает область ровно вызовом replica->translate. В обеих версиях отмена на третьем шаге дала code2, ровно 3 decoder steps, пустой ответ и закрытый scope; следующий полный запрос дал прежний ответ (93 шага). Cross-thread raw call завершился после отмены за 22,036 мс baseline и 21,306 мс candidate. Это диагностические наблюдения вне timed-серии; model load остаётся кооперативно отменяемым на границах вызова.

Generic iOS arm64 runtime 4.9.1 с deployment target 18.0 скомпилирован: configure/build exit0. Это неподписанная сборка runtime; приложение и физический iPhone этим не проверены.

## Границы и свидетельства

Все исходные данные сохранены в .build/translation-continuation-2026-12-01/e04a-cpu/: predeclared-plan.json, source/runtime/model pins, два schedule, полные JSONL, receipts, summaries, lifecycle JSONL и логи сборок. decision.json содержит извлечение и SHA-256 основных свидетельств.

Sampled process footprint не равен пику приложения с ASR/MT/TTS. App UI, OS memory pressure, физический iPhone, signing, production installation и публикация в E04a не выполнялись. Следующий независимый шаг — E04b MPS; CPU-контроль остаётся 4.6.0.

## Опубликованные материалы

- [Decision](decision.json), [reproduction](REPRODUCE.md), [evidence index](evidence-index.json).
- [Legacy Big summary](evidence/legacy-big-summary.json), [directions summary](evidence/directions-summary.json).
- [Runtime pins](evidence/runtime-pins.json), [model pins](evidence/model-pins.json), [predeclared plan](evidence/predeclared-plan.json).
- [Baseline lifecycle](evidence/lifecycle-baseline.jsonl), [candidate lifecycle](evidence/lifecycle-candidate.jsonl), [build and execution state](evidence/state.json).
