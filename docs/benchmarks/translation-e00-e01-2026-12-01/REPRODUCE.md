# Воспроизведение E00/E01

Команды ниже предназначены для **этого подготовленного M1 Max 64 GiB** в корне Kat. Нужны существующие standalone Python, frozen зависимости, библиотека метрик и проверенные модели, перечисленные в `provenance/`. Архив результатов не содержит многогигабайтные веса и готовые runtime binaries.

## После интеграции MLX 0.32.5

Активный production input `Dependencies/build/index-mlx/IndexPython` теперь содержит **MLX 0.32.5**. Для повторения E01 исходный B0 0.32.2 сохранён побайтно в `.build/translation-experiments-2026-12-01/baseline/IndexPython`. Нельзя использовать активный production path как B0: получится сравнение 0.32.5 с 0.32.5.

Опубликованные schedules, исходные receipts и их SHA описывают исторический запуск и остаются неизменными. Для повторения создаётся новая копия schedule: путь B0 заменяется одновременно в `--python-path` и `PYTHONPATH`, а все результаты и receipts направляются в новый каталог. Старые native Resources также содержат ссылки на прежний production path; пример ниже создаёт отдельные Resources.

## Что должно существовать

- `Dependencies/build/macos15/StandalonePython/python/bin/python3.11`
- `.build/translation-experiments-2026-12-01/baseline/IndexPython` — immutable B0 0.32.2; активный production runtime для этой роли не используется.
- `.build/translation-experiments-2026-12-01/candidate/IndexPython` — B1 0.32.5 с пересобранными расширениями.
- `Dependencies/build/opus-gpu/OpusPython`; native библиотеки Index 2B и OPUS из schedules.
- `.build/mac-index-runtime/libmetrics.dylib`
- `model-store/research/index9b-mlx-60fdfb`, `model-store/research/index-2b`, `model-store/research/opus-gpu-pinned`, legacy OPUS и четыре направленных пакета.
- Локальные model manifests и direction map в `.build/translation-experiments-2026-12-01`.

Файлы моделей заранее сверяются с закреплёнными размерами/SHA каталогов. Во время измерений веса заново не хешируются, сеть не используется. Каждая новая серия получает отдельные outputs и receipts.

## Отдельная подготовка кандидата

Исторический кандидат уже подготовлен и сохраняется как доказательство. Новый повтор helper требует явный baseline и новый пустой candidate root. Сначала выполните отдельный read-only preflight; он проверяет версии MLX/Metal 0.32.2, wheel tags, native ABI, закреплённый полный inventory и границы путей, не создаёт файлы и не импортирует ML:

```bash
KAT_PYTHON="$PWD/Dependencies/build/macos15/StandalonePython/python"
KAT_BASELINE="$PWD/.build/translation-experiments-2026-12-01/baseline/IndexPython"
KAT_CANDIDATE="$PWD/.build/research/mlx-0325-recheck"

env -u PYTHONPATH PYTHONHOME="$KAT_PYTHON" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_PYTHON/bin/python3.11" -S -B \
  scripts/research/mac-index-runtime/prepare_mlx_candidate.py \
  --phase prepare --baseline-runtime "$KAT_BASELINE" \
  --candidate-root "$KAT_CANDIDATE" --check-baseline-only
```

Следующая команда уже готовит и собирает новый кандидат; её выполнять отдельно, когда измерения закончены. Если выбранный candidate root занят, задайте новый путь: helper отказывается перезаписывать непустой каталог.

```bash
env -u PYTHONPATH PYTHONHOME="$KAT_PYTHON" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_PYTHON/bin/python3.11" -S -B \
  scripts/research/mac-index-runtime/prepare_mlx_candidate.py \
  --phase all --jobs 4 --baseline-runtime "$KAT_BASELINE" \
  --candidate-root "$KAT_CANDIDATE"
```

Helper использует pinned wheels и SHA, Xcode только через `DEVELOPER_DIR`, клонирует B0, пересобирает два C++-расширения, сохраняет frozen `.metallib`, выполняет ABI smoke и сравнивает полный inventory B0 до/после. Воспроизведение этого этапа может потребовать сеть для отсутствующих wheels. Исторические B0/B1, production inputs и пересекающиеся пути защищены от записи.

Фазы `--phase build` и `--phase smoke` требуют тот же явный `--candidate-root` и новый manifest schema 2: baseline читается из него; противоречащий `--baseline-runtime` отклоняется. Старый manifest не переписывается для обхода проверки. Новые `manifest.json` и `status.json` относятся к подготовке, а не к модельным тестам.

## Повтор парной серии MLX без перезаписи результатов

В примере используется новая копия опубликованного schedule. Она разворачивается в текущий корень, B0 переназначается на immutable snapshot, результаты получают новые пути. B1 берётся из исторического candidate; для проверки заново собранного кандидата задайте его `IndexPython` в обоих полях `--python-path` и `PYTHONPATH` строк `mlx0325` этой копии. Выполнять, когда предыдущие GPU-задачи закончены.

```bash
KAT_PYTHON="$PWD/Dependencies/build/macos15/StandalonePython/python"
env -u PYTHONPATH -u GGML_METAL_NO_RESIDENCY \
  PYTHONHOME="$KAT_PYTHON" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_PYTHON/bin/python3.11" -S -B - <<'PY'
from pathlib import Path
import json, os, subprocess, sys, tempfile

root = Path.cwd().resolve()
assert subprocess.check_output(
    ['sysctl', '-n', 'machdep.cpu.brand_string'], text=True
).strip() == 'Apple M1 Max'
report = root / 'docs/benchmarks/translation-e00-e01-2026-12-01'
work = root / '.build/translation-experiments-2026-12-01'
baseline = work / 'baseline/IndexPython'
if not baseline.is_dir():
    raise SystemExit('Missing immutable E01 B0 snapshot')
output = Path(tempfile.mkdtemp(prefix='e01-recheck-', dir=work))

def expand(value):
    if isinstance(value, str):
        return value.replace('<REPO>', str(root))
    if isinstance(value, list):
        return [expand(x) for x in value]
    if isinstance(value, dict):
        return {k: expand(v) for k, v in value.items()}
    return value

config = expand(json.loads(
    (report / 'provenance/e01-paired-schedule.json').read_text()
))
for run in config['runs']:
    if run.get('variant') == 'mlx0322':
        position = run['argv'].index('--python-path') + 1
        run['argv'][position] = str(baseline)
        run.setdefault('environment', {})['PYTHONPATH'] = str(baseline)
    destination = str(output / (run['id'] + '.jsonl'))
    run['result'] = destination
    run['argv'][run['argv'].index('--output') + 1] = destination
schedule = output / 'schedule.json'
schedule.write_text(json.dumps(config, ensure_ascii=False, indent=2) + '\n')
receipts = output / 'receipts'
environment = dict(os.environ, **config['environment'])
environment.pop('GGML_METAL_NO_RESIDENCY', None)
scripts = root / 'scripts/research/mac-index-runtime'
subprocess.run([
    sys.executable, '-S', '-B', str(scripts / 'run_series.py'),
    '--config', str(schedule), '--output-dir', str(receipts),
], cwd=root, env=environment, check=True)
subprocess.run([
    sys.executable, '-S', '-B', str(scripts / 'analyze_series.py'),
    '--config', str(schedule), '--receipts', str(receipts / 'state.json'),
    '--output', str(output / 'summary.json'),
    '--pair', 'e01-01-pair1-b0:e01-02-pair1-b1',
    '--pair', 'e01-04-pair2-b0:e01-03-pair2-b1',
    '--pair', 'e01-05-pair3-b0:e01-06-pair3-b1',
    '--drift', 'e01-01-pair1-b0:e01-07-drift-b0',
], cwd=root, env=environment, check=True)
print(output)
PY
```

Аналогично можно развернуть `e00-baseline-schedule.json`, `e01-confirm-schedule.json` или `e00-controls-schedule.json`, изменив имя schedule и параметры сравнения. Для confirm пара: `e01-confirm-02-b0:e01-confirm-01-b1`. У E00 отдельных кандидатов нет; `--pair` и `--drift` для одного этого schedule не нужны.

`bench.py --order-seed N` использует N в первом измеряемом проходе. `opus_bench.py` использует `N+1`, поэтому CLI seeds 2100–2102 дают фактический порядок 2101–2103. Schedules уже учитывают это различие.

## Native bridge

Точная команда компиляции, исходники/SHA, resource overlay и исходные вызовы находятся в `native-bridge/build-manifest.json`. Новый source — `scripts/research/mac-index-runtime/native_mlx_smoke.c`; shipping C-файлы не меняются. Для обоих Resources подставляются текущие `index_mlx.py` и `index_glossary.py`, остальные зависимости относятся только к выбранной версии.

На подготовленном стенде существующий host можно повторить последовательно с новыми receipts и отдельными Resources. Использовать старые `native-bridge/b0/Resources` после интеграции нельзя: их ссылки на зависимости ведут в обновлённый production runtime. Подготовка ссылок ниже не копирует и не меняет binaries или веса:

```bash
(
set -e
KAT_ROOT="$PWD"
KAT_NATIVE="$KAT_ROOT/.build/translation-experiments-2026-12-01/native-bridge"
KAT_REPEAT=$(mktemp -d "$KAT_NATIVE/recheck.XXXXXX")
KAT_PYTHON="$KAT_ROOT/Dependencies/build/macos15/StandalonePython/python"

env -u PYTHONPATH PYTHONHOME="$KAT_PYTHON" PYTHONDONTWRITEBYTECODE=1 \
  "$KAT_PYTHON/bin/python3.11" -S -B - "$KAT_ROOT" "$KAT_REPEAT" <<'PY'
from pathlib import Path
import sys

root, repeat = [Path(value).resolve() for value in sys.argv[1:]]
work = root / '.build/translation-experiments-2026-12-01'
workers = {'index_mlx.py', 'index_glossary.py'}
for label, runtime in [('b0', work / 'baseline/IndexPython'),
                       ('b1', work / 'candidate/IndexPython')]:
    resources = repeat / label / 'Resources'
    index = resources / 'IndexPython'
    index.mkdir(parents=True)
    for name, target in [
        ('python', root / 'Dependencies/build/macos15/StandalonePython/python'),
        ('WayuPython', root / 'Dependencies/build/wayu/WayuPython'),
    ]:
        (resources / name).symlink_to(target, target_is_directory=True)
    for item in runtime.iterdir():
        if item.name not in workers:
            (index / item.name).symlink_to(item, target_is_directory=item.is_dir())
    for name in workers:
        (index / name).symlink_to(root / 'shared/native/IndexMLX' / name)
PY

env -u PYTHONPATH -u PYTHONHOME \
  -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH \
  -u DYLD_INSERT_LIBRARIES -u DYLD_FRAMEWORK_PATH \
  TOKENIZERS_PARALLELISM=false \
  "$KAT_NATIVE/native_mlx_smoke" \
  "$KAT_REPEAT/b0/Resources" \
  "$KAT_ROOT/model-store/research/index9b-mlx-60fdfb" \
  "$KAT_ROOT/.build/translation-experiments-2026-12-01/baseline/IndexPython" \
  0.32.2 "$KAT_REPEAT/b0.json" \
  >"$KAT_REPEAT/b0.stdout.log" 2>"$KAT_REPEAT/b0.stderr.log"

env -u PYTHONPATH -u PYTHONHOME \
  -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH \
  -u DYLD_INSERT_LIBRARIES -u DYLD_FRAMEWORK_PATH \
  TOKENIZERS_PARALLELISM=false \
  "$KAT_NATIVE/native_mlx_smoke" \
  "$KAT_REPEAT/b1/Resources" \
  "$KAT_ROOT/model-store/research/index9b-mlx-60fdfb" \
  "$KAT_ROOT/.build/translation-experiments-2026-12-01/candidate/IndexPython" \
  0.32.5 "$KAT_REPEAT/b1.json" \
  >"$KAT_REPEAT/b1.stdout.log" 2>"$KAT_REPEAT/b1.stderr.log"
printf '%s\n' "$KAT_REPEAT"
)
```

Двадцать исходных native checks находятся в двух JSON receipts. Supervisor/validator `run_native_bridge.py` сохранён как точный исполнявшийся исследовательский скрипт; его опубликованные пути заменены на `<REPO>` и требуют разворачивания перед повтором. Host проверяет M1 Max/64 GiB и отказывается перезаписывать receipt.

## Интерпретация

Сравнивать одинаковые case IDs, input order, weights, worker и определения времени. Стресс-текст хранится отдельно, потому что обе версии теряют три повторения. Его code 0 не означает полного перевода. p95 из повторяемого небольшого корпуса остаётся описательной оценкой. `first_useful_seconds` означает первый непустой callback, а не первую законченную фразу.

Первый OPUS MPS проход оказался медленнее последующих; все данные сохранены. Перед E04 нужно отдельно записать начальный проход и прогреть полный корпус для устойчивого сравнения. Каждый будущий кандидат получает свой соседний контроль, а не сравнивается с одной выбранной цифрой этого отчёта.
