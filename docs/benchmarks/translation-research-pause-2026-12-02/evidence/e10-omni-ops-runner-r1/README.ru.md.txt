# Omni ops-only runner r1

**Подготовлено к будущему запуску root; исполнение не проводилось.** Runner является отдельной обвязкой неизменного `omni_audio_smoke.py`. Окружение с receipt `e05be52…` переиспользуется; установок, загрузки весов или модели нет.

Файлы: [run_ops.py](run_ops.py), [шаблон admission](admission.template.json), [статическая проверка](source-checks.json). Исходный review находится в `../e10-omni-ops-review-r1/`.

## Новый допуск

Root создаёт **отдельный** `.build/translation-continuation-2026-12-01/e10-omni-ops-admission-r1.json` из шаблона, добавляет фактический ISO8601 `created` с timezone, текущую причину и `compute_reserved=true` только после освобождения M1. Допуск действует не более часа. Шаблон с `compute_reserved=false` не проходит gate.

Точные flags: compatibility=true; environment setup, weights, inference, product integration и redistribution=false. Дополнительные `allow_*` поля запрещены. Сохраняются прежние scope/evidence локального исследования. Admission закрепляет runner SHA, прежний helper, receipt окружения и scope decision. Допуск старой установки не подходит.

## Будущий CLI

Из `<REPO>`:

~~~sh
/usr/bin/python3 -S -B .build/translation-continuation-2026-12-01/e10-omni-ops-runner-r1/run_ops.py \
  --admission .build/translation-continuation-2026-12-01/e10-omni-ops-admission-r1.json \
  --out .build/translation-continuation-2026-12-01/e10-omni-ops-run-r1 \
  --timeout-seconds 180 --execute
~~~

Без `--execute` печатается план; даже этот режим здесь не запускался. Новый output должен быть прямым потомком continuation, называться `e10-omni-ops-*` и не существовать. Отдельный helper output — `ops/`; поэтому свежесть исходного helper сохранена.

Child всегда получает explicit standalone3.11 `-S -B` и фиксированный helper с `--ops-only --execute`. Аргументов модели/аудио у runner нет. Child env полностью задан явным списком, родительские `PYTHON*`, `DYLD*`, MPS overrides или секреты не наследуются. HF offline, CPU fallback выключен, bytecode выключен, caches/TMP находятся в новом output.

Deadline относится к child: 180 секунд по умолчанию, допустимо15–300; затем TERM и, при необходимости, KILL собственного process group с grace до10 секунд. Чужие процессы не затрагиваются. Это research process timeout, не тест product cancellation. Pre/post небольших source/metadata находятся за пределами child deadline.

## Guards и результат

Перед запуском проверяются новый допуск, Darwin arm64/hostname <HOSTNAME> и реальная строка CPU Apple M1 Max; tool-level `get_config` и отсутствие конкурирующей работы остаются обязанностью root.

Runner сверяет immutable source-pins inventory, helper, environment receipt/plan, Torch/Transformers init, установленный GDN source, все readonly symlink targets и закреплённые METADATA/RECORD существующих distributions. Чтение каждого файла ограничено8MiB, обхода моделей или runtime binary tree нет. Сам Python executable повторно проверяется исходным helper по content SHA до ML import; runner сохраняет его metadata до/после. Это не заявление о полном повторном хешировании библиотек окружения.

Успех требует фактического child exit0 и exact отчёта: ops-only/pass, matching admission/environment SHA,58 ожидаемых versions, actual origins, MPS built/available, ровно3 строки в заданном порядке с MPS/finite и FP32/BF16; GDN state FP32. После child все закреплённые источники/ссылки/site top-level entries и executable metadata должны совпасть. Любое несовпадение оставляет failed, даже если внутренний helper написал pass.

Сохраняются `run.json`, `before.json`, `after.json`, exact admission copy, stdout/stderr, полный `ops/report.json`, выходной статус и `completed.json` либо `failed.json`. Ничего не перезаписывается и автоматически не перезапускается.

Успешный runner означает только совместимость трёх primitive групп. Весам требуется отдельный допуск, связанный с outer completed receipt и inner `ops/report.json`; модельные8/32, семантика, полный baseline и E11 остаются следующими условными gates.

## Выполненная проверка

AST-only parse PASS; wrapper не импортирован и не исполнен. Torch/Transformers не импортировались, GPU/model/sysctl branch не запускались, installation/frozen source не менялись. Узкое [peer source review](../e11-execution-review-r1/omni-ops-source-review.json) завершено: конкретных false PASS/deadline/path блокеров не обнаружено; receipt SHA d4d1c082679e6ade1d04e1022e52d822a78a3d88002650195f28531a4aa510cb. Код runner после AST и ревью не менялся. Синтаксическая проверка и source review не заменяют будущий runtime результат.
