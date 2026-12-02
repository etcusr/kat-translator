# Kat translation model and optimization test plan

**English** | [Русский](TRANSLATION_TEST_PLAN.ru.md)

Updated: **2 December 2026**. Active sequential experiment plan based on the [model and runtime review](translation-models-2026-12-01.md). This document defines the work order; results belong in separate dated evidence reports.

**E03–E10 are complete. E10 closed using preserved evidence and the prospectively admitted final100; no new candidate was adopted. The next stage is actual E11 acceptance of the selected combination.**

Resume point and prepared inputs: [current checkpoint](TRANSLATION_CHECKPOINT.md). The remaining route covers applicable E10–E11 work; E03–E09 are complete.

## Current status

<!-- translation-continuation-results:start -->
- **E10 complete.** Hy30 finished the planned final100: 7 processes, 700 measured requests + 14 warmups, zero skips. Both complete reviews froze before disclosure; 156 previous answers matched exactly and 39 new answers were read in full. Across 100 cases, EN→RU major errors are Bn 4 versus Hy30 1; RU→EN is 0/0. On the new heldout20, Bn has 0 and Hy30 1: technical warm-up became physical exercise. The working-set advantage was not confirmed on heldout data. Observed paired slowdowns are +7.740/+13.440/+15.005%, planned drift −4.404%, with an intermediate control spread around −5.34%; the exact slowdown magnitude is inconclusive. Hy30 RSS is about 19.5–19.88 GB versus 5.58 GB; this is neither additive with Metal nor whole-app memory. The candidate is not promoted, based on quality, heldout confirmation and resource cost, not a universal ban on any new major error. NativeLong remains unpromoted after its limited screen. The source-bound Omni sidecar on saved r2 passed independent review while preserving the historical outer failure; 4 wrong-target translations on 2 unique audio inputs retain the negative semantic gate. The new-base-Index-weights rescreen condition is false. Product routes selected in E05–E09 are retained. [E10 report](../benchmarks/translation-e10-conditional-2026-12-02/README.md).
- **E09:** Measured run time justified a separate beam5 versus3/1 experiment. Beam1 was rejected for a new substantial condition error. Beam3 passed working80 and a fixed final100 (50 per direction, including20 preheld cases); two model-assisted reviews found24 shared major-error cases per profile and no new confirmed major/critical errors, with explicit minor tradeoffs. Separate actual Engine.run confirmation gave −9.508/−8.943/−12.517% across three pairs, −0.395% control drift and −10.348% pooled request time. With300 observations per variant, p50 fell222.34→203.92ms and p95 817.95→646.19ms. These are isolated scalar MT timings, not full Voice. Actual functional transfer preserved200 corpus texts/token outputs; cancellation and next requests passed. The fresh Mac application passed4/4 gates with zero skips, observing scalar beams3/5 and ready batch8/beam5; all25511 packaged Python/OPUS files,1413 source/settings inputs and28 model files were preserved. The exact candidate worker is integrated for scalar RU↔EN only. Store/Compatible packaging, combined ASR+MT+TTS, target devices and data-preserving update remain E11; no publication or installation occurred. [Report](../benchmarks/translation-e09-decoding-2026-12-01/README.md).
- **E08:** Fixed Index9B MLX0.32.5/MTP2 profiling completed40 requests with+2.443% control drift; repeated prefix shares19.42/9.79/10.45/24.20% admitted a prototype for3 of4 fixtures. Coupled backbone/MTP cache smoke completed75 requests:67 successful,6 expected cancellations and2 limits; independent audit checked29 actual restores and230 fingerprint records. Eight case specifications contain7 unique texts, including3 new ones. The fresh56-request screen retained exact outputs, but+9.145% control drift makes observed pair deltas−8.779/−11.538/−5.536% inconclusive. Existing-data diagnosis places nearly all drift inside shipping run; cause not isolated. Three cached states hold153.21MiB of arrays; no app peak or reliable amortization benefit is established. Initial import failure remains preserved. Research prototype retained, product unchanged; no automatic expanded/p95 series. [Report](../benchmarks/translation-e08-prefix-cache-2026-12-01/README.md).
- **E07:** Matched-toolchain llama0.6.0→1.1.0 with the same Index9B GGUF/MTP2 passed8 lifecycle profiles,188 named checks/196 native calls,68 strict full-output comparisons, all4 natural2048-token context boundaries and3 upstream rollback/replay tests without skips. All210 timing requests+14 warmups completed, with no changed retained output. Three ordinary pairs+0.160/+2.321/+0.524% at+3.701% drift do not establish a speed gain or precise slowdown. Paired ordinary process footprint fell37.62%, RSS3.09%, Metal10.92%; RS buffer150.75→54.21MiB is separate and none equals whole-app memory. The known12-unit stress still returns11 units; the separate lifecycle long retains all8 entries. Generic unsigned iOS arm64 compile/link passed. Candidate retained for E11 physical target-app memory acceptance; modern Mac MLX and existing iOS llama remain selected. [Report](../benchmarks/translation-e07-llama-gdn-2026-12-01/README.md).
- **E06:** The measured native loading share37.195% admitted a two-direction cache. Standalone three-pair changes were−38.615/−37.097/−37.786% at−1.075% drift; 292 measured+48 warm/conditioning and27 LRU checks passed. Fresh hosted confirmation passed11 functional+7 measured test executions,0fail/skip, with280 measured+42 warm/conditioning requests; three pairs−52.056/−53.400/−52.186%, drift−1.785%, p95 249.89→134.97ms. All322 outputs are exact and preserve the shared time error. Sampled app footprint1007.81→1272.56MiB is an extra264.75MiB, not a saving. Mac uses bounded prepared LRU2, safe injected-pressure trimming and pending-cancellation recovery; iOS remains capacity1 with the shared owner fix. First launch failed before tests because dyld selected a Downloads symlink; unchanged sealed app passed using embedded frameworks first, without permission/signing changes. Real OS pressure delivery, combined Voice, production update and physical devices remain E11. [Report](../benchmarks/translation-e06-residency-2026-12-01/README.md).
- **E05:** Batching with unchanged PyTorch MPS/CT2 CPU4.6 and beam5 passed separate production confirmation: Big −60.95/−61.10/−61.04% with +0.10% drift; directions −26.73/−30.97/−25.50% with +4.31% drift. In total: 49 processes, 784 measured requests, 672 warmups/conditioning and 147 in-series checks. Big outputs are byte-identical; the sole selected directions batch2 change is equivalent, while a new minor batch4 error excludes that variant. Big batch8 conditions passed; directions batch8 was not admitted. Ready Text/OCR, max8/max2 and a 960-token group budget are integrated; Voice/Quick/audio import remain scalar and iOS retains sequential fallback. Actual decode cancel/recovery and fresh 7/7 hosted Mac tests passed; the normal Mac native dependency was updated with its previous framework fully preserved. The first completed group arrives later than one segment; full Voice, OS pressure, production update and physical iPhone acceptance remain separate. Shared baseline OPUS quality errors are retained. [Report](../benchmarks/translation-e05-batch-2026-12-01/README.md).
- **E04b:** E04b and the separate installed-INT8 follow-up completed 54 process blocks, 882 measured requests, 1,052 warmup/conditioning requests and 146 passing functional checks on M1 Max; all requests succeeded with nominal thermal state. CT2 MPS is about 68% faster than CPU float32 on the same Big FP16 artifact, but 33–45% slower than the actual PyTorch MPS Big route and adds a major condition reversal. For directions it is 21–30% slower using new FP16 originals and 105–119% slower using the same installed INT8 artifacts against selected CPU 4.6. Controls are within 5%; directional answers are unchanged. Keep both product routes. All changed Big answers are reviewed; raw whole-input results do not replace app sentence-planner/Voice acceptance. MPS active-decode cancellation remains prepared but is not launched for the rejected backend. [Report](../benchmarks/translation-e04b-mps-2026-12-01/README.md).
- **E04a:** CT2 4.6.0 and 4.9.1 used the same compiler/SDK, INT8 packages, beam5 and four threads. All 266 measured requests succeeded with no changed answers, 28 per-run checks and 54 lifecycle checks passed; the candidate also compiled for generic iOS arm64 without signing. Directional paired time deltas were −1.90/−2.98/−1.55% with −0.74% control drift, below the 10% adoption threshold. Big deltas were −3.34/−5.88/+2.02%, with +7.76% drift making exact speed inconclusive. Keep production CPU 4.6.0; 4.9.1 remains an isolated MPS candidate for E04b. No physical-device or app acceptance is claimed. [Report](../benchmarks/translation-e04a-ct2-2026-12-01/README.md).
- **E03:** Hy-MT3 7B official Q4_K_M completed 416 measured requests and 28 warmups on M1 Max; 16 native lifecycle checks and 11 token/sampler checks passed. Greedy and README sampling at seeds2301/2302/2303 retain three high-confidence major-error cases across 37 ordinary known/new inputs, versus two for Bn; disputed review classifications are retained separately. Stress remains incomplete (11/12 versus 9/12 blocks). Control drift +5.13% makes the exact speed comparison inconclusive. RSS is similar and footprint accounting differs; no whole-app RAM benefit is established. No finalist was admitted to the 100-case/heldout gate, and product runtime/catalog/Auto remain unchanged. [Report](../benchmarks/translation-e03-hymt3-2026-12-01/README.md).
<!-- translation-continuation-results:end -->

- **E00 completed on M1 Max 64 GiB:** the existing standalone Python and frozen dependencies work. Verified Index 9B MLX, Index 2B, modern OPUS Big MPS, legacy Big CPU and four directional CPU packages. E00/E01 and follow-up controls completed 24 measured blocks / 654 requests at nominal thermal state. [Evidence and reproduction](../benchmarks/translation-e00-e01-2026-12-01/README.md).
- **E01 screening and native bridge completed:** MLX/MLX-metal 0.32.5 requires two extension ABI rebuilds and one C++ API adaptation; the three custom/oMLX Metal libraries remain byte-identical. Mean ordinary29 sums across three pairs: 47.26 → 38.54 s (about −18.5%); separate confirmation: −21.6%. B0 drift +3.5%; both versions passed 10 native bridge cases.
- Blind review: 27 ordinary outputs byte-identical and two equivalent wording changes; no new confirmed semantic error on this set. Both versions share a substantial nucleobase error and retain 9 of 12 repetitive stress blocks. Stress remains a quality failure and is excluded from primary timing.
- **E01 integrated into modern Mac build inputs on 2 December:** six isolated hosted tests passed with no skips, including real Swift routing and AppModel translation/cancellation/reuse/reload; model/native/resource/source hashes passed. Bn for modern M1 Mac is MLX/MLX-metal **0.32.5** with the verified E01 extension rebuilds. Immutable B0 **0.32.2** (6587 runtime files) is retained separately. Compatible uses its own **0.32.2** build with a separate 6561-file inventory and passed ten native checks on macOS 27.2.1; it is a distinct artifact from B0. Store, older-OS, physical iPhone and full voice-chain acceptance remain separate. iOS retains its GGUF runtime; arm64 simulator Release and ordinary startup passed. [Integration evidence](../benchmarks/apple-mlx-integration-2026-12-02/README.md).
- **E02 primary greedy screen completed; product integration deferred.** Seven blocks / 210 measured + 14 warmup requests completed, all code 0/nonempty; thermal 0. Two masked reviews found the same count of ordinary inputs with major errors in both models (6–7/29), including three Hy corrections and three new regressions. Observed sums 15.30 → 17.49 s do not establish a speed advantage; +5.94% control drift makes the numerical comparison inconclusive. Sampled RSS/Metal are higher with Hy. Stress: Index 8/12 blocks, Hy 11/12, both incomplete. [E02 evidence](../benchmarks/translation-e02-hymt3-2026-12-02/README.md).
- **E02 follow-up gates not run:** official sampled generation, adjacent OPUS comparison, final 100-unique-case/held-out corpus, new-model lifecycle/voice integration and physical iPhone. The primary screen did not justify promotion to these gates. This does not reject Hy‑MT3 across all configurations/languages. E03 proceeds independently because the shared tokenizer/template adapter works.
- The first OPUS MPS block was slower than four later blocks. Retain initial execution separately and warm the full corpus before E04 steady comparisons; future candidates receive adjacent controls.
- Source baseline: `50c22c5` plus the recorded research harness; four pre-existing changes were preserved. Historical M3 Pro results are context, not M1 controls.

## Execution and decision rules

1. **One substantial variable per experiment.** Runtime version, GPU backend, batching, sampler and new model are separate steps. A new model uses its own correct template; that is a comparison of product configurations, not an isolated weight effect.
2. **Two controls.** B0 is the immutable starting configuration for each device. Bn is the last accepted configuration for the next step. Retain both; compare the final combination with Bn and B0. An unaccepted candidate never becomes the control.
3. **Three levels.** Launch check → compact screening → confirmation of a promising variant and in-app checks. Clear losers do not receive the full expensive cycle.
4. **Isolated execution.** Separate environments/result directories, pinned versions and hashes. Preserve existing packages, preferences and history. An experiment may legitimately end without a product change.
5. **Sequential load.** Only one heavy test runs on a device at a time. Adapter preparation, analysis and review can run in parallel; competing GPU jobs invalidate a comparison.
6. **Explicit decisions.** End each step with: accept for a stated scenario/platform, reject, defer with a return condition, or inconclusive. CLI success is not application readiness. Publishing and release are separate tasks.

## Experiment queue

This is the main route. If hardware access or a shared loader blocks a step, record the blocker and run an independent next step. Rejection of one model does not automatically cancel other sizes.

| Step | Experiment | Control and checks | Completion condition |
|---|---|---|---|
| **E00** | Environment and fresh baseline | Check shipped environments; restore only the required harness with existing pins. Record configurations, weights, corpus and measurements on the current Mac | Existing Index 9B, Index 2B and required OPUS paths are reproducible; unavailable paths have explicit blockers |
| **E01** | **MLX core 0.32.2 → 0.32.5** | Index 9B, unchanged weights, MTP2, mlx-lm, omlx and shader sources. Pure wheel swap failed ABI smoke; separately recorded B1 rebuilds two extensions and adapts one C++ getter | Verify ABI/kernels, complete outputs, cold/warm behavior and practical effect. Required companion upgrades form a separate configuration |
| **E02** | **Hy-MT3 1.8B Q4_K_M** | Correct tokenizer/template/EOS; try the existing llama runtime first. Compare with Index 2B and OPUS on shared supported directions | Decide on the compact model using quality, complete latency and memory; a promising variant receives phone checks |
| **E03** | **Hy-MT3 7B Q4_K_M** | Same method. Main product competitor is the actual Index 9B configuration, including Mac MLX+MTP2 | Determine quality/resource advantages. Run even if 1.8B loses, provided the shared adapter works |
| **E04a** | CT2 4.6.0 → 4.9.1, CPU | Same INT8 weights, beam5 and singleton requests. Check C++ API, mobile builds and the custom cancellation patch in affected variants | Separate version effects from GPU effects; cancellation and the next request work |
| **E04b** | CT2 MPS on Mac | Within 4.9.1 compare CPU/MPS with the same FP16 artifact and record resolved compute_type. Then compare product configurations with current CPU INT8 and PyTorch MPS | Decide separately for OPUS directions and OPUS Big. Big already has a GPU path and is not a CPU baseline |
| **E05** | OPUS sentence batching | Fixed selected runtime; batch 1/2/4, then 8 only if useful; total token cap and beam5 | Faster long Text/OCR with order, completeness, individual limits, progress and cancellation preserved. The first Voice turn never waits for a batch to fill |
| **E06** | Keep two CT2 directions resident | Alternate A→B/B→A with one versus two loaded translators. First measure loading's share of time | Switching savings justify RAM; unloading and memory pressure work. Mac PyTorch already retains both directions |
| **E07** | llama.cpp 1.1 and GDN replay | Same GGUF; platform profile: iOS MTP2, Android MTP1. Check API, Metal/Vulkan, recurrent state and scoped Mali settings | Measure whole-application memory; state remains correct after accept/reject/cancel. A Mac experiment does not itself justify replacing MLX |
| **E08** | Index prefix cache | Only if profiling shows material repeated-prefix cost. Exact cache key and complete coupled model/MTP state | Practical benefit; language/glossary changes and previous text do not contaminate output. If cost is small, defer without implementation |
| **E09** | Additional parameters | Follow a measured bottleneck: OPUS beam5 versus 3/1; batch/token budget; context/limits; threads/offload. One factor at a time | Independent quality/latency checks. Do not mix with E04/E05 or enumerate every combination |
| **E10** | Conditional new capabilities | Hy-MT3 30B-A3B, NativeLong and Omni: separate entries below | Run only when the entry condition is met, each with its own control |
| **E11** | Selected combination acceptance | Check interactions, the actual application and target devices; compare with B0 | Record accepted platforms/scenarios, limitations, data preservation and rollback |

### Entry conditions for additional models

| Candidate | Return condition | Required evidence |
|---|---|---|
| **Hy-MT3 30B-A3B Q4** | After 7B, if important quality errors remain and a separate Mac quality profile is useful | Improvement justifies added RAM, roughly 19.5 GB of downloaded weights and latency. 3B active parameters do not imply 3B-model storage/RAM |
| **Index NativeLong** | Long documents are needed and the exact language direction is confirmed | Better completeness, coherence, terminology and resource use than current chunking. Published zh↔en/zh↔ja results do not establish long RU↔EN performance |
| **Index Omni** | Kat has a useful image/speech scenario in its declared directions | Better quality and end-to-end time than existing OCR/ASR→MT. Ordinary text scores do not prove this; Russian speech is not assumed |
| **New base Index / new Hy artifacts** | Actual weights change or a usable official runtime/artifact appears | Check revision/SHA, compatibility and license, then compact screening. A card/tag change without weight changes does not trigger a repeat benchmark |

Start Hy-MT3 with official GGUF Q4_K_M. Q8/FP16 or a separate MLX conversion is justified only by a specific question, such as isolating a quantization error or testing a promising Mac backend. It is a new experiment, not a silent artifact substitution within a comparison.

If the current llama cannot load Hy-MT3, identify the cause first. Necessary runtime compatibility work may be pulled forward from E07: use a separate candidate, repeat the Index control on it and account for runtime and model changes separately. This does not accept the entire llama upgrade.

## First working step E00

1. Check Git, local changes, free space, OS and toolchain. Do not upgrade production pins to restore an old research environment.
2. Check standalone Python and frozen runtimes from the build profiles. First try an isolated harness using those runtimes. If necessary, create a separate environment from pinned dependencies; do not automatically restore Homebrew or change global `xcode-select`. A process-specific `DEVELOPER_DIR` is sufficient for Xcode selection.
3. Verify actual availability of Index 2B/9B, MLX MTP and chosen OPUS packages, their revision/SHA, templates, precision and settings. File inventory does not replace loading a model.
4. Inspect existing corpora and harnesses. Adjust obsolete host paths only in a new isolated copy; preserve historical evidence. Use synthetic or otherwise authorized test inputs.
5. Run a small load/output/cancellation check, then control series. Distinguish a new process, first request with kernel compilation, and steady warm execution.
6. Save the E00 report with reproducible commands, environment manifest and full results. Proceed to E01 after the control stabilizes. Mark readiness separately for each backend; one working path does not establish the others.

**Confirmed environment locations to inspect:**

- `Dependencies/build/macos15/StandalonePython/python` — standalone Python for direct Mac builds.
- `Dependencies/build/macos-store-python/3.11.17-no-tls-v1/python` — Store-profile Python.
- `Dependencies/build/index-mlx/IndexPython` and `Dependencies/build/opus-gpu/OpusPython` — frozen runtimes.
- `.build/mac-index-mlx-mtp/venv/bin/python`, `.build/pair-mt-env/bin/python` — old research links to bypass or restore. These paths are not verified launch commands.

Reuse starting points: [Mac runtime comparison](../benchmarks/mac-index-runtime-2026-10-22/README.md), [Index quantization](../benchmarks/index-quantization-2026-10-21/README.md), [compact models](../benchmarks/compact-pair-models-2026-10-13/README.md), [iOS MT options](../benchmarks/ios-mt-options-2026-10-17/README.md). Verify executable commands on the new host before collecting measurements.

### Existing tools and required adaptations

| Repository path | Role in this plan | Check or adaptation before execution |
|---|---|---|
| `scripts/research/mac-index-runtime/bench.py` | GGUF/MLX loading, full request and memory | Explicit `index` / `hymt3` prompt profiles, pinned token boundaries, seeds, full UTF-8 outputs and count/run/total; GGUF first_token is a native prefill metric |
| `scripts/research/mac-index-runtime/opus_bench.py`, `run_series.py`, `analyze_series.py` | OPUS CPU/MPS, sequential execution and strict analysis | Ready: full-request timing, exact coverage, thermal and SHA gates; OPUS seed N starts at N+1. Before E06 replace the direction-change proxy with a real load/cache event |
| `scripts/research/mac-index-runtime/prepare_mlx_candidate.py` | Isolated MLX and extension preparation | Explicit immutable 0.32.2 `--baseline-runtime`, fresh `--candidate-root`, read-only preflight, protected B0/B1; ABI smoke is separate from inference |
| `scripts/research/mac-index-runtime/native_mlx_smoke.c` | Production C bridge and embedded Python | B0/B1 headless M1 checks passed. This harness does not cover Swift routing, GUI or app sandbox; separate [hosted acceptance](../benchmarks/apple-mlx-integration-2026-12-02/README.md) passed Swift routing and sandbox checks. Manual GUI interaction remains untested. |
| `scripts/research/index-quantization/corpus.json` | 30 existing RU↔EN cases | Record SHA; analyze the repetitive stress case separately from the 29 ordinary cases |
| `scripts/research/index-quantization/run.py` and `Memory.mm` | Manifest and footprint/RSS/Metal examples | Original runner uses GGUF without MTP and is not the current Mac MLX/MTP2 baseline. Periodic memory sampling may miss a short peak |
| `scripts/research/mac-context-terms/corpus.json` and `corpus_runner.py` | 8 synthetic documents/dialogues, long text and chunk boundaries | RU→EN only. Replace `runner.py`'s hard-coded old installed MLX package location with an explicit argument |
| `scripts/research/mac-index-runtime/build.sh` | Isolated build of the current native runtime | Checks exact llama commit `d812350…`; E07 needs explicit adaptation rather than silently replacing vendor |
| `scripts/validation/test_index_mlx_runtime.py`, `test_index_mlx_streaming.py`, `test_opus_gpu_worker.py` | Worker contract regressions | Do not replace performance or semantic evaluation |
| `tests/benchmarks/IndexMTPIntegrationTests.swift`, `ArticleDeviceBenchmarkTests.swift`, `VoiceOriginalIntegrationTests.swift`, `VoiceAutoRoutingIntegrationTests.swift` | Later app/device acceptance | Check fixture applicability and target-device availability before execution |

Existing corpus hashes: 30 cases — `99e71314dbb2aa3080839b80e60a6d16d94bb33f0b59300cbadc3fb16172bf03`; 8 documents — `b222587a186002cf562e359755561f8a223e859a29fa4a79422b0f9c59550e69`.

Old `mt-smoke.py` is tied to TranslateGemma; `pair-mt-screening.py` uses CPU/beam4, an absent expected corpus and historical outputs. Do not use them as generic new-model/CT2 checks. E00 located and verified Index 2B and restored pinned MLX/OPUS GPU packages in separate research directories. Use captured manifests and explicit paths; verify availability separately on other devices.

## Shared test protocol

### Corpus and quality

| Level | Scope and purpose |
|---|---|
| Launch check | 8–12 cases: short/long text, both directions, another language, special characters, EOS, cancellation and the next request |
| Compact screening | Existing 30 fixed RU↔EN cases and known failures of earlier models; add missing critical categories and 6–8 composite Text/OCR scenarios |
| New-model/decoding confirmation | Expand to 100 unique RU↔EN cases, 50 each way; reserve 20 before final evaluation. Retain the original 30 where provenance and content are suitable |
| Other directions | Technical checks for the actually declared route matrix and separate semantic evaluation of priority pairs. OPUS follows its catalog, not every combination of 35 languages |

These were the original corpus targets. E09 has now executed and reviewed all100cases, exposing its original heldout20. Hy30 has completed separate working80 and final100 with a prospectively heldout20, disclosed only after admission and both frozen reviews; see the current checkpoint. For a compatible runtime upgrade with matching outputs, use the original set, targeted affected-path scenarios and review every changed answer. Full expensive confirmation is for finalists and decoding changes. All100 Hy30 sources are now known.

Required categories: negation/conditions; modality; time expressed in words; numbers, dates, units and ranges; names and participants; terminology/glossary; omissions/additions/repetition; lists and OCR line breaks; context limits and preservation of the final sentence; instructions inside source text; independence of successive requests.

After RU↔EN, include supported UK/BE directions, several other languages and 2–3 direct pairs without English. Package availability and quality are separate statuses. A few examples do not validate 35/102 languages; where confident semantic evaluation is unavailable, state “technically checked; quality unconfirmed.”

Evaluate anonymized A/B outputs and reveal models afterwards. Retain source text and full output; classify critical, substantial and minor errors, with style preference separate. Summarize cases with errors and wins/ties/losses per direction, not just an overall score. Automated number/repetition/completion checks help find defects and must allow legitimate formatting. Available BLEU/chrF/COMET and LLM judging are supporting evidence; decisive semantic differences are checked against the source.

### Comparable configurations

- Runtime A/B fixes weights/SHA, quantization, tokenizer/template, language/glossary, beam/sampler/seed, limits, chunking and the platform's MTP profile. Review changed outputs; byte equality is not required between different models.
- For new models use the same **source text**, fitting both configurations. Do not artificially match token counts across tokenizers. Start with current product context limits; long-context operation is a separate experiment.
- Predefine Hy-MT3 recommended-sampler and greedy variants. Select a profile on the development portion; test a stochastic finalist with three fixed seeds. Never compare its best of several answers with one control answer.
- First compare CT2 CPU/MPS with the same FP16 artifact and record resolved `compute_type`. If CPU uses FP32, this compares backend and precision rather than a pure GPU effect. PyTorch comparisons require the same source checkpoint, tokenizer and beam5. Expanding INT8 weights to FP16 does not restore original precision.
- First compare MT on identical prepared OCR/ASR transcripts. Check the full image/audio pipeline separately to identify which stage caused a change.

### Time, memory and stability

The current harness field `first_useful_seconds` is the first nonempty partial callback, which may be part of a word. It does not measure a completed useful phrase or audible TTS onset.

Measure complete-translation latency, first useful fragment, model loading, first/subsequent warm requests, p50/p95, peak memory, direction switching, cancellation and a sustained series. Voice additionally measures end of input speech to audible TTS and a separate prepared-transcript case. A shorter answer caused by missing text is not an acceleration.

Minimum comparison: one warm-up, three paired A/B blocks with alternating order, control at the start and end. Keep power conditions and competing load comparable on a device; record thermal state. A new process does not imply a cold filesystem cache. Kernel compilation is separate from steady warm execution.

If the control drifts by more than roughly 5%, or the difference is comparable to noise, mark the result inconclusive. After addressing a concrete cause, repeat only the affected comparison. An interactive finalist needs roughly 100 completed requests per variant for p95; p95 from 30 cases is preliminary. Repetition improves latency estimates, not the number of independent quality examples. Confirm a finalist in a separate session.

Record process/application RAM and available GPU metrics separately; do not double-count unified memory. Savings in an internal buffer are not whole-app savings. Tokens/s is diagnostic; cross-tokenizer decisions use full time for the same source text. Assess energy/battery only with available measurement tools; do not promise battery benefits without evidence.

## Working acceptance criteria

These numbers are preselected decision guidelines, not performance guarantees. Refine scenario-specific budgets after E00 and before viewing candidate results.

| Goal | Criterion |
|---|---|
| Speed | Repeatable improvement of roughly 10% or more in the primary latency metric; retain a 10–15% guideline for a substantial backend migration. A small compatible update may justify a smaller gain or a confirmed fix; record the reason |
| Memory | Aim for at least 15% lower measured application peak or resolution of reproducible memory exhaustion, with quality and interactivity preserved |
| Interactivity | For a speed optimization, reject repeatable p95/first-voice-phrase regressions above roughly 5% beyond noise. Record an absolute millisecond budget after E00 |
| New model | For a quality profile, fewer substantial errors in required directions. For a speed/RAM replacement, non-inferior quality under a preselected criterion, no new critical regressions and confirmed resource gains. Confirm the decision on held-out cases and seeds; state scope and cost. A slower quality profile does not automatically become the voice default |
| Correctness | A new confirmed critical regression in the required set blocks an optimization. A new model needs a fix or an explicit application-scope restriction; stylistic wins cannot compensate |
| Tie or noise | Benefit unconfirmed: keep the current configuration. Do not expand tests indefinitely to search for a small advantage |

Crashes, NaNs, endless generation, hidden truncation, broken cancellation or contamination of the next request cannot be offset by average speed. If benefits exist only on one platform or pair, limit the decision to that scope.

## Application checks and integration

Run a short in-app check immediately after local confirmation of a promising change. E11 validates the selected combination; individual gains cannot simply be added together.

- **Mac:** actual MLX/llama/CT2/PyTorch paths; cold launch, sustained session, Text/Voice/OCR, model/direction switching. For a shipped change check affected direct/Store/compatible profiles and list unverified OS versions.
- **iPhone/iPad and Android:** separate measurements on physical devices available for the task. Simulator checks cover interface/logic, not phone speed or RAM. Keep iOS MTP2 and Android MTP1 profiles distinct.
- **Lifecycle:** cancellation during load/generation, no late output, next request, background/return, unload/reload, memory pressure and ASR+MT+TTS coexistence. GDN needs accept/reject/cancel and restored-state/output comparison against ordinary non-MTP decode with the same weights and greedy settings; prefix caching needs language/glossary changes and exact keys; batching needs output order and individual EOS/limits.
- **Routing and data:** use explicit candidate selection first; change Auto only after a separate evidence-based decision. Check supported languages, offline behavior, package hashes/sizes/license notices, download progress and historical model IDs. An in-place update preserves models, preferences and history without re-downloading unchanged weights.
- **Recording:** a small separate commit for an accepted change, updated locks/catalogs/instructions and both language versions of affected documentation. Rollback switches runtime/configuration without deleting data. A report and local commit are not publication.

## Retained items without automatic retesting

Earlier Index IQ4_XS/Q4_K_S/Q3_K_M, replacing Mac MLX with shared llama, iOS MTP depth 1/3/off and Q8 KV, neighboring-chunk context, old NLLB/Tower/EuroLLM/Hy-MT2/TranslateGemma, and Android OPUS Vulkan remain **“repeat only with a new reason.”** Reasons include new weights, a fix for a specific runtime defect, a new target platform or changed requirements. Evidence and links are in the [previous-experiments section](translation-models-2026-12-01.md#8-какие-прежние-эксперименты-не-стоит-повторять-без-нового-основания).

## Result record for each step

Create a dated directory in `docs/benchmarks/` with a concise README and small sanitized CSV/JSON files; keep large weights/builds outside Git. Include:

1. Hypothesis, primary scenario and preselected criterion.
2. B0/Bn/candidate, revision and local differences, model/revision/SHA, runtime, parameters, hardware class/OS and commands.
3. Corpus version and seeds; complete authorized inputs/outputs or local artifact references; all failures, timeouts and unsuccessful attempts.
4. Per-run metrics, variation, control drift, semantic differences and verification limits.
5. Scoped decision, commit reference and next step. Deferred items require a return condition.

Update this plan's short status and evidence link after each step. A step without measurements is not marked completed.

## Basis and primary sources

- [1 December project review](translation-models-2026-12-01.md) and [artifact snapshot](translation-models-2026-12-01.sources.json).
- [MLX releases](https://github.com/ml-explore/mlx/releases), [small-row quantized matmul](https://github.com/ml-explore/mlx/pull/4787), [custom kernel cache](https://github.com/ml-explore/mlx/pull/4568).
- [Hy-MT3 artifacts and settings](https://github.com/Tencent-Hunyuan/Hy-MT3).
- [CT2 4.9.1](https://github.com/OpenNMT/CTranslate2/releases/tag/v4.9.1), [hardware support](https://opennmt.net/CTranslate2/hardware_support.html), [precision](https://opennmt.net/CTranslate2/quantization.html), [batching](https://opennmt.net/CTranslate2/performance.html).
- [llama.cpp 1.1](https://github.com/ggml-org/llama.cpp/releases/tag/v1.1.0), [GDN replay](https://github.com/ggml-org/llama.cpp/pull/31669), [Index](https://github.com/bilibili/Index-Translate).

Official results motivate candidate selection; acceptance in Kat depends on the project's own checks in this plan.
