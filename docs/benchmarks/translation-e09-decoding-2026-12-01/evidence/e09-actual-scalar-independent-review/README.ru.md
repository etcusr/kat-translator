# E09: независимый пересчёт actual scalar серии

[English](README.md)

**RAW_INTEGRITY_SUPPORTED.** Семь последовательных actual `Engine.run` процессов завершились с exit0. Исходная серия не изменялась. Самостоятельный stdlib пересчёт подтвердил арифметику, входы, полные ответы, scope и pre/post receipts; автор также писал адаптер, поэтому это не независимое авторство реализации и не новый blind quality review.

## Время полного запроса

| Pair | Baseline total, s | Candidate total, s | Change |
|---|---:|---:|---:|
| 1 | 30.461072 | 27.564913 | -9.507736% |
| 2 | 30.331973 | 27.619398 | -8.942958% |
| 3 | 31.428778 | 27.494757 | -12.517257% |

Дрейф первого/последнего контроля: **-0.395236%**. Три пары содержат по300 наблюдений на вариант: суммарно **92.221823 → 82.679068с**, изменение **-10.347610%**. P50 **222.339708 → 203.924041мс**; p95 **817.947292 → 646.189000мс**. Квантили nearest-rank; p50 при чётном n не усредняется.

Дрейф ниже5%, thermal=0; точные описательные значения этого опыта допустимы. Строгий критерий «все три пары ≤−10%» — **false**; pooled≤−10% — **true**. Вывод «около10%» и дальнейший app gate принимает root. Это не новое сравнение ready batch8 и не основание перемножать staged gains.

Таймер охватывает count, prepare и complete actual run. First completed scalar p95 **817.941667 → 646.182625мс** почти совпадает с окончанием запроса; это **не first token, streaming или TTS**.

## Полнота и ответы

700measured +700conditioning +14warmup +28lifecycle = **1442harness requests**, из них1435code0 и7ожидаемых пустых pre-prepare отмен;0skip. Семь свежих PID,21lifecycle records; unload/reload содержит по два вызова. Внутренние count calls не прибавляются к переводам. Все1400корпусных ответов и token counts точно совпадают со своим frozen functional/research профилем. Те же23baseline/candidate changed inputs уже рассмотрены ранее; новых ответов в conditioning/final control или нестабильности внутри варианта нет. Timing raw token IDs не снимает; они отдельно доказаны pinned functional bridge.

| Cohort | Unique inputs | Paired n/variant | Pooled change | Control drift |
|---|---:|---:|---:|---:|
| known | 29 | 87 | -10.777242% | -0.590382% |
| fresh-screen | 8 | 24 | -12.352109% | -0.163225% |
| new-working | 43 | 129 | -9.278615% | 0.052656% |
| heldout | 20 | 60 | -10.276828% | -1.182611% |

Это прежние100inputs, включая20ранее раскрытых heldout; новых quality examples здесь нет. Cohort p95 для known87/fresh24/heldout60 наблюдений остаётся предварительным. Новые языковые оценки не выставлялись.

## Память и lifecycle

| Metric | Baseline, MiB | Candidate, MiB | Change |
|---|---:|---:|---:|
| footprint | 1465.376350 | 1471.860748 | 0.442507% |
| resident | 561.328125 | 559.812500 | -0.270007% |
| resident_process_peak | 570.843750 | 567.312500 | -0.618602% |
| metal_allocated | 1075.765625 | 1083.765625 | 0.743656% |

Значения — максимум sampled per-request peak только по трём paired measured blocks в отдельном Python процессе. Поля не суммируются; resident_process_peak — lifetime high-water, а не sampled current RSS. Интервал sampling100ms. Whole-app/Voice память этим не измерена. После close Metal=3801088B во всех блоках, однако footprint остаётся примерно1.48–1.50GB; полный возврат RAM не заявляется. Все after-close snapshots сохранены в audit.

Actual before/after receipts подтверждают одинаковые18model fingerprints и runtime23303files/818822520B, Python3.11.17/Torch2.14.1/MPS. Их времена находятся вне timed процессов. Аудитор проверил малые receipts/source/raw SHA; модели/runtime повторно не хешировал и не импортировал.

## Артефакты и границы

[Полный аудит](audit-r1.json), [полные1442ответа без сокращений](full-responses.jsonl), [код пересчёта](audit_actual_scalar.py). Семь original raw JSONL закреплены bytes/SHA и сохранены в исходной серии; derived ledger их не заменяет. В revisions сохранён первый запуск аудитора с коллизией имён полей при сборке summary; исправление касалось только собственного audit кода, не эксперимента и не измерений.

Нужны отдельные actual app resource/profile/wire/segmentation/cancellation gates. UK/BE остаютсяscalar5, ready остаётсяbeam5; эти timing100 проверяют толькоRUEN scalar3. ASR/TTS, все Mac build profiles, iOS/physical device/Store admission сюда не входят.
