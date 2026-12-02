# Reproducing E04b / Воспроизведение E04b

These are future reproduction recipes, not additional executions performed while preparing this report. Use only the designated M1 Max after Commander get_config confirms host_id=m1-max. Reserve a serial quiet window in COORDINATION.md, with no competing build, Simulator or GPU work. Use unused output paths and preserve the original results.

Ниже — рецепты будущего воспроизведения. Подготовка отчёта не запускала новые измерения. Хост должен быть подтверждён как m1-max; сборки, Simulator и GPU-задачи не конкурируют. Исходные результаты не перезаписывать.

## Frozen inputs / Закреплённые входы

- CT2 runtime 4.9.1: 88e735ac42a2a97c7c10daec4e7ce9db49edf562 and the verified mobile cancellation patch.
- MPS research library SHA-256: 307e5b5481f54b0b73ebbc37314648f70d0918820233a5492c1a9bf4fb6886d0.
- Selected CPU4.6 baseline: 617405f4b050e994e829d527da6caa0e0030afe7; binary cab4de08fb50405ee413681acbbc4bf11681ef932912d635371624b12d405c74.
- Frozen StandalonePython, existing PyTorch bundle, metrics library, source/build manifests and unmodified research bridge.
- Retained FP16 Big and four directional packages, shipping INT8 weights, original PyTorch checkpoints and their exact manifests.

The original E04b created FP16 packages from pinned original checkpoints. The first recipe reuses those completed packages and checks their manifests. It does not reinterpret INT8 dequantization as an original FP16 conversion.

Исходный E04b создал FP16-пакеты из закреплённых оригинальных checkpoints. Рецепт ниже переиспользует сохранённые пакеты и проверяет manifests, без повторного получения весов.

## Primary series with retained FP16 packages

Run from <REPO>:

```bash
python3 -B scripts/research/mac-index-runtime/ct2_e04b.py \
  --output-root .build/translation-continuation-2026-12-01/e04b-reproduction-01 \
  --int8-library .build/translation-continuation-2026-12-01/e04a-cpu/build-4.6.0/OpusRuntime.framework/Versions/A/OpusRuntime \
  --fp16-model-root .build/translation-continuation-2026-12-01/e04b-mps/fp16-big \
  --direction-fp16-root .build/translation-continuation-2026-12-01/e04b-mps/direction-originals/ct2-fp16
```

The launcher performs Big smoke and separate same-FP16, current-PyTorch and selected-INT8-CPU comparisons. An independent installed-direction MPS smoke gates the directional branch. With the provided retained FP16 roots, no conversion/download is repeated. Each full comparison has three pairs plus first/end control.

## Same installed INT8 artifacts / Те же установленные INT8

The recorded admission is specific to directions. Big is excluded; a changed future admission needs its own explicit evidence/reason.

```bash
python3 -B scripts/research/mac-index-runtime/ct2_e04b_shipping.py \
  --output-root .build/translation-continuation-2026-12-01/e04b-shipping-reproduction-01 \
  --scope directions \
  --int8-library .build/translation-continuation-2026-12-01/e04a-cpu/build-4.6.0/OpusRuntime.framework/Versions/A/OpusRuntime \
  --eligibility-evidence .build/translation-continuation-2026-12-01/e04b-shipping-admission.json \
  --eligibility-reason "Reproduce the recorded bounded same-installed-artifact directions comparison; no benefit assumed"
```

CPU and MPS first share CT2 4.9.1 and exactly the same saved INT8 package. The selected CPU4.6 product comparison is separate. Source/patch/runtime pins, schedules, corpus files, full outputs, actual device/compute and functional checks remain recorded.

## Interpretation and boundaries / Интерпретация

Read ordinary_full from every pair, keep stress separate, and check first/end drift before stating a numerical advantage. The signed delta is 100 × (candidate_sum / baseline_sum − 1). Do not use only the postselected exact-output subset as the primary result. Review all changed full outputs; repeated blocks are not independent quality cases.

У всех завершённых полных серий |drift| <5%, но это не приложение и не новый независимый quality corpus. Учитывать смену saved precision/source weights у основных product comparisons; shipping follow-up фиксирует сохранённый INT8-артефакт.

The active-MPS decode trace builder/probe was prepared but not run: no MPS backend qualified for adoption. Pre-cancel/unload checks must not be relabelled as active decode or app cancellation acceptance. Whole-input harness behavior is separate from application sentence planning.

## Published evidence layout

- evidence/primary/: primary state, schedules, full JSONL, receipts, summaries, model/converter manifests and quality reviews; model/tokenizer binaries excluded.
- evidence/shipping/: shipping state, frozen inputs, full JSONL, receipts and summaries.
- provenance/: build metadata and shipping-admission.json.
- decision.json: exact numeric extraction, counts, compute profiles, source revisions, gate decisions and evidence SHA-256.

Publication and stage commits are managed by the research owner. This draft did not change production files, signing, devices or Store state.
