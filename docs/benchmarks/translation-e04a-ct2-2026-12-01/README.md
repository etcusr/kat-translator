# E04a — CT2 CPU 4.6.0 versus 4.9.1

**English** | [Русский](README.ru.md)

Date: 1 December 2026. Test host: Apple M1 Max, 64 GiB, host_id=m1-max.

## Decision

**Retain production CT2 CPU 4.6.0.** CT2 4.9.1 did not meet the predeclared 10% request-time improvement threshold. Version 4.9.1 remains an isolated MPS research candidate for E04b. This stage did not change production runtimes, weights or application routes.

Compatibility was observed on the tested known corpus: complete outputs are byte-identical in every paired comparison and first/end control. This is not a result on new independent examples or evidence of generally improved translation quality.

## Pinned conditions

- CT2 4.6.0: 617405f4b050e994e829d527da6caa0e0030afe7.
- CT2 4.9.1: 88e735ac42a2a97c7c10daec4e7ce9db49edf562.
- SentencePiece 0.2.1: 31646a467d2051eb904e0b45de3a73e91fe1c1e3.
- The same existing OPUS Big and four directional INT8 packages; 32 artifacts were freshly checked by size/SHA-256, with no weight conversion.
- CPU int8_float32, beam5, threads4, no sampling; 480 input and 512 output token limits.
- A fresh baseline build used the same compiler/SDK as the candidate and the unchanged production bridge. Sources and allowed cancellation/deployment patches are pinned separately.
- One warmup per language direction; three paired blocks B1/C1, C2/B2, B3/C3, followed by B1 repeated with the same seed. Actual within-pair case order matches.
- Primary request_seconds includes token count, prepare/direction loading and complete translation. Diagnostic trace wrappers are excluded from timing series.

## Paired results

Δ = 100 × (candidate elapsed time / baseline elapsed time − 1). Negative values mean lower observed elapsed time.

| Scenario | Ordinary cases per block | Pair 1 | Pair 2 | Pair 3 | Control drift |
|---|---:|---:|---:|---:|---:|
| Legacy Big RU↔EN | 29 | −3.339% | −5.882% | +2.019% | +7.765% |
| Directional EN↔ES and RU↔DE | 8 | −1.898% | −2.981% | −1.547% | −0.738% |

Legacy Big drift exceeds the allowed 5%, so **an exact speed advantage is not established**. The observed pairs also fail the 10% threshold, with one pair slower. The directional series passes the drift threshold, but its 1.55–2.98% improvements are insufficient for accepting the upgrade.

The separate long Legacy Big stress case gave −1.276%, −11.641%, +7.281%. It is excluded from the primary 29-case group; its repeats are not independent quality examples.

No outputs changed: 30/30 matches including stress in every Big pair, and 8/8 in every directional pair. All 266 measured requests returned code0; thermal state was 0 in all measured/warmup records. All 28 within-block functional checks passed.


The shared stress output is incomplete: both versions return seven repetitions of “Ten books are on the library table.” for twelve four-sentence source blocks. This is a shared completeness defect, not a new 4.9.1 regression; byte equality does not establish semantic correctness.

## Lifecycle and iOS

Separate native ABI checks produced **27/27 PASS per version, 54/54 total**: cancellation before/during preparation, cross-thread cancellation, recovery, direction switching and return, input/output limits, 12 repeated requests, unload and reload.

The trace wrapper brackets exactly replica->translate. Cancellation on the third decode step returned code2 with exactly 3 decoder steps, empty output and a closed scope for both versions; the following full request reproduced the reference output (93 steps). The cross-thread raw call returned after cancellation in 22.036 ms for baseline and 21.306 ms for candidate. These are diagnostic observations outside the timed series; model loading remains cooperatively cancellable at call boundaries.

The generic iOS arm64 4.9.1 runtime compiled with deployment target 18.0: configure/build exit0. This is an unsigned runtime compile, not application or physical-iPhone acceptance.

## Boundaries and evidence

Original evidence is retained in .build/translation-continuation-2026-12-01/e04a-cpu/: predeclared-plan.json, source/runtime/model pins, two schedules, complete JSONL, receipts, summaries, lifecycle JSONL and build logs. decision.json contains the extraction and SHA-256 of the main evidence files.

Sampled process footprint is not the application peak with ASR/MT/TTS. This stage did not run app UI, OS memory-pressure or physical-iPhone acceptance, signing, production installation or publication. The next independent step is E04b MPS; the CPU control remains 4.6.0.

## Published evidence

- [Decision](decision.json), [reproduction](REPRODUCE.md), [evidence index](evidence-index.json).
- [Legacy Big summary](evidence/legacy-big-summary.json), [directions summary](evidence/directions-summary.json).
- [Runtime pins](evidence/runtime-pins.json), [model pins](evidence/model-pins.json), [predeclared plan](evidence/predeclared-plan.json).
- [Baseline lifecycle](evidence/lifecycle-baseline.jsonl), [candidate lifecycle](evidence/lifecycle-candidate.jsonl), [build and execution state](evidence/state.json).
