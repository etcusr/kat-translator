# Reproducing E04a / Воспроизведение E04a

## Scope and prerequisites / Область и условия

Run only on the designated M1 Max after Commander get_config returns host_id=m1-max. Reserve a serial quiet window in COORDINATION.md: no concurrent builds, Simulator or GPU work. Use a new output directory; preserve the completed e04a-cpu evidence. The following command is a future reproduction recipe, not a second run performed for this report.

Выполнять только на выделенном M1 Max после проверки host_id=m1-max. Сначала согласовать последовательное окно в COORDINATION.md. Новый каталог обязателен; завершённые результаты e04a-cpu не перезаписывать. Команда ниже — рецепт будущего воспроизведения, повторный запуск для этого отчёта не выполнялся.

Existing local prerequisites:

- Baseline vendor: Dependencies/vendor/CTranslate2 at 617405f4b050e994e829d527da6caa0e0030afe7, with exactly shared/native/OpusRuntime/mobile-cancel.patch.
- Candidate source: .build/translation-continuation-2026-12-01/ct2-prep/CTranslate2-4.9.1 at 88e735ac42a2a97c7c10daec4e7ce9db49edf562, with the frozen candidate patch/source manifest.
- Candidate build: ct2-prep/build-cpu-4.9.1, checked against build-cpu-candidate-state.json and candidate-source-pin.json.
- Frozen StandalonePython, CMake, libmetrics.dylib, existing INT8 weights and inherited E00 model manifest/schedule. The launcher checks source/model hashes before running.
- Xcode at /Applications/Xcode.app; the recorded build used macOS27.2 SDK. Generic iOS compile is optional and runs after measurements, without signing.
- SentencePiece 0.2.1 at 31646a467d2051eb904e0b45de3a73e91fe1c1e3.

From <REPO>, choose an unused output path:

```bash
python3 -B scripts/research/mac-index-runtime/ct2_e04a.py   --output-root .build/translation-continuation-2026-12-01/e04a-cpu-reproduction-01   --candidate-build .build/translation-continuation-2026-12-01/ct2-prep/build-cpu-4.9.1   --mobile-build
```

The launcher creates a fresh baseline with the matching toolchain, builds separate diagnostic trace wrappers, runs both 27-check lifecycle probes, runs both seven-block schedules, validates summaries, then compiles generic iOS if requested. No production runtime, model, signing configuration or Git commit is modified.

Launcher SHA at measurement time:
e7894f720b58b9e5ca1ea7031ff546bf44459375be2735209afb650f3fc84276.

Measured runtime SHA-256:

| Runtime | SHA-256 |
|---|---|
| Fresh CPU 4.6.0 baseline | cab4de08fb50405ee413681acbbc4bf11681ef932912d635371624b12d405c74 |
| CPU 4.9.1 candidate | 1372b5d660b9daa34b63c34be22599d3247388c53109338926bd9b0004b9b50f |

## Read-only extraction / Извлечение без повторного запуска

For each scenario summary, use pairs[].ordinary_full.delta_percent and drift.ordinary_full.delta_percent. Review every outputs.changed entry against full matched JSONL. Do not select only the exact-output subset as the primary speed result. Keep stress separate. Validate completed state/receipts before interpreting a partial file.

Из каждого summary брать три pairs[].ordinary_full.delta_percent и drift.ordinary_full.delta_percent; каждый outputs.changed сверять с полными ответами JSONL. Stress учитывать отдельно. При абсолютном дрейфе >5% точный выигрыш скорости не объявлять. Повторные blocks не увеличивают число независимых примеров качества.

Lifecycle evidence: lifecycle-baseline.jsonl and lifecycle-candidate.jsonl must end with completed; every check must pass, including cancel_exact_decode_step_3 and trace_recovery_after_cancel. Generic iOS acceptance is recorded only as configure/build exit0; physical-device acceptance remains separate.

decision.json in this report records the observed extraction and hashes of the original evidence. Original JSONL/schedules/receipts were not rewritten during report preparation.
