# E02 — воспроизведение Hy‑MT3 1.8B / Index 2B

Эти команды повторяют **семь измерительных процессов на M1 Max** в сохранённом рабочем окружении проекта. Они не загружают модели, не собирают native-библиотеки и не устанавливают приложение. Данный архив содержит исходники стенда и доказательства, но не веса, Python и runtime binaries. Поэтому это инструкция повторения закреплённого эксперимента, а не bootstrap из пустого checkout.

Исторические результаты остаются в [raw](raw/e02-01-pair1-index2b.jsonl), их оригинальные и опубликованные SHA — в [evidence-index.json](evidence-index.json). Не используйте исторические пути JSONL, receipts или summary как выходы нового запуска. Повторный запуск требует нового `REPLAY`.

## 1. Входы и область сравнения

Требуется исходное подготовленное окружение с файлами из [input-pins](provenance/input-pins.json), включая:

- standalone Python 3.11.17: `Dependencies/build/macos15/StandalonePython/python`;
- `Dependencies/build/macos/libTranslationRuntime.dylib` и `.build/mac-index-runtime/libmetrics.dylib`;
- Index‑Translate‑2B Q4_K_M и Hy‑MT3‑1.8B Q4_K_M в закреплённых `model-store/research` путях;
- исходные manifests, plan и schedule в сохранённых `model-store` / `.build/translation-experiments-2026-12-01`;
- точные версии `bench.py`, `run_series.py`, `analyze_series.py`, корпуса и тестов, перечисленные в pins.

Перед повторением должны быть свободны GPU и память: не запускать одновременно приложение, другой inference, сборку или Simulator. Все семь процессов выполняются последовательно на M1 Max. Прогрев не сбрасывает файловый кэш: это fresh-process load, не cold-cache измерение.

Нативные параметры здесь заданы существующим `ot_mt_load`: 4 потока, 99 GPU layers, Flash Attention включён, context 2048 / batch 512 / ubatch 128. На этом Mac GGUF-пути MTP не включён. Сэмплер — `llama_sampler_init_greedy`; параметры официального sampled-рецепта Hy не применялись. `bench.py` не предоставляет CLI-переключателей для этих native defaults. Обе модели используют одну закреплённую библиотеку; отличаются веса и `--prompt-profile index|hymt3`.

## 2. Проверить входы и подготовить новые пути

Выполнить из checkout проекта на M1 Max. Отчёт и все входы проверяются по полным SHA‑256; проверка сознательно остановится, если окружение уже изменено или локальные manifests отсутствуют. Не заменяйте несовпавший SHA новым значением и не называйте такую серию воспроизведением прежнего профиля. При переносе рабочего дерева сначала отдельно подготовьте и документируйте новые manifests.

```bash
export REPO="$(git rev-parse --show-toplevel)"
export REPORT="$REPO/docs/benchmarks/translation-e02-hymt3-2026-12-02"
export REPLAY="$(mktemp -d "$REPO/.build/e02-replay.XXXXXX")"
unset GGML_METAL_NO_RESIDENCY
```

Следующий блок раскрывает опубликованные placeholders `<REPO>` и `$REPO` в аргументах, cwd и environment. Для каждой строки расписания он переназначает **и `--output`, и `result`** в новый каталог. Original schedule и receipt SHA не переписываются.

```bash
/usr/bin/python3 -B - <<'PY'
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

root = Path(os.environ["REPO"]).resolve()
report = Path(os.environ["REPORT"]).resolve()
replay = Path(os.environ["REPLAY"]).resolve()
assert replay.is_dir() and not any(replay.iterdir()), "REPLAY must be a new empty directory"
assert subprocess.check_output(
    ["sysctl", "-n", "machdep.cpu.brand_string"], text=True
).strip() == "Apple M1 Max", "This replay is scoped to the M1 Max"

def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

index = json.loads((report / "evidence-index.json").read_text())
for item in index["files"]:
    path = report / item["published"]
    assert path.is_file(), item["published"]
    assert path.stat().st_size == item["published_bytes"], item["published"]
    assert sha(path) == item["published_sha256"], item["published"]

pins = json.loads((report / "provenance/input-pins.json").read_text())
verified = []
for item in pins["files"]:
    path = root / item["path"]
    assert path.is_file(), "Missing prepared input: " + item["path"]
    assert path.stat().st_size == item["stat"]["bytes"], item["path"]
    assert sha(path) == item["sha256"], "Input changed: " + item["path"]
    verified.append({"path": item["path"], "sha256": item["sha256"],
                     "bytes": path.stat().st_size})

def expand(value):
    if isinstance(value, str):
        return value.replace("<REPO>", str(root)).replace("$REPO", str(root))
    if isinstance(value, list):
        return [expand(item) for item in value]
    if isinstance(value, dict):
        return {key: expand(item) for key, item in value.items()}
    return value

schedule = expand(json.loads((report / "provenance/schedule.json").read_text()))
schedule["cwd"] = str(root)
assert len(schedule["runs"]) == 7
for run in schedule["runs"]:
    output = replay / "results" / (run["id"] + ".jsonl")
    assert not output.exists()
    assert run["argv"].count("--output") == 1
    run["argv"][run["argv"].index("--output") + 1] = str(output)
    run["result"] = str(output)
    assert run["argv"][run["argv"].index("--repeats") + 1] == "1"
    assert len(run["expected_ids"]) == 30
    assert run["timeout_seconds"] == 900
assert len({run["result"] for run in schedule["runs"]}) == 7
assert "<REPO>" not in json.dumps(schedule) and "$REPO" not in json.dumps(schedule)
for name, data in [
    ("schedule.json", schedule),
    ("input-check.json", {"status": "PASS", "checked_unix": time.time(),
                         "files": verified, "scope": "Full SHA-256; no inference"})
]:
    with (replay / name).open("x") as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
print("Input hashes verified; prepared seven fresh result paths:", replay)
PY
```

В pins сохранены исторические mtime и обезличенные inode/device. Для повторения проверяются bytes и полный SHA, а не локальные inode. Оригинальные private paths в manifests могут соответствовать прежнему расположению checkout; при сохранённом рабочем окружении они остаются исходными метаданными, а не новым результатом проверки.

## 3. Запустить закреплённую последовательность

```bash
/usr/bin/python3 -B "$REPO/scripts/research/mac-index-runtime/run_series.py" \
  --config "$REPLAY/schedule.json" \
  --output-dir "$REPLAY/receipts"
```

Runner создаёт receipts эксклюзивно, отказывается перезаписывать результат, задаёт отдельный process group и deadline **900 s на каждый процесс**, завершает и reap-ит принадлежащие ему дочерние процессы при ошибке/таймауте. Не создавайте `$REPLAY/receipts` заранее. Если запуск прерван, сохраните его результаты и начинайте новый каталог, а не продолжайте поверх частичного.

Порядок и seeds сохраняются:

| Блок | Модель | Seed |
|---|---|---|
| e02-01-pair1-index2b | Index 2B | 2201 |
| e02-02-pair1-hy | Hy 1.8B | 2201 |
| e02-03-pair2-hy | Hy 1.8B | 2202 |
| e02-04-pair2-index2b | Index 2B | 2202 |
| e02-05-pair3-index2b | Index 2B | 2203 |
| e02-06-pair3-hy | Hy 1.8B | 2203 |
| e02-07-drift-index2b | Index 2B | 2201 |

Каждый процесс выполняет два фиксированных warmup-запроса, затем один проход по 30 входам с заданным seed: 29 обычных и один repetitive stress. Ожидается **210 measured + 14 warmups**, без skip и с нулевыми return codes. Thermal state учитывается в receipts; неуспешная/неполная серия не становится допустимой после удаления проблемных строк.

В историческом запуске поверх runner работал отдельный supervisor с общим deadline 2700 s, pin checks, blind-packet preparation и durable state. Его [snapshot](sources/e02-supervisor.py) содержит исходные фиксированные пути и SHA; он предназначен для аудита и **не является launcher для этого нового каталога**. Команда выше повторяет measured schedule и per-run deadlines, но не выдаётся за повторное исполнение того supervisor. Его исходные [state](provenance/supervisor-state.json) и [checks](validation/supervisor-checks.json) сохранены.

## 4. Рассчитать парные сравнения и drift

Анализатор читает новый schedule и новые receipts. Ниже — реальные flags закреплённого `analyze_series.py`; парная ориентация везде Index → Hy, включая блок, где Hy физически запускался раньше.

```bash
/usr/bin/python3 -B "$REPO/scripts/research/mac-index-runtime/analyze_series.py" \
  --config "$REPLAY/schedule.json" \
  --receipts "$REPLAY/receipts/state.json" \
  --output "$REPLAY/summary.json" \
  --pair e02-01-pair1-index2b:e02-02-pair1-hy \
  --pair e02-04-pair2-index2b:e02-03-pair2-hy \
  --pair e02-05-pair3-index2b:e02-06-pair3-hy \
  --drift e02-01-pair1-index2b:e02-07-drift-index2b
```

Primary metric — сумма `total_seconds` по 29 обычным запросам в каждом парном блоке; она включает предварительный token count и native run. Stress `mtp-synthetic_long_ru` анализируется отдельно. `first_token_seconds` здесь означает native prefill clock; GGUF-стенд не измеряет время первого callback, готовой фразы или речи.

Предварительные pooled p50/p95 в итоговом отчёте используют только три matched блока — **87 обычных запросов на вариант**, drift-контроль туда не включён. Это повторения 29 источников, не 87 независимых текстов и не финальная серия на 100+ уникальных запросах. Общий group summary анализатора включает все строки соответствующего варианта; не подменяйте им эту ограниченную matched-pair выборку.

При control drift выше заранее выбранного примерно 5% численное скоростное сравнение обозначается **inconclusive**. В исторической серии drift был +5.9443%; наблюдаемые средние 15.30/17.49 s не доказывают точное замедление на 14.3%. Новые данные не заменяют исторические выводы без отдельного отчёта.

## 5. Качество, проверки и пределы

Полные результаты опубликованы без сокращения output. Первичные [masked cases](quality/blind-ordinary.json), [stress](quality/blind-stress.json), [primary review](quality/review-primary.json), [independent review](quality/review-independent.json), [mapping](quality/blind-mapping.json) и последующее [решение](analysis/quality-decision.json) сохранены отдельно. Оценки были записаны до раскрытия mapping/metrics; они являются двумя model-assisted qualitative reviews, а не независимой экспертной панелью. Повторное чтение уже раскрытого корпуса не считается новой слепой оценкой.

В публичной independent-копии и списке reviewer-ролей плана изменено только служебное имя на `independent`; case arrays, оценки, пояснения и исходная временная отметка сохранены. Индекс содержит original/published SHA отдельно. Исходный private review не редактировался.

Для CPU-проверки адаптера и существующего стенда доступны команды:

```bash
/usr/bin/python3 -B "$REPO/scripts/validation/test_hy_translation_profile.py"
/usr/bin/python3 -B "$REPO/scripts/validation/test_translation_bench_harness.py"
```

Исторически они дали 10+10 PASS; supervisor имел отдельные 10 checks. При публикации дополнительно проверены syntax команд и fake-path remap семи запусков, без новых inference/загрузок/сборки. Эти проверки не заменяют native smoke или серию: [CPU evidence](validation/cpu-validation.json), [два функциональных smoke](validation/e02-hy-functional-smoke.jsonl), [publication checks](validation/publication-checks.json).

Официальный sampled sampler, новый held-out корпус, соседний OPUS-контроль, финальные 100+ запросов, lifecycle/cancellation нового Hy-пути, полный voice pipeline и физический iPhone в E02 не испытывались. Результат ограничен RU↔EN, Q4_K_M и данным native-greedy профилем. Следующий шаг плана — E03 Hy‑MT3 7B против Index 9B MLX 0.32.5 + MTP2.
