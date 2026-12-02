# NativeLong: подготовка слепого документного пакета

Статус: **код подготовлен и проверен на синтетических структурах; actual extraction ещё не выполнен**. Кандидатские raw outputs, smoke answers и timing не читались автором masker. Bn ранее разобран этим автором; он не будет выдавать подготовку пакета за независимый слепой semantic review.

Активные входы: document-r2 plan `319eaa2e…`, bridge-r2 manifest `ddee55d7…`, Bn raw `cb7008df…`. Root предоставил final candidate raw SHA `1dbe2d54…` после actual outer exit0; этот SHA добавлен до первого чтения ответов. Старые r1 export failure и r2 preparation interruption сохранены. Корпус, порядок, controls, модель, sampler и budgets r1/r2 по небольшим plan JSON совпадают.

## Пакет и ограничения

Один stdlib-only `blind_documents.py` сохраняет весь корпус: known3 и fresh4 отдельно, 57 полных исходных blocks, 14 Bn и 14 candidate occurrences. Bn — полный итог actual Swift planner; candidate — полный `output` document row. Пробелы, переносы, пустые и частичные ответы не переписываются. Dedup возможен только для совпадающих UTF-8 bytes внутри одного случая. Независимый заранее закреплённый private HMAC перемешивает labels каждого случая: A/B при двух уникальных ответах, C/D сохраняются при нестабильных повторах. Никакого выбора лучшего повтора.

Public `known3.json`, `fresh4.json`, `coverage.json` и `packet-manifest.json` содержат полные source/answers и hashes. В них нет model/profile origins, частот повторов, code/status, latency или исходных run IDs. Все 28 origins с полными raw rows, их line SHA и file pins сохраняются в private mapping; полный control/native trace и технический audit — отдельно. Controls, fragment attempts и smoke не становятся дополнительными независимыми документами.

Fresh4 означает новые случаи при исходной фиксации E10, а не вновь невиденные после Bn review. Оценщики фиксируют знакомство с прежними Bn/корпусом; корректное название — model-assisted identity-masked comparison. Маскер не оценивает качество или скорость.

## Отказ до публикации

До создания public output каталогов проверяются exact source/plan/corpus pins, оба successful outer receipts и завершённые JSONL, точный порядок 7×2, все full sources, source coverage и native/Swift trace Bn, равенство ссылки candidate→Bn. Incomplete и budget-rejected ответы не выбрасываются: их status totals проверяются, а полный ответ (включая пустой) передаётся на review.

Кандидатские model SHA/native library/profile проверяются по связанным actual producer/build/smoke receipts. Маскер не читает веса, токенизатор, runtime tree или dylib. Все входы ограничены по размеру и повторно сверяются перед публикацией. Ничего из inference helpers не импортируется. Frozen key никогда не печатается.

Source `6381a3c1…` имеет 12 synthetic-only PASS, включая missing/duplicate/failed completion rejection, exact whitespace/empty dedup и отсутствие origin/status/timing в public answer schema. Ранний source/checks до добавления final raw pin оставлены отдельно. Это не execution PASS actual extractor.

## Точная команда после source review и root PACKETS GO

Выполнять на M1 Max из корня проекта, сохранить stdout/stderr и operation receipt в новом собственном каталоге:

~~~sh
/usr/bin/python3 -S -B \
  .build/translation-continuation-2026-12-01/e10-nativelong-blinding-prep-r1/blind_documents.py \
  --execute-after-completion \
  --candidate-operation-receipt .build/translation-continuation-2026-12-01/e10-nativelong-screen-operation-r2/receipt.json \
  --output .build/translation-continuation-2026-12-01/e10-nativelong-blind-r1
~~~

Не открывать private mapping/audit/key оценщикам до фиксации обоих semantic reviews. Частично неудачный output каталог сохраняется; повтор не перезаписывает историю. Исходные r1/r2 raw, модели, plan, настройки и product source остаются неизменными.
