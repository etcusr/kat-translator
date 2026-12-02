# Подготовка E09: beam5 → 3/1 на текущем PyTorch/MPS Big

Статус: **source-only подготовка, E09 ещё не запускался**. Замеры E06 могут продолжаться; приведённые ниже команды выполняет root позже, в отдельном последовательном окне M1 Max после get_config с host_id=m1-max. Ни runtime generator, ни большие хеши, ни imports torch, ни inference в этой подготовке не выполнялись. Heldout/all content не открывался.

## Применимость по плану и измеренный gate

E09 применим как самостоятельный опыт с параметром генерации. В завершённом E05 участок run доминирует в тёплом запросе:

| Серия, только три пары без drift-блока | Запросы | run / full request | count / full request | prepare / full request |
|---|---:|---:|---:|---:|
| Research Big batch1 baseline к batch4 | 24 | 99,9407% | 0,05575% | 0,000735% |
| Research Big batch8 candidate к batch4 | 12 | 99,8368% | 0,15669% | 0,001496% |
| Production confirmation batch1 baseline | 108 | 99,9451% | 0,05206% | 0,000576% |
| Production confirmation batch8 candidate | 108 | 99,8579% | 0,13527% | 0,001443% |

Это отношения сумм измеренных компонент к сумме full request time. Исходные JSONL, их SHA и точные суммы сохранены в bottleneck-evidence.json. Прогрев, conditioning, validation и заключительный drift-блок не включены.

**run не равен decode-alone.** В него входят внутренняя токенизация worker/adapter, encoder, autoregressive generation и beam search, MPS synchronization, перенос/декодирование output IDs и небольшой цикл Python. Отдельная доля decoder не измерена. Gate обосновывает ограниченную проверку beam как параметра дорогой стадии; он не доказывает заранее выигрыш или допустимое качество.

Для E09 фиксируем batch1. Это исключает смешение с принятыми E05 batch8/2. Результат batch1 не подтверждает автоматически качество/скорость нового beam при batch8, всю Voice-цепочку или iOS/CT2. Если профиль станет финалистом, совместимость с принятой комбинацией и приложением проверяется отдельно.

## Что поддерживает helper

ct2_e09.py поддерживает текущий legacy OPUS Big через PyTorch MPS float16, residency2, без native library. Фактический selected Engine импортируется из shared/native/OpusGPU/opus_gpu.py; research TorchBatch использует его tokenizers/model_for/stopping и меняет только num_beams у model.generate. Scalar Engine.run в продукте по-прежнему фиксирует beam5; E09 не редактирует worker и не переключает настройки.

Фиксированы batch1, общий token budget960, input≤480/item, output≤512/item, EOS, do_sample=False. Проверяется реальная device/dtype модели. Три пары для каждого beam имеют отдельный baseline5, порядок A,B,B,A,A,B,+A; одинаковые seeds внутри пары и первого/заключительного контроля. Между beam3 и beam1 новый набор контролей, а не переиспользованное время E05.

Каждый процесс имеет две языковые warmup-реплики и conditioning полного корпуса. Новый процесс не означает очищенный файловый кеш. Полные outputs сохраняются; ошибки/лимиты не превращаются в успешный перевод. В strict analyzer стресс mtp-synthetic_long_ru отделён от ordinary. Source-only ревью не проверяло заново tokenizer counts; прежний PyTorch контроль E04b записал для этого стресс-входа385 токенов.

## Единственный найденный и исправленный gap

Первоначальный helper закреплял SHA worker, но не полный фактический Python/OpusPython runtime. Поэтому одинаковый runtime_artifact_sha256 сам по себе не доказывал неизменность PyTorch/Transformers.

Внесён E09-only gate --runtime-input-receipt. Shared helpers и product sources не изменялись. Для PyTorch receipt обязателен на всех трёх фазах; его SHA обязателен и в окончательном profile freeze.

Имеются:

- Dependencies/build/opus-gpu/runtime-files.json: существующий inventory19228 records. Названия dist-info записывают torch2.14.1, transformers4.57.6, tokenizers0.22.2, sentencepiece0.2.2, numpy2.4.6, safetensors0.8.0. Это чтение metadata, а не новая проверка текущих binaries.
- Dependencies/build/macos15/runtime-provenance.json: accepted Python3.11.17 archive SHA f58d38af4680fbf9f89c329e732b7cca1bd06ff7a93884798b27d541bee138f6. Полной прежней inventory установленного standalone Python tree не найдено.

Root-only generator фиксирует фактические существующие Python и OpusPython деревья, сверяет declared Opus inventory, выполняет actual import/version/module-path/MPS-capability probe без model loading/inference и сохраняет новый receipt. Он не переустанавливает, не копирует и не изменяет runtime; исключён только Finder .DS_Store. Исходники и native metrics/worker закрепляются SHA до/после. Symlinks за пределы двух выбранных runtime trees отклоняются, а изменение файла во время чтения — ошибка.

E09 проверяет actual inventory, версии, module paths и explicit environment **до и после каждой фазы**, вне измерений. Source pins до/после также сравниваются. Несовпадение блокирует принятие уже сохранённых измерений. Неудачные каталоги не перезаписываются. Дополнительный hashing/import probe — pre/postflight, не startup/translation benchmark.

## 0. Root preflight, только после освобождения M1

Команды выполняются из корня проекта. Переменные ниже — только пути этой команды; глобальные environment/settings не меняются.

~~~bash
E09_ROOT="$PWD"
E09_PYHOME="$E09_ROOT/Dependencies/build/macos15/StandalonePython/python"
E09_PYTHON="$E09_PYHOME/bin/python3.11"
E09_OPUS="$E09_ROOT/Dependencies/build/opus-gpu/OpusPython"

env PYTHONHOME="$E09_PYHOME" PYTHONPATH="$E09_OPUS" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$E09_PYTHON" -S -B \
  .build/translation-continuation-2026-12-01/e09-prep/freeze_runtime_inputs.py \
  --output-root .build/translation-continuation-2026-12-01/e09-runtime-freeze-r1
~~~

Проверить state.json status=completed, runtime-input-receipt.json и probe versions. Это первая новая полная фиксация installed Python tree, не ретроспективное доказательство E05. Если проверка не прошла, сохранить каталог/причину и исправить конкретный blocker; не объявлять текущие inputs проверенными и не запускать новую среду автоматически.

## 1. Screen38: обе фиксированные кандидатуры

~~~bash
env PYTHONHOME="$E09_PYHOME" PYTHONPATH="$E09_OPUS" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$E09_PYTHON" -S -B scripts/research/mac-index-runtime/ct2_e09.py \
  --output-root .build/translation-continuation-2026-12-01/e09-screen-r1 \
  --phase screen --backend pytorch \
  --runtime-label e05-current-pytorch-mps-fp16-residency2-batch1 \
  --runtime-input-receipt .build/translation-continuation-2026-12-01/e09-runtime-freeze-r1/runtime-input-receipt.json \
  --model model-store/research/opus-gpu-pinned \
  --manifest .build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json \
  --manifest-base "$E09_ROOT" \
  --device mps --compute float16 --residency 2 --candidate-beams 3 1 \
  --bottleneck-evidence .build/translation-continuation-2026-12-01/e09-prep/bottleneck-evidence.json \
  --bottleneck-reason "Completed E05 warm aggregate run dominates; isolate beam5 versus3/1 at batch1; decode-alone share is unknown"
~~~

Screen — исходные known30 (ordinary29 + отдельный stress1) и fresh8, итого38; основной ordinary timing/quality содержит37. SHA исходного screen и подготовленного corpus фиксируются в predeclared-plan. Для каждой кандидатуры:7 процессов,266 measured,280 warmup/conditioning (38 conditioning +2 warmup на процесс). Для обеих —14 процессов,532 measured,560 warmup/conditioning; функциональные проверки дополнительно. Это расписание, не отчёт о запуске.

После screen нужен A/B semantic review до раскрытия профиля/таймингов оценщику. Cohort-review JSON содержит labels и changed outputs; его нельзя выдавать за слепую оценку. Разделить known29, fresh8 и stress1; сохранить новые/общие ошибки и спорные оценки, стиль отдельно. Для выбора не достаточно числа byte changes.

## 2. Working80, только допущенный кандидат

Рабочий набор — known29 + fresh-screen8 + new-working43. Повторы не добавляют независимых примеров. После завершённого screen review root явно устанавливает E09_SELECTED_BEAM в3 или1. Это решение не выбирается скриптом. Если ни один вариант не проходит, завершить E09 отказом/отложением и не запускать working/heldout.

~~~bash
env PYTHONHOME="$E09_PYHOME" PYTHONPATH="$E09_OPUS" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$E09_PYTHON" -S -B scripts/research/mac-index-runtime/ct2_e09.py \
  --output-root .build/translation-continuation-2026-12-01/e09-working-r1 \
  --phase working --backend pytorch \
  --runtime-label e05-current-pytorch-mps-fp16-residency2-batch1 \
  --runtime-input-receipt .build/translation-continuation-2026-12-01/e09-runtime-freeze-r1/runtime-input-receipt.json \
  --model model-store/research/opus-gpu-pinned \
  --manifest .build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json \
  --manifest-base "$E09_ROOT" \
  --device mps --compute float16 --residency 2 --candidate-beams "$E09_SELECTED_BEAM" \
  --bottleneck-evidence .build/translation-continuation-2026-12-01/e09-prep/bottleneck-evidence.json \
  --bottleneck-reason "E05 aggregate run bottleneck; selected beam admitted by completed separate screen review"
~~~

Одна кандидатура:7 процессов,560 measured,574 warmup/conditioning;240 paired observations на вариант, но только80 уникальных ordinary cases. Сохранить отдельный review с источниками, severity и решением. Ориентир ускорения из плана — около10%+, без воспроизводимого ухудшения p95/первой фразы более5% сверх шума и без новой подтверждённой critical-регрессии. Drift>5% или разница в шуме не дают точного выигрыша. Оценка качества не подменяется ускорением/коротким ответом.

## 3. Явный finalist freeze, затем confirmation100

До открытия all.json/heldout root создаёт e09-final-profile.json после окончательного working review. Требуемые поля:

~~~json
{
  "frozen": true,
  "selected_beam": 3,
  "runtime_label": "e05-current-pytorch-mps-fp16-residency2-batch1",
  "runtime_artifact_sha256": "<SHA текущего shared/native/OpusGPU/opus_gpu.py>",
  "runtime_input_receipt_sha256": "<SHA проверенного runtime-input-receipt.json>",
  "model_manifest_sha256": "<SHA pytorch-model-pins.json>",
  "quality_freeze_sha256": "<SHA quality-corpus-v1/freeze.json>",
  "working_corpus_sha256": "d79d568a7625900e0071c297d46c900fb2a78f6beab567b10a21d5b63ccdcfe8",
  "decision_review": "<путь/идентификатор завершённого working semantic review>"
}
~~~

3 здесь — пример формата, не выбранный результат; selected_beam должен совпасть с явно одобренной переменной E09_SELECTED_BEAM. Дополнительно сохранить SHA review в decision record. Helper проверяет identity полей и непустую ссылку review, но не принимает смысловое решение за оценщика.

~~~bash
env PYTHONHOME="$E09_PYHOME" PYTHONPATH="$E09_OPUS" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$E09_PYTHON" -S -B scripts/research/mac-index-runtime/ct2_e09.py \
  --output-root .build/translation-continuation-2026-12-01/e09-confirmation-r1 \
  --phase confirmation --backend pytorch \
  --runtime-label e05-current-pytorch-mps-fp16-residency2-batch1 \
  --runtime-input-receipt .build/translation-continuation-2026-12-01/e09-runtime-freeze-r1/runtime-input-receipt.json \
  --model model-store/research/opus-gpu-pinned \
  --manifest .build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json \
  --manifest-base "$E09_ROOT" \
  --device mps --compute float16 --residency 2 --candidate-beams "$E09_SELECTED_BEAM" \
  --profile-freeze .build/translation-continuation-2026-12-01/e09-final-profile.json \
  --bottleneck-evidence .build/translation-continuation-2026-12-01/e09-prep/bottleneck-evidence.json \
  --bottleneck-reason "Explicit frozen finalist after working80; final confirmation includes previously held-out20"
~~~

Только эта ветка читает all.json:80 прежних +20 заранее отложенных,100 уникальных RU↔EN случаев,50 на направление. Helper требует одного кандидата и совпадения полного corpus SHA с frozen metadata. План одной кандидатуры —7 процессов,700 measured,714 warmup/conditioning,300 paired observations на вариант. Не подбирать профиль заново по heldout. Подтверждение проводить отдельно от отбора, с сохранёнными controls/drift и полной оценкой новых/изменённых ответов.

## Итоговая граница

Ни source preparation, ни CLI completion, ни profile freeze не меняют production beam/Auto/UI. После каждой фазы смотреть state.json, source/runtime pre/post checks, receipts, strict summary, raw outputs и semantic decision; сценарий может завершиться completed_with_blockers. Сам helper ничего не продвигает автоматически.

Перед реализацией улучшения остаются отдельные app, lifecycle, поддерживаемые UK/BE и применимые Text/OCR/Voice проверки. Source/CLI не заменяют physical-device acceptance. E05 performance нельзя прибавить к будущему E09 выигрышу.
