# E05: bounded OPUS batching

**English** | [Русский](README.ru.md)

Research and integration on M1 Max 64 GiB, 1 December 2026. This stage continues E04b: Big remains on PyTorch Metal FP16, and directions remain on CTranslate2 4.6 CPU INT8. Weights, tokenizers, beam5, language markers and individual limits are preserved.

**Decision:** ready Text/OCR segments allow up to eight items for Mac Big and up to two for Mac directions, with a total budget of 960 tokens. The final application acceptance status will be added after the actual run. Voice, Quick, audio import and preview use the scalar path; iOS and legacy native Big retain the sequential fallback.

## Direct confirmation of the actual implementation

The preserved pre-E05 production scalar implementation was compared with the new production APIs. This is a separate confirmation window; earlier research effects from batch1→4 and batch4→8 are not multiplied. Three alternating process pairs, the same order within each pair, the initial/final control and warmup/conditioning were fixed before execution.

| Route | Full-time change in three pairs | Control drift | Requests in paired variants | p50 / p95, scalar → batch |
|---|---|---|---|---|
| Big PyTorch MPS, max8 | −60.951 / −61.098 / −61.037% | +0.102% | 108 / 108 | 605.46 / 1220.84 → 286.00 / 385.70 ms |
| Directions CT2 CPU 4.6, max2 | −26.734 / −30.969 / −25.499% | +4.308% | 120 / 120 | 628.87 / 747.02 → 447.02 / 571.87 ms |

p50/p95 use nearest rank over the three paired blocks; the final drift block is excluded. Repeats describe the distribution of these requests and do not increase the number of independent quality examples. The directions control is close to the 5% threshold, so the result is reported as the range of three pairs.

The direct series completed 252 Big and 280 directions requests, including control blocks, plus 182 and 140 warmup/conditioning requests respectively. All result codes and process exits were zero, with no skips and nominal thermal state. All 42 functional checks inside these processes passed.

### Batching tradeoff

The first completed batch arrives later than a single completed segment:

- Big: p50/p95 133.95/166.63 → 285.99/385.69 ms.
- Directions: 193.00/212.84 → 253.15/340.35 ms.

This measures a completed batch; first_token_seconds is null in every row. It is not the first Voice phrase, TTS onset or UI latency. The optimization applies only to already available Text/OCR segments, with no wait to fill a queue.

Maximum sampled process measurements, MiB:

| Metric | Big scalar → batch8 | Directions scalar → batch2 |
|---|---|---|
| Footprint | 1430.24 → 1585.02 | 558.17 → 574.11 |
| RSS | 558.03 → 559.11 | 572.86 → 588.81 |
| Metal allocations | 1043.77 → 1201.92 | 0.06 → 0.06 |

These measurements are not additive. Sampling may miss a brief peak; this is not whole-application memory or the combined ASR+MT+TTS pipeline. Big requires approximately 155 MiB more process footprint at the selected maximum.

## Batch-size selection

| Discovery series | Three time changes | Drift | Decision |
|---|---|---|---|
| Big 1→2 | −30.767 / −28.061 / −28.585% | −6.608% | Exact gain is inconclusive because of drift; the series is retained and was not repeated to obtain a better result |
| Big 1→4 | −51.319 / −52.942 / −49.713% | +0.071% | Complete byte equality; the condition for proceeding to batch8 passed |
| Big 4→8 | −38.477 / −34.046 / −37.846% | −3.085% | Usefulness condition passed; admitted to a separate direct confirmation |
| Directions 1→2 | −29.523 / −26.511 / −28.460% | −1.455% | One equivalent wording change; selected for confirmation |
| Directions 1→4 | −50.910 / −52.642 / −52.417% | −0.002% | New minor error; the smaller batch was selected |

For one joined Big document, the individual 4→8 control changed by −5.54%, although the aggregate remained within the threshold. No exact gain is claimed for that individual document.

**Directions batch8 was not run:** batch4 failed the predeclared exact-output gate. Big batch8 was admitted by its own successful gate.

The seven discovery and confirmation series total 49 processes, 784 measured requests, 672 warmup/conditioning requests and 147/147 passing checks inside the processes. There were no skips, nonzero measured codes/process exits or non-nominal thermal states.

## Quality and corpus composition

Big uses eight RU↔EN documents that were new at discovery, containing 32 unique segments. Four concatenations of those same segments add shapes of up to eight items, without adding independent examples. Directions uses a separate eight-document EN↔ES/RU↔DE corpus, also with 32 segments. Confirmation repeats the frozen inputs: it is a fresh measurement window, not a new quality corpus. The repeated E00/E03 stress input is not used here.

All Big discovery and confirmation answers were byte-identical. For directions batch2, the only changed segment across all repetitions was:

- Scalar: “Der Sensor auf der oberen Platte zeigt 6,4 Volt.”
- Batch2: “Der Sensor auf der oberen Platte zeigt 6,4 Volt an.”

The meaning, number and measured object are preserved. The shared debatable rendering of a log/register as Zeitschrift is not a new batch2 error. In another example, batch4 changed the correct “Арендованный автомобиль должен быть возвращён” to “Аренда автомобиля должна быть возвращена”; that variant was not selected.

The initial model-assisted comparison was performed before opening the masking table. The full review, mapping and both documents are retained. The subsequent audit checked all 98 complete answers for these two documents and the exact whitelist of the single admitted change. This checks preservation relative to the previous runtime; it does not establish that the original OPUS translations are error-free. No new model or sampler was introduced.

Here, “independent” means a separate recalculation from the retained raw records and receipts. The audit author also prepared part of the harness. It is not an independent blinded quality review or an independent human panel. The earlier masked comparison and its later raw-data audit are distinct activities.

## Implementation and functional checks

TranslationBackend gains an explicit translateReady operation with a sequential fallback; routing and retention forward it through the existing lease. Shared OpusTextSegments plans ready items in their original order, using the existing splitting rules and TranslationWork. Each input is limited to 480 tokens, the total to 960, beam size to 5 and output to 512. Code1 retries only the limited item; successful neighbours remain buffered. Cancellation does not publish the current batch.

Text uses the ready path only without audio and in Text mode. OCR takes at most eight unique ready blocks from the current scene and preserves geometry, cache keys and scene/request guards. Total work is counted once. Native Swift calls the bounded C ABI; the Python worker accepts run_batch with increasing request IDs and the existing cancellation watermark. Automatic model selection and the catalog are unchanged.

- 15 Python contract checks cover input/budget validation before loading, individual EOS/padding/512 limits, order, beam5, cancellation and reuse. Existing scalar Engine methods remain AST-identical to the frozen baseline.
- Real MPS decode: the normal criterion observed cancellation at step3 and returned code2 without text. The same input recovered exactly, with the model load counter remaining 1→1.
- A separate unmodified production worker subprocess checked wire cancellation, queued cancellation, late cancellation, reuse, absence of extra responses and exit0. Its timer does not establish the decode phase.
- Native: 16/16 checks passed for scalar/production/trace parity, reversed order, mixed input/output limits, invalid group/budget, pre-cancel, decode-step3, same-input recovery and unload/reload. The diagnostic library did not participate in performance timing.
- SwiftPM build/typecheck succeeded; 128 existing/targeted tests passed on the first attempt. One new test incorrectly assumed that the application directions catalog was present in SwiftPM. After changing only that test, its targeted retry passed. SwiftPM explicitly checks rejection when the catalog is absent; the positive directions route is tested in the app host. The original unsuccessful log is retained.
- Fresh isolated Mac host: Release build-for-testing and all 7 selected XCTest cases passed, with zero skipped or failed tests. Real Big scalar/ready Text/OCR, six Big directions, CPU direction Swift/C ABI, cancellation, reuse, routing and unloading passed. Ten packaged resources, 28 original/cloned model files and 1,413 host source files were verified. Project, scheme, signing settings and actual signed entitlements match the previously accepted research host. Full app responses and xcresult are retained.

## Reproduction, preservation and limits

Originals remain under .build/translation-continuation-2026-12-01/e05-*. Published text copies replace local paths and the test Mac identifier; evidence-index.json records original and published SHA values separately. Full inputs, outputs, schedules, metrics, control series, preparation diagnostics and decisions are preserved. Weights and builds are excluded from Git.

Before editing production sources, 16 pre-E05 files and commit f1dbf2f were preserved. The native wrapper uses the same verified CT2 4.6/SentencePiece archives, compiler and SDK as E04a; old libraries were not overwritten. The first packaging attempt encountered a missing Headers directory in the CMake build tree. That attempt is retained; the fix affected only the new framework. A subsequent revision, before any probe or timing run, clarified invalid-count clearing and the total token budget. The first native confirmation preparation stopped because its exact-parity check was too strict; the review was then admitted explicitly, with no inference and no changes to the original answers.

Five unrelated modified files are preserved. User models, history and settings are not deleted. Signing settings, accounts, keys and profiles are unchanged; there was no publication, push or production application installation. Physical iPhone, supported OS versions, Store/compatible profiles, full Voice, background execution and OS memory pressure receive separate statuses in E11.

The next stage is E06: first measure the actual CT2 loading share while alternating directions, then compare one versus two resident models only if its admission condition passes.

Application answers retain existing direction-model meaning errors: locks become Burgen (castles), and opening packaging becomes Autopsie. Scalar and batch answers match; functional PASS does not establish error-free model quality.

The isolated sandbox also logged background URLSession/Shortcut and OpenMP temporary-file warnings. Selected offline checks succeeded; this run does not accept background downloads.


The tested native bridge was installed into the normal local Mac slice under Dependencies/build/opus/OpusRuntime.xcframework. Its exact previous framework remains in e05-native-product-install/before-OpusRuntime.framework. The binary SHA matches tested r2; the existing module map is preserved. Nine iOS/Simulator/container metadata files are unchanged. This updates a build dependency; it does not install the user-facing app.

## Evidence

- [Reproduction](REPRODUCE.md).
- [Full series audit](evidence/e05-independent-review.md).
- [App acceptance](evidence/e05-app-tests-r1/acceptance.json) and [full app answers](evidence/e05-app-tests-r1/app-outputs.json).
- [XCTest result](evidence/e05-app-tests-r1/xcresult-summary.json).
- [Local native integration](evidence/e05-native-product-install/receipt.json).
- [Original and published evidence hashes](evidence-index.json).
