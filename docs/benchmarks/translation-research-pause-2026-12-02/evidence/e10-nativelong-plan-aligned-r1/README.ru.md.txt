# NativeLong: допуск по согласованному плану, отдельная версия r1

## Решение и границы

NativeLong **применим к E10**: у Kat есть документные Text/OCR-сценарии, а закреплённый официальный document client содержит 12 направлений, включая RU→EN и EN→RU; имеются отдельные официальные шаблоны обеих этих пар. Это подтверждает заявленную поддержку, не качество длинного RU↔EN-перевода. Основание сохранено в [eligibility.json](eligibility.json) с точными копиями плана, E05-отчёта и первичных источников.

Действующий план требует «нужен длинный документ и подтверждена поддержка конкретного направления». Требование обязательной существенной ошибки Bn было добавлено подготовкой: прежний README и guards downloader/document helper отвергали пустой `remaining_material_defects`. Оно не следует согласованному плану. **Отсутствие существенных ошибок Bn не запрещает ограниченный NativeLong screen.**

Свежие завершённые Bn-измерения и разбор полных ответов остаются обязательным контролем сравнения. Качество Bn фиксируется честно, включая пустой список дефектов. Шаблон [admission-template.json](admission-template.json) пока не разрешает запуск: флаги false, решение PENDING, actual Bn results/review ещё отсутствуют. Root создаёт отдельный `admission-r1.json` после выполнения контроля.

## Что изменено

Только копии в этом новом каталоге. В `nativelong_download.py` и `nativelong_document.py` admission schema v2 проверяет документную потребность, обе официальные пары и закреплённые evidence inputs. Поле дефектов должно быть списком; пустой список допустим. Требования завершённого Bn result, его SHA, plan и review сохранены. [Полный узкий diff](admission-v2.patch).

Для однозначных локальных импортов рядом сохранены побайтно одинаковые `nativelong_profile.py`, `nativelong_prepare.py`, `nativelong_runtime.py` и `opus_bench.py`. Глубина нового каталога сохраняет вычисление repo ROOT. Plan закрепляет именно эти compatible copies; download helper также включён в его helper pins. Старые helpers, bridge, plans и receipts не менялись.

Новый [document-r1/plan.json](document-r1/plan.json) сохраняет все научные входы прежнего document-r3: Bn plan, корпус, порядок/повторы, controls, weights/revision, tokenizer/template/EOS, native bridge, runtime, sampler, MTP и бюджеты. Меняются адреса совместимых helper copies и новый output-каталог. Прежняя cancellation amendment сохранена целиком. AST вне admission и поясняющей docstring document helper совпадает; native/profile/metrics/prepare copies совпадают побайтно. Эти проверки не являются компиляцией или native smoke.

## Последовательность root после E09 и Hy30

Все команды ниже даны относительно `<REPO>`. Они **не выполнялись этой подготовкой**. Только M1 Max и отдельное последовательное окно; одновременно не запускать сборки, Simulator или другие GPU-задачи.

### 1. Свежий Bn document baseline

14 небольших текущих planner/context source pins совпали с существующим plan. Python/runtime/weights здесь повторно не хешировались. Используется подготовленный настоящий Swift planner и прежние known/fresh входы: 7 документов × 2 прохода, известные и новые случаи учитываются отдельно.

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-poste05-r2/build-planner.py

env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-context-terms/document_gate.py run \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-poste05-r2/plan.json
```

Разобрать полные Bn outputs, сохранить frozen review. В новой копии admission template заполнить реальные absolute path/bytes/SHA для results и review, записать реальные defect observations, затем явно установить `decision=run_limited_screen`, `allow_weights=true`, `allow_inference=true`. `eligibility`, `bn_plan` и `candidate_plan` уже закреплены. Пустой список дефектов остаётся пустым; не подменять его описанием потребности в документах.

### 2. Закреплённые веса и существующий native bridge

```sh
python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/nativelong_download.py \
  --admission .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/admission-r1.json \
  --model-directory model-store/research/nativelong9b-6a495efa \
  --receipt .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/download-r1.json \
  --execute

python3 -B .build/translation-continuation-2026-12-01/e10-nativelong-prep/bridge-r1/build.py
```

Official Q4_K_M: `Index-Nailong-9B.Q4_K_M.gguf`, revision `6a495efa273b70f41ac94ce649b1bdb2465dc520`, 5 629 108 800 bytes, SHA `8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7`. Downloader проверяет уже существующий exact file, сохраняет ошибочный partial и ничего не перезаписывает. Native bridge использует сохранённый d812, **не** E07 candidate 1.1.

Отдельный metadata probe не нужен в обязательной цепочке: smoke сам проверяет полный SHA и bounded GGUF metadata до загрузки native Engine. Для конкретной диагностики доступен прежний `nativelong_profile.py probe`; его дополнительный полный hash не запускать без причины.

### 3. Native smoke, затем ограниченный screen

```sh
env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/nativelong_document.py smoke \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/document-r1/plan.json \
  --admission .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/admission-r1.json

env \
  PYTHONHOME=<REPO>/Dependencies/build/macos15/StandalonePython/python \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 PYTHONPATH= \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/nativelong_document.py run \
  --plan .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/document-r1/plan.json \
  --admission .build/translation-continuation-2026-12-01/e10-nativelong-plan-aligned-r1/admission-r1.json
```

`run` требует успешный exact-library smoke в **новом** output-каталоге. Все outputs создаются эксклюзивно; исправление после неуспешной попытки требует нового successor, не удаления прежних результатов. Текущий профиль: total 8192, prompt≤4096, output≤4096, MTP0, greedy, official stop IDs. Он не подтверждает 256K. Существующие 7 prompt counts 487–1114 показывают лишь размер ограниченного document screen; новые модельные результаты отсутствуют.

## Отмена и ограничения доказательства

Сохранён строгий cancellation predicate: начальный partial пуст; причина `observed_partial`; watchdog не сработал; первый partial наблюдался не позже cancel request; smoke дополнительно требует native code2. Watchdog или поздний partial не дают PASS. Если генерация успела закончиться до cancel и вернула code0, phase check не пройден; это сначала оценивается как достаточность fixture, не автоматически как дефект модели.

Поллинг partial не доказывает прерывание внутри Metal kernel. После cancel проверяются короткий следующий запрос и exact output после fresh reload; это не полный same-long-input replay набор E07. Load cancellation не поддерживается. Если активный native call не возвращается за 30 секунд после cancel, handle помечается unresponsive и не освобождается конкурентно; изолированный процесс требует внешнего завершения/супервизора.

Actual GGUF/template/native EOG/ABI совместимость ещё предстоит проверить. Первая строка official prompt называет исходник романом; её не исправляли для технических документов. Bn MLX/MTP2/chunks и NativeLong llama/MTP0/whole-input различаются несколькими факторами, поэтому это сравнение готовых конфигураций. Малый непарный screen не даёт точного относительного ускорения; для такого вывода нужны отдельные три пары и свежий контроль. OCR здесь — replay текста блоков, не распознавание изображения. Память процесса не равна памяти приложения.

Автопринятия нет. Перспективный кандидат потребует самостоятельного подтверждения качества, корректно отложенных случаев и применимых app/E11-проверок. Новые Hy30 heldout-тексты не открывались и здесь не используются.
