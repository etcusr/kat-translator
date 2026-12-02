# E07 — llama.cpp / recurrent-state replay screen

[Русский](README.ru.md) | English

Research on 1 December 2026, Apple M1 Max 64 GiB. **Decision: defer promotion of the candidate runtime into the product; preserve it for E11 target-app and physical-iPhone memory acceptance.** The lower process footprint is a promising result. This screen demonstrates neither a speed gain nor a quality correction. Modern Mac keeps the accepted MLX path, and iOS keeps its current llama.cpp/Metal/MTP2 path until the target-device gate is completed. A broad source/vendor update is not justified by these Mac native-process measurements alone. See the [timing audit](evidence/review/timing-independent.json), [state review](evidence/review/state-trace-review.json), and [screen decision](evidence/primary/screen-decision.json).

## Fixed comparison and provenance

This is a comparison of two complete llama.cpp versions with the same model, wrapper inputs, prompt/sampler and generation profile. It does not isolate a GDN change, and it does not compare the candidate against the modern Mac MLX Bn.

| Input | Baseline | Candidate |
|---|---|---|
| llama.cpp | 0.6.0; `d81235049384534c167caea52b85a694f6103d14` | 1.1.0; `171527522610996f5f0acf12334e185156ca8f44` |
| Build used | Fresh baseline static build and wrapper | Pinned candidate static archives; refreshed wrapper |
| Mac toolchain | AppleClang 21.0.0.21000401; MacOSX 27.2 SDK; arm64; deployment 14.0; Release | Same |
| Execution | 4 threads; 99 GPU layers; flash attention; context 2048; batch 512; ubatch 128 | Same |
| Timed path | MTP2, target `n_rs_seq=2`, draft 0 | Same |

Both use Index-Translate-9B Q4_K_M, revision `d01404384ba429b93f5f63d43573812d103b5bcd`, 5,780,090,304 bytes, SHA-256 `9cc6758b0007f4cbf42ea3400768cbff91ae74ef8d640e467158348426d33713`. Metal and BLAS are enabled; OpenMP and native CPU tuning are disabled; the Metal library is embedded. The candidate archive/source receipts establish its identity: the inherited `7539b10` build banner is not its llama.cpp revision. The audit checked small input/source/receipt pins and recorded runtime metadata; it did not reload models or rehash large model/archive/library files. See [input pins](evidence/primary/input-pins.json), [runtime pins](evidence/primary/runtime-pins.json), [baseline receipt](evidence/primary/baseline-build/build-receipt.json), and [candidate wrapper receipt](evidence/primary/candidate-wrapper-refresh/build-receipt.json).

## State correctness and recovery

All **8 profiles** completed: old/new × target-only/MTP2 × ordinary/trace. They contain **188 named checks, 196 distinct native API requests, and 68 exact full-output comparisons**. The requests returned 140 successes, 28 expected limits and 28 expected cancellations. Four repeated `guard_result` records refer to existing guard invocations and are excluded from the request count. All 68 comparisons match; no old/new state-correctness difference was observed. Functional text is decoded as strict UTF-8 without stripping. See the [final profile audit](evidence/review/summary-after-08-profiles.json).

The four trace profiles exercised a **natural 2048-token context boundary**: 1420 prompt tokens + 628 output-budget tokens, expected code 1, empty final C output and no watchdog. The separate four-token diagnostic budget guard also passed; it is not counted as natural context coverage. The new long lifecycle input has 605 prompt tokens and crosses the 512-token prefill batch. All four fresh references preserve all eight numbered entries in the same complete 2502-character translation; all eight same-input recoveries after prefill/partial cancellation exactly match those references. See [natural context coverage](evidence/primary/natural-context-coverage.json) and the [semantic review](evidence/review/semantic-review.json).

Cancellation covers pre-cancelled work, cancellation between successful prefill batch returns, and cancellation after an observed partial output. Cancelled final C output is empty, with no watchdog or observed late partial mutation after return. A separate partial snapshot may remain nonempty but stable. The prefill hook is between batch API calls, not inside a Metal kernel. Reuse after cancellation/limits and unload/reload pass; these diagnostic timings do not establish device cancellation latency or user-visible streaming behavior. See the [state review](evidence/review/state-trace-review.json).

### Observed replay paths and upstream checks

Old and new MTP traces each contain **943 verification rounds**, 1510 accepted and 370 rejected tokens: 601 full-accept, 310 partial-accept and 30 zero-accept rounds, plus two rounds with no draft tokens. Natural accept/reject branches were observed without forcing token choices. The reported recurrent-state buffer decreases from **150.75 to 54.21 MiB**, a rounded allocation difference of **96.54 MiB**; the candidate log explicitly reports two replay states. This allocation is distinct from the process counters below. See the [trace evidence](evidence/review/state-trace-review.json).

The candidate upstream tests `rollback`, `rollback_bound` and `replay` pass: **3 passed, 0 skipped, 0 failed**. They cover restored logits, rollback bounds and multisequence replay with dirty-fill patterns, using test-specific `n_rs_seq=8`/context overrides. They complement the product-profile checks; they do not establish an old/new upstream-test correction. See the [upstream verdict](evidence/primary/upstream-state-verdict.json).

## Fresh paired timing screen

Seven fresh processes follow **B1, C1, C2, B2, B3, C3, B1-end**, with paired case orders and two warmups per process. The known corpus contains **29 ordinary inputs and one repeated synthetic stress input**. There are **210 measured requests (203 ordinary + 7 stress), 14 warmups, 224 completed requests total**. All processes exit 0; all timing requests return code 0; thermal states remain nominal (0), without thermal waits. Model loading and warmups are excluded from request timing. See the [independent raw recomputation](evidence/review/timing-independent.json).

Positive deltas mean longer candidate time; they are observations, not precise slowdown claims.

| Pair | Ordinary total-time delta | Stress total-time delta |
|---|---:|---:|
| B1 / C1 | +0.160% | +0.305% |
| B2 / C2 | +2.321% | +1.347% |
| B3 / C3 | +0.524% | +1.884% |

Ordinary control drift is **+3.701%**. The observed pair differences are comparable to this drift/noise: no speed gain is demonstrated, and the ≥10% speed-improvement gate is not met. Nine individual ordinary cases exceed 5% control drift, so their exact case-level speed differences must not be claimed. Per-case precision also requires the overall drift gate. The 87-observation screen was not expanded into an acceptance series before target-app memory validation.

| Pooled paired ordinary requests | Baseline | Candidate |
|---|---:|---:|
| Completed requests | 87 | 87 |
| Full-request p50 | 0.846234 s | 0.872072 s |
| Full-request p95 | 5.052304 s | 5.176271 s |

Percentiles use nearest rank. **p95 remains preliminary: 87 observations per variant, below the 100-request acceptance threshold.** Full request time is input counting + native run. Native first-token timing is relative to that native run; this harness has no partial delivery/first-useful-output measurement and provides no TTS latency claim.

All 30 known saved responses are equal across the seven blocks and stable within each variant. Timing equality applies to the complete saved text after the existing UTF-8 replacement decode and `strip()`; it does not assert raw C-buffer byte equality or preservation of edge whitespace. Functional strict-UTF-8 comparisons are separate. Complete outputs, orders, timing arithmetic and pins are retained in the [timing audit](evidence/review/timing-independent.json).

## Process memory: promising, with a target-app gate

These are maxima over the three paired blocks' ordinary requests, excluding the final drift control. Sampling is every 100 ms plus request boundaries.

| Separate counter | Baseline | Candidate | Change |
|---|---:|---:|---:|
| Sampled process footprint | 534,631,896 B (509.86 MiB) | 333,501,816 B (318.05 MiB) | **−37.62%** |
| Sampled resident memory / RSS | 6,351,110,144 B (6056.89 MiB) | 6,154,993,664 B (5869.86 MiB) | −3.09% |
| Reported Metal allocation | 6,087,475,200 B (5805.47 MiB) | 5,422,481,408 B (5171.28 MiB) | −10.92% |

Footprint decreases in every pair: −37.62%, −37.12%, −34.46%. Including stress in the paired maxima gives −37.52% footprint. The separately recorded process-lifetime RSS peaks are 6,351,175,680 → 6,155,059,200 B (−3.09%); they are not instantaneous RSS measurements. These counters are not additive. See the [memory values and per-block evidence](evidence/review/timing-independent.json).

The **191.81 MiB sampled footprint reduction** is meaningful evidence for further acceptance; it must not be reduced to the 96.54 MiB recurrent-buffer change alone. The comparison changes the complete runtime version and does not establish a causal decomposition. These measurements belong to the native harness process, not the whole Kat app, combined Voice workload, or a physical iPhone. The modern Mac default is MLX, so this native-process result does not justify replacing that default.

## Content review and its limits

Runtime identities were known during this review. “Independent” refers to a separate standard-library recomputation of saved raw evidence, not a blinded quality study or a fresh inference reproduction.

The eight new short functional inputs cover negation, conditions, numbers, 07:30, participant roles, list structure, Unicode and the final sentence. The limited review found no material semantic error in those eight outputs. The new 605-token lifecycle input preserves all eight numbered entries and their quantities, instructions, roles and deadlines. These inputs are kept separate from the known timing corpus. See the [full semantic evidence](evidence/review/semantic-review.json).

**The known stress input is incomplete under both versions.** `mtp-synthetic_long_ru` contains 12 identical four-sentence units; all seven saved outputs contain exactly 11 translated units despite return code 0. The source and output were reconstructed exactly from their respective units, so this is not merely a length heuristic. One whole unit is omitted; retained units preserve the 20/10 books, locations and opening time. This is a shared omission, not a new candidate regression or a quality correction. It is also separate from the complete new long lifecycle fixture. The remaining 29 known ordinary outputs were checked for equality/stability, not all semantically re-scored; equality does not imply error-free translation.

## Generic iOS result and return condition

The candidate standalone C ABI **configures, builds, links and passes platform inspection for iOS arm64**, minimum iOS 18.0, SDK 27.2. The receipt reports `generic_ios_compile_and_link_passed`; all four commands exit 0. No signing identity was used, no Xcode project setting was changed, and no installation or physical-device run occurred. This is not Swift/app/package/device acceptance. See the [iOS receipt](evidence/primary/ios-generic/receipt.json).

Retain the candidate and its pinned evidence for E11. Promotion requires a useful memory reduction in the actual target app on the relevant device, while preserving state/cancellation behavior, output quality, latency and resource limits. E11 must recheck physical-iPhone access and local coordination. Until that acceptance exists, the product runtime remains unchanged by E07; independent E08–E11 work can continue under its own admission conditions.
