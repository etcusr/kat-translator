# Omni model runner r2: исправление wrapper argv

Статус: узкое исправление исходников и **9/9 чистых argv checks** на том же standalone Python3.11.17 с `-S -B`. Child main, immutable smoke, ML-модули, модели и аудиофайлы в этой подготовке не запускались. Runtime minimal8 повторно ещё не выполнен.

## Причина фактического r1 failure

Первый actual minimal8-r1 завершился до вызова `runpy.run_path` и до ML import: child44547, exit1,0.04646s. Exact run.json SHAe7d9e794430bf89a3bf6b73921aeac2926b27f36b7e902d59c86118a7bff9a17 сохранён по прежнему пути. Wrapper передал правильный `helper SHA origins -- helper_args`. `argparse.REMAINDER` удалил `--`; прежний post-parse guard получил первым `--environment` и детерминированно отклонил корректный argv. Это ошибка исследовательского launcher, не результат совместимости или качества Omni.

R2 проверяет единственный разделитель в исходном argv после ровно трёх wrapper positional, разбирает только эти три значения и передаёт неизменённый остаток helper. Отсутствующий, смещённый и повторный разделитель отклоняются. Требование `--execute` и запрет `--ops-only` сохранены.

## Точная граница изменения

- `child_origins.py`: новый чистый `parse_invocation`; остальная проверка helper SHA, fresh output, вызов неизменного helper и сбор actual origins в finally сохранены byte-identical.
- `run_model.py`: только новый собственный путь r2 и новый CHILD_SHA. Функции policy/snapshot/predecessor/report/origins/deadline/cleanup неизменны.
- Templates: только runner/child paths+SHA и future actual minimal8-r2 ссылки. По-прежнему `created=null`, `compute_reserved=false`, placeholders и никакого автоматического допуска.
- Profile, sampler, official revision,37 download inputs,8 fixtures, runtime environment, immutable smoke5ba627… и ops guard0fa456… не менялись.

R1 исходники, raw failure и предыдущие source-review receipts сохранены. Предыдущее source-only ревью не выявило ошибку argparse; оно не было runtime PASS. Здесь добавлен воспроизводящий конкретный дефект тест, а не ослаблен guard.

## Проверки

`argv_tests.py` загружает закреплённый command-only fixture из actual r1 run, воспроизводит прежнее удаление разделителя, затем исполняет только извлечённую через AST чистую функцию `parse_invocation`. Child/module main и native helper не исполняются. Проверены exact failed minimal8 argv, вариант functional32, отсутствие/смещение/дублирование separator, недостающие wrapper positional, пустой tail, отсутствие execute и ops-only. Все9PASS; `ml_modules_imported=[]`. Полный результат — `argv-tests-result.json`.

## Следующий actual запуск — только root

Создать новый отдельный admission из `admission.minimal8.template.json` с актуальными временем, reservation и теми же завершёнными input pins. R1 output не использовать повторно.

```sh
/usr/bin/python3 -S -B .build/translation-continuation-2026-12-01/e10-omni-model-runner-r2/run_model.py \
  --phase minimal8 \
  --admission .build/translation-continuation-2026-12-01/e10-omni-minimal8-admission-r2.json \
  --out .build/translation-continuation-2026-12-01/e10-omni-minimal8-r2 \
  --execute
```

Runner SHA57b2181207a6ce35461eb0acd1bda4be581f50914664a6ada87134dca0743a7e. Child SHAacd7f95dd864aab13406c6331f6a5f1a33f812256b7c49ea0c5df0a367d5bd83.

Все прежние правила сохраняются: actual8 technical+semantic review передfunctional32; полный EOS/IDs/text/actual origins; только synthetic file audio, без microphone/playback/app/speed claims; deadline900/2700s для собственного child плюс bounded cleanup, pre/post отдельно. Новые8 fixtures все короткие по наблюдению root; проверка длиннее8s этим не заявляется. Полная исходная методика остаётся в frozen r1 README SHA9ca731c61f07e4af1ffcf99ff77f499aac3cea2072e9a434e51c11a119968390.
