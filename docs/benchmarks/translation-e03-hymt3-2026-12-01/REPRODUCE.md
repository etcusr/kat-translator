# Reproducing E03

[English report](README.md) · [Русский отчёт](README.ru.md)

These instructions reproduce the measured screen with retained E03 inputs. A Git checkout alone does not provide the weights, standalone Python, frozen MLX environment or native libraries. Run only on the designated M1 Max after Commander `get_config` confirms `host_id=m1-max`; coordinate exclusive compute in local `COORDINATION.md`. Do not run builds, Simulator or another GPU workload alongside measurements.

## 1. Preserve and verify inputs

Use the repository root as the working directory. Retained originals and their byte hashes are described in [Bn verification](provenance/bn-input-verification.json), [Hy manifest](provenance/model-manifest.json), [sampler build receipt](provenance/sampler/build-receipt.json) and [frozen native inputs](provenance/frozen-inputs.json).

Exact native/metrics/sampler libraries and the MLX worker are preserved under `.build/translation-continuation-2026-12-01/e03-frozen-inputs/`. The [retained llama input manifest](provenance/frozen-llama-inputs.json) records the previous static archives/headers, preserved under `.build/translation-continuation-2026-12-01/frozen-llama-d812-inputs/tree/`, preserving their original relative paths. Those files allow later runtime work without destroying E03's native inputs. Reuse an existing verified binary; do not silently substitute a newly built version.

Use a fresh destination below `.build`. The following preparation creates no model inference, copies only small evidence inputs, verifies the retained runtime and model bytes, and rebases published schedules. It refuses to overwrite an existing destination. Replace the example run suffix for every new attempt.

```sh
kat_e03_run="$PWD/.build/e03-reproduce-2026-12-01-r1"
python3 - "$kat_e03_run" <<'PY'
import hashlib, json, pathlib, shutil, subprocess, sys
repo = pathlib.Path.cwd().resolve()
out = pathlib.Path(sys.argv[1]).resolve()
assert out.is_relative_to(repo / '.build')
assert subprocess.check_output(
    ['sysctl', '-n', 'machdep.cpu.brand_string'], text=True).strip() == 'Apple M1 Max'
public = repo / 'docs/benchmarks/translation-e03-hymt3-2026-12-01'
old = repo / '.build/translation-continuation-2026-12-01/e03'
out.mkdir(parents=True, exist_ok=False)
def sha(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(8 * 1024 * 1024), b''):
            digest.update(block)
    return digest.hexdigest()
def verify(path, item):
    assert path.is_file(), path
    assert path.stat().st_size == item['bytes'], path
    assert sha(path) == item['sha256'], path
frozen = json.loads((public / 'provenance/frozen-inputs.json').read_text())
frozen_map = {}
for item in frozen['files']:
    verify(repo / item['frozen'], item)
    frozen_map[str(repo / item['original'])] = str(repo / item['frozen'])
bn = json.loads((public / 'provenance/bn-input-verification.json').read_text())
for item in bn['files']:
    if 'sha256' in item:
        original = str(repo / item['path'])
        verify(pathlib.Path(frozen_map.get(original, original)), item)
inventory = json.loads((repo / 'Dependencies/build/index-mlx/runtime-files.json').read_text())
expected_inventory = next(x['inventory_sha256'] for x in bn['files'] if 'inventory_sha256' in x)
assert inventory['inventory_sha256'] == expected_inventory
for name, item in inventory['files'].items():
    verify(repo / 'Dependencies/build/index-mlx/IndexPython' / name, item)
hy = json.loads((public / 'provenance/model-manifest.json').read_text())
verify(repo / 'model-store/research/hy-mt3-7b' / hy['filename'], hy)
# bench.py records the live worker hash: do not claim a matching source snapshot
# if a later production edit changed this file. Use the E03 commit in an isolated
# source checkout, or explicitly revise/verify the harness before such a rerun.
worker = next(x for x in bn['files'] if x['path'] == 'shared/native/IndexMLX/index_mlx.py')
verify(repo / worker['path'], worker)
for name in ['fresh-corpus.json', 'combined-screen-corpus.json', 'bn-input-verification.json']:
    shutil.copyfile(public / 'evidence' / name, out / name)
def rebase(value):
    if isinstance(value, str):
        value = value.replace('<REPO>', str(repo))
        value = value.replace(str(old) + '/', str(out) + '/')
        return frozen_map.get(value, value)
    if isinstance(value, list):
        return [rebase(x) for x in value]
    if isinstance(value, dict):
        return {k: rebase(v) for k, v in value.items()}
    return value
names = ['greedy-schedule.json', 'fresh-schedule.json',
         'sampler-screen-schedule.json', 'sampler-additional-seeds-schedule.json']
for name in names:
    data = rebase(json.loads((public / 'evidence' / name).read_text()))
    (out / name).write_text(json.dumps(data, indent=2) + '\n')
(out / 'input-verification.json').write_text(json.dumps({
    'status': 'PASS', 'bn_inventory_sha256': expected_inventory,
    'hy_sha256': hy['sha256'], 'frozen_inputs': frozen,
    'scope': 'Pinned files verified; no inference acceptance implied'
}, indent=2) + '\n')
print(out)
PY
```

If a check fails, retain that failed attempt and establish the missing/mismatched input. Do not repair provenance by editing the expected hash. The Hy artifact can be reacquired from the immutable URL in its manifest and must match both its full SHA-256 and size. B0 remains untouched.

## 2. Run the four schedules serially

The schedules set standalone Python 3.11, offline flags and explicit MLX dependency paths per child process. Do not globally export `PYTHONHOME` for the host Python. Each run retains complete outputs, full metadata, warmups, order/seed, sampled memory, thermal state, receipts and failures.

```sh
/usr/bin/python3 -B scripts/research/mac-index-runtime/run_series.py \
  --config "$kat_e03_run/greedy-schedule.json" \
  --output-dir "$kat_e03_run/greedy-receipts"

/usr/bin/python3 -B scripts/research/mac-index-runtime/run_series.py \
  --config "$kat_e03_run/fresh-schedule.json" \
  --output-dir "$kat_e03_run/fresh-receipts"

/usr/bin/python3 -B scripts/research/mac-index-runtime/run_series.py \
  --config "$kat_e03_run/sampler-screen-schedule.json" \
  --output-dir "$kat_e03_run/sampler-screen-receipts"

/usr/bin/python3 -B scripts/research/mac-index-runtime/run_series.py \
  --config "$kat_e03_run/sampler-additional-seeds-schedule.json" \
  --output-dir "$kat_e03_run/sampler-additional-seeds-receipts"
```

Stop and investigate an actual failure before interpreting later results. The main sequence is Bn/Hy, Hy/Bn, Bn/Hy, then Bn drift control. Fresh8 stays a separate cohort. The sampler sequence is bridge-native-greedy, bridge-HF-stop-greedy, then README seeds2301/2302/2303. Do not combine a model change with an unrecorded sampler, limit or runtime change.

## 3. Verify receipts and analyze

```sh
/usr/bin/python3 -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$kat_e03_run/greedy-schedule.json" \
  --receipts "$kat_e03_run/greedy-receipts/state.json" \
  --output "$kat_e03_run/greedy-summary.json" \
  --pair e03-01-pair1-bn:e03-02-pair1-hy \
  --pair e03-04-pair2-bn:e03-03-pair2-hy \
  --pair e03-05-pair3-bn:e03-06-pair3-hy \
  --drift e03-01-pair1-bn:e03-07-drift-bn

/usr/bin/python3 -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$kat_e03_run/fresh-schedule.json" \
  --receipts "$kat_e03_run/fresh-receipts/state.json" \
  --output "$kat_e03_run/fresh-summary.json"

/usr/bin/python3 -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$kat_e03_run/sampler-screen-schedule.json" \
  --receipts "$kat_e03_run/sampler-screen-receipts/state.json" \
  --output "$kat_e03_run/sampler-screen-summary.json"

/usr/bin/python3 -B scripts/research/mac-index-runtime/analyze_series.py \
  --config "$kat_e03_run/sampler-additional-seeds-schedule.json" \
  --receipts "$kat_e03_run/sampler-additional-seeds-receipts/state.json" \
  --output "$kat_e03_run/sampler-seeds-summary.json"
```

The latter summaries verify coverage and retained results; they do not establish fresh paired speed comparisons for sampler variants. Recheck native-bridge output parity and stop-only parity before attributing any difference to sampling.

Published schedules/receipts are sanitized text copies. Their paths and therefore publication hashes may differ from original execution bytes. **Do not pass old sanitized receipts off as hash-valid receipts for a new schedule.** Fresh execution produces matching receipts. For historical forensic checks, use retained original files or the source/public hash mapping in [evidence-index.json](evidence-index.json).

## 4. Functional probes and sampler rebuild

The original native probes are retained locally as `.build/translation-continuation-2026-12-01/e03_smoke.py` and `e03_sampler_native_checks.py`. They used fresh, exclusive output files. For a new functional run, make an isolated copy and rebind its E03 output directory and library inputs to the fresh run and frozen files; inspect the explicit paths before executing it. Preserve all unsuccessful attempts. The published results are [16 native checks](evidence/native-smoke.jsonl) and [11 sampler checks](evidence/sampler-native-checks.jsonl).

Rebuilding is unnecessary when the preserved sampler binary verifies. If a rebuild is required, use `prepare_hy_sampler.py --out <fresh .build directory> --static-build <matching retained static tree>` and then that directory's generated `build.py`. The preparation tool guards source anchors, the d812350 commit, headers/static inputs and host; `build.py` guards recorded hashes and refuses binary overwrite. An isolated source checkout and the retained static/header tree may be necessary after E07 changes. Read the [sampler preparation manifest](provenance/sampler/manifest.json) and [recipe](provenance/sampler/README.md); the historical manifest's `prepared_not_compiled` state is not a claim that subsequent E03 compilation/inference did not occur.

Regression commands used for the adapter/harness:

```sh
python3 -B scripts/validation/test_hy_translation_profile.py
python3 -B scripts/validation/test_translation_bench_harness.py
```

Native functional success does not establish app concurrency, load cancellation, physical-device behavior or voice-chain acceptance.

## 5. Freeze quality before unmasking

Create new masked packets from complete source/output strings, with no model names or timing. Preserve packet hashes and reviewer judgments before opening the mapping. Retain all reviewer disagreements and confidence levels; report known29, fresh8 and repetitive stress separately. When labels are randomized per case, decode the per-case mapping before aggregating model/seed counts.

Assess every seed rather than selecting its best output. Stress loss is a quality failure, not a speed improvement. Apply the 5% absolute drift limit to the predeclared ordinary29 timing control. Cross-runtime footprint, RSS and Metal allocation are separate metrics; none is interchangeable with whole-app RAM.

The [100-case corpus](corpus/quality100/freeze.json) contains 29 known +8 fresh-screen +43 new-working +20 heldout cases, 50 in each direction. E03 did not qualify a finalist, so these instructions do not run the additional43 or heldout20. A future admitted profile must freeze its selection before using heldout data, satisfy the agreed quality/seed gates, and receive a separate confirmation session and app/device acceptance.
