# E09: покрытие ответов вне парной тройки

**PAIRED_OUTPUT_COVERAGE_SUPPORTED.** В screen и working не обнаружены дополнительные значения полного UTF-8 текста или пары «текст + generated token IDs» для того же case/variant, отсутствующие в трёх парных measured observations.

| Фаза | Процессы | Парные measured ответы | Заключительный A | Conditioning | Warmups | Успешные lifecycle | Ожидаемые пустые отмены | Всего API calls |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Screen, две серии | 14 | 456 | 76 | 532 | 28 | 42 | 14 | 1148 |
| Working, одна серия | 7 | 480 | 80 | 560 | 14 | 21 | 7 | 1162 |

Все 1248 ответов final control/conditioning сопоставлены с парными references того же корпуса, входа и варианта. Дополнительных текстовых значений: **0**. Дополнительных coupled text/token values: **0**. Поэтому расширять blind packets этих corpus cases из-за final control/conditioning не требуется.

Остальные 105 успешных warmup/lifecycle observations используют самостоятельные synthetic inputs вне corpus. Их полные inputs/outputs/IDs сохранены в `unmatched_records` addendum и исходных JSONL; они не названы дополнительными вариантами тех же 38/80 quality cases. Всего прочитано 2289 успешных полных ответов и отдельно проверены 21 ожидаемые отмены с пустым публичным output. Самостоятельные warmup/lifecycle тексты не становятся новыми corpus quality cases.

Проверка читает только завершённые серии; SHA raw JSONL совпали с process receipts и исходным арифметическим аудитом. Новые runtime/model imports, inference, builds и live model/runtime hashing отсутствуют. Исходные результаты и frozen `audit_e09.py` не менялись.

Артефакты:

- `screen-working-output-coverage-r1.json`: полный coverage, источники и дополнительные synthetic outputs, без timing metrics.
- `coverage_addendum.py`: отдельный stdlib анализатор.
- `screen-r1-independent.json`, `working-r1-independent.json`: самостоятельный пересчёт арифметики/целостности. Числа working не раскрываются до обоих blind freezes.
- `scalar-production-bridge-plan.ru.md` и `scalar-production-bridge-source.json`: отдельный условный source-only план, без решения об интеграции.

«Самостоятельный пересчёт» означает новый анализ сохранённых raw/receipt данных. Автор также участвовал в подготовке исследовательского harness; это не внешний аудит и не слепая семантическая оценка. Равенство строк/IDs подтверждает покрытие, а не качество перевода или принятие профиля.
