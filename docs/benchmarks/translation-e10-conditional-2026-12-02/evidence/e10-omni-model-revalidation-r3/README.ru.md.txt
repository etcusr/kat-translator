# Omni minimal8 r2 — технический sidecar r3

Дата: 2 декабря 2026. Только Commander — M1 Max; host_id=m1-max проверен перед файловыми командами.

**Кандидат технического уточнения прошёл проверку сохранённых данных; независимый source review ещё требуется. Нового inference не было.** Исторический `e10-omni-minimal8-r2/run.json` остаётся `status=fail`; результат child остаётся exit0. Исходный отказ и все исходные файлы сохранены.

## Что исправлено

В Transformers 5.6 `GenerationConfig.__init__` сохраняет `num_beams`, `num_return_sequences`, `do_sample` как null, если они не переданы. Закреплённый `GenerationMixin._prepare_generation_config` сначала применяет model config, затем глобальные defaults к null, затем kwargs с высшим приоритетом. Глобальные defaults: 1 / 1 / false.

Исходный внешний r2 validator сравнивал **статический** config сразу с 1 / 1 / false и останавливался. На сохранённом report все три поля null. Точный официальный вызов `generate_one` не передаёт `num_beams`, `num_return_sequences` или отдельный `generation_config`; `do_sample=false` реально захвачен в каждом из восьми вызовов. Поэтому эффективный greedy режим выводится из закреплённого кода и фактического kwargs. **Эффективный runtime GenerationConfig непосредственно не захватывался.**

`generation_defaults.py` реализует только это толкование. Явный null в kwargs не подменяется default; приоритет kwargs сохраняется; boolean/int не смешиваются. `validate_saved.py` допускает только точные r2 SHA. Синтетические проверки missing/null относятся к чистой функции; произвольные изменённые report в sidecar не допускаются.

## Сохранение остальных критериев

`prepare_validation.py` извлёк из точного исходного runner пять функций: need, finite_number, contract, verify_report, verify_origins. В `checks_guard_only.py` заменён ровно один static guard. Diff — `guard-only.diff`. Все остальные тела функций идентичны; AST-проверка это подтверждает. Нет main исходного runner, subprocess или ML imports.

Сохранены version/origin checks, MPS/dtype/attention observations, точные fixture/task/repeat tuples, prompt/WAV provenance, nonempty output, token sequence/EOS/лимит256, все исходные captured kwargs, shape/device/dtype connector, timing/memory type/finite checks. `verify_origins`, до которого исторический r2 не дошёл из-за прежнего guard, теперь выполнен над тем же сохранённым import-origins.json.

`before.json == after.json`, identity и SHA исходных файлов проверены. Перед и после sidecar проверены те же малые входы. Новые model loads, веса или бинарники не читались/не хешировались, данные приложения не трогались.

## Происхождение

`source-evidence.json` содержит exact SHA, AST-extracted defaults, порядок merge, официальный вызов и сопоставление wheel RECORD для двух Transformers generation-файлов.

В историческом r2 захвачены пути импортированных generation modules; **два generation-файла отдельно до/после запуска не хешировались**. Их SHA/RECORD проверены сейчас. У official loader/audio_generation исторические SHA уже были в `before.model.files`; это отличие записано явно. Sidecar не делает новый source check прошлым измерением.

Основные исходные SHA:

| Вход | SHA256 |
|---|---|
| r2 run/failed | c0b0e72ef28cd1645a2f1a633c46db1ed3b58e78139578eb8c75a4db11b8d884 |
| r2 model/report | 52cd0bcfd1fcaad320be9f9b6c4f64e91189ca44ecb7f744336e6cff27930c28 |
| r2 import-origins | 8fe3ab90b58d1a688d13257c264874b3a544ff9e56989b96dc797a8eb714070b |
| historical runner | 57b2181207a6ce35461eb0acd1bda4be581f50914664a6ada87134dca0743a7e |
| frozen semantic review | e0c8923cfc1e8db82f51f67c89ae748af37ddec560aa8eb41aeb1657d1991ba5 |

## Проверки и результат

18 unittest tests прошли, без skips/failures/errors и без ML imports. Они включают missing/null/default/nondefault/kwargs priority и строгие типы, воспроизведение исходного static guard отказа, exact source diff, сохранённый настоящий r2 report/origins и 23 отрицательных мутации остальных report boundaries. Отдельно проверяется неправильный hash и подмена module origin.

Первый запуск самих тестов остановился из-за имени `cls.run`, которое перекрывало метод unittest.TestCase.run. Исходник `test_validation.initial.py`, traceback и `tests-attempt-r1.json` сохранены. Единственное исправление — переименование словаря в `saved_run`; критерии не менялись.

`candidate-validation.json`: `technical_pass_pending_independent_review`, 8 original calls / 2 unique synthetic audio, historical fail retained, new inference calls=0. Вложенное поле `unchanged_original_report_checks.quality_review` — неизменённая общая строка исходного validator; фактическое уже замороженное решение находится отдельно в `semantic_review`.

**Замороженный semantic gate не изменился: 4 ASR pass, 4 wrong-target translations на двух уникальных синтетических аудио×2.** Functional32, app-baseline, интеграция и распространение не допускаются. Причина instruction following не локализована; вывод относится к этому BF16/MPS/SDPA профилю, не ко всем Omni/CUDA. Нет данных микрофона, слышимого TTS, latency comparison, app memory или streaming acceptance.

## Независимое ревью и воспроизведение

Рецензенту читать `generation_defaults.py`, `validate_saved.py`, `checks_guard_only.py`, `guard-only.diff`, `extraction.json`, `test_validation.py`, `source-evidence.json`, `candidate-validation.json` и source manifest/freeze.

Для чистого повторения тестов без перезаписи отчёта, cwd этого каталога:

```sh
python3 -B -m unittest -v test_validation
```

Исходные однократные команды:

```sh
python3 -B prepare_validation.py
python3 -B test_validation.py
python3 -B validate_saved.py
```

Эти entrypoints сохраняют выходы эксклюзивно и повторно поверх существующих файлов не запускаются. Независимую проверку и вывод надо записать в соседний новый каталог; source freeze этого sidecar после передачи не изменять. Root завершает E10, живую документацию и локальный commit.
