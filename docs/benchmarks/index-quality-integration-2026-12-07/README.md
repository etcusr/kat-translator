# Index IQ1/IQ2 source integration and backend validation (2026-12-07)

**Historical scope:** this report records the original integration experiment, including Android work outside this Apple release branch. The public Apple implementation was integrated in `23a32df`. Its unrestricted 2B RU→EN preparation was subsequently rejected after independent held-out review; current Apple releases retain baseline for that pair. The results below are preserved as historical evidence, not fresh release acceptance. See the [8 December release validation](../../publication/apple-quality-update-2026-12-08.md).

## Decision

Conditional instTrans and narrow clock normalization are connected to the existing Index 2B/9B translation paths for known RU↔EN inputs on macOS, iOS and Android. Weights, native libraries and dependencies unchanged. MLX4 fails the default-model quality gate; MTPLX rejected.

The implementations prepare only a whole eligible input before splitting, check the actual prompt and conservative response reserve, and use the old planner on a budget failure. Apple limit retries clear the candidate before splitting. Android retains existing limit/error handling. No arbitrary fragment rewriting; active MLX glossary retains its old path. The original source stays unchanged in UI/history/ASR. No mandatory extra model call. Internal preference indexConditionalQuality defaults true; false restores baseline without changing models. This is a rollback key, not a settings-screen control.

## Verification

- Shared fixtures: 87 cases (58 baseline/guards, 17 clock, 12 instTrans). Swift/Kotlin assert exact request preparation against shared expectations.
- Swift TranslationPromptTests: 7/7. Initial CLT run could not import XCTest; selecting installed Xcode resolved it.
- Direct Kotlin/JUnit: 5/5, overlapping Gradle suites. Offline Gradle app 81/81 and inference 66/66, no failures/errors/skips. Android uses explicit Unicode classes/boundaries rather than unsupported UNICODE_CHARACTER_CLASS. Nonfatal nullable Java type warning in the new Kotlin test.
- Real Swift Llama and MLX backends compiled in an isolated macOS host with existing native libraries and actual Index2B GGUF and Index9B MLX weights. Initial lab launches failed signature validation (Invalid Page); copied resources, embedded dylib copies and a fresh signed test bundle resolved it. Production signing settings unchanged. Target-version warnings do not prove minimum-OS compatibility.

## Actual backend results

Previously screened synthetic 20-case corpus per model, OFF then ON: 80 actual translation calls, one fragment each, thermal state 0.

| Check | 2B GGUF | 9B MLX |
|---|---:|---:|
| Literal-command completeness (manual) | 1/6 → 6/6 | 2/6 → 6/6 |
| Correct target clock values after normalization (manual) | 4/4 | 4/4 |
| Table and prose footer preserved after preparation (manual) | 2/2 | 2/2 |
| Ordinary outputs byte-identical OFF/ON | 8/8 | 8/8 |
| Rollback with same loaded model | PASS | PASS |
| Cancellation before inference | PASS | PASS |
| Cancellation after partial output | PASS | PASS |
| Reuse after cancellation | PASS | PASS |

Completeness is not flawless translation; lexical/style errors remain. For example, 9B emits redundant "18:30 вечера". Known ambiguous/quoted-input baseline defects remain unchanged. No general injection resistance or universal clock coverage claimed. InstTrans increases prompt length; OFF/ON timings include cold/order effects and are not a controlled speed comparison. GGUF cancellation emitted native graph/decode abort diagnostics; cancellation and reuse passed.

Evidence: [summary](summary.json), [host source](Host.swift), [corpus](host-corpus.json), [GGUF](host-gguf-r4.jsonl), [MLX](host-mlx-r4.jsonl). Full local logs and scoped source/test patch: .build/index-quality-integration-2026-12-07-r1/. Patch passed read-only git apply --check on separate sanitized public worktree; not applied there. Preserve separate histories.

## Open gates

Physical iOS/Android, lower-memory Mac, full packaged app and Text/OCR/Voice acceptance, latency and memory acceptance, independent held-out semantic review remain open. No new model download, product install, Store build/publication or push. All 14 pre-existing dirty files preserved, including CURRENT_STATE pair and E11. Paired integration plan records current local status; release owner must synchronize CURRENT_STATE when transporting the change. Git author identity absent; no commit.
