# E08 — source review и исправление worker origin, r2

## Исправление до измерений

Первая попытка `e08-prefix-profile` загружала `Dependencies/build/index-mlx/IndexPython/index_mlx.py`: старый bundled Engine из той же закреплённой среды, без `_prefix` и аргумента `partial`. Причина — порядок `sys.path=[runtime, worker_dir]`. Model load завершился, но `prepare_input` вызвал AttributeError до любого переводческого запроса. В r1 есть только metadata / loaded / failed; нет anchors, прогревов, измеряемых ответов или результата prefix gate.

Принятый E03 Bn использует `bench.Mlx`, который ставит `shared/native/IndexMLX` первым. E03 manifest закрепляет именно этот source worker. R2 восстанавливает такой же приоритет и до Engine init проверяет origin и SHA модулей `index_mlx` и `index_glossary`, а также точные сигнатуры `__init__`, `_prefix`, `count`, `run(..., partial=None)`, `close` и `translation_prefix`.

Production worker и runtime не менялись. В runtime есть старый одноимённый `index_mlx.py`, дубликата `index_glossary.py` нет. Прежний helper сохранён как `mlx_prefix_profile.r1.py`, SHA `b794a11d62e9cb1124b26756e9ef69dc807e5898b2e39802e42df3ad17980617`. Helper r2 frozen: `6050aafedc2ba557770c52e79ce44c380cb4181683b244019e75813a401c26cf`.

## Проверка без модели

`validate_r2.py` дал 11 PASS; подробности в `source-repair-r2.json`. Engine не создавался, MLX/Torch не импортировались. Проверены реальные source origins/API, отклонение legacy shadow до его импорта, отклонение неверного worker SHA, вызов настоящих `_prefix`/`count` на экземпляре без конструктора с CPU-токенизатором. Все полные IDs совпали с ранее закреплёнными: prefix/full 21/44, 21/76, 21/82, 48/89. R1 файлы и launch log до/после проверки совпадают.

## Протокол и границы

- В installed `BatchGenerator.insert_segments` последний токен выделяется в отдельный сегмент. Первый полный шаг обрабатывает prompt−1 (во всех этих коротких входах меньше 512), первый segmented — ровно 21/48 токенов. Генерации на первом шаге быть не должно.
- `next()` выполняется внутри `mx.stream(gen.stream)`; явный `synchronize(gen.stream)` завершает также async MTP priming. Default-stream fence недостаточен для этого утверждения.
- Boundary validation проверяет наличие backbone/head cache, pending hidden, UID, folded/expected offsets, отсутствие чужой истории и превышения окна. Это структурная проверка priming; точные значения tensor state не сравниваются, clone/restore не выполняется.
- В каждой паре сравниваются raw decoded text, output token IDs и emitted token IDs (включая EOS); полные входные IDs закреплены. Worker anchor содержит только конечный stripped text; он не доказывает равенство token IDs. Сохранённых данных достаточно для дополнительного пересчёта стабильности всех повторов.
- Цена prefix — fenced wall первого segmented prefill шага, отдельно от внутреннего prompt counter и first-token latency. Знаменатель — полный инструментированный full-запрос с тем же fence и диагностикой, включая count/run/close. Сравнение anchor с этим знаменателем диагностическое; единственный anchor на вход не образует отдельную парную серию.
- Prefix-step wall включает часть admission/cache bookkeeping/synchronization; это оценка бюджета компонента, а не формальная верхняя граница эффекта кеша. Сегментация меняет форму kernels и может изменить численный результат.
- Условие малой цены требует всех трёх парных долей <10%, общего и индивидуального drift ≤5%, неизменного контроля, допустимых thermal snapshots, MTP и priming/input/output проверок. Изменённый ответ требует отдельной семантической оценки.
- Thermal gate принимает значения <2 (nominal/fair) до/после запроса; непрерывного контроля thermal и sampled peak-memory здесь нет.
- Кеш не реализован. Не проверены clone/restore полного связанного состояния, точность ключа при смене текста/языка/глоссария, pressure/cancel lifecycle, p95, whole-app/Voice/iPhone. Решение относится только к четырём новым синтетическим карточкам и не переносится на длинные глоссарии.

## Новый запуск

Из корня проекта, только root на проверенном M1 Max:

```sh
env \
  PYTHONHOME="$PWD/Dependencies/build/macos15/StandalonePython/python" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 \
  HF_HUB_DISABLE_TELEMETRY=1 TOKENIZERS_PARALLELISM=false \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/mlx_prefix_profile.py \
  --model model-store/research/index9b-mlx-60fdfb \
  --runtime Dependencies/build/index-mlx/IndexPython \
  --metrics .build/mac-index-runtime/libmetrics.dylib \
  --manifest .build/translation-continuation-2026-12-01/e03/bn-input-verification.json \
  --output-dir .build/translation-continuation-2026-12-01/e08-prefix-profile-r2
```

R1 не перезаписывается. R2 уже запущен основной сессией; этот документ не является результатом измерений.
