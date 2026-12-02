[English](README.md) | [Русский](README.ru.md)

# E08 — prefix profiling and a complete-state cache prototype

## Decision

**The profiling condition was met, the research prototype passed its functional smoke, and the timing screen is INCONCLUSIVE. Product integration is deferred.** The accepted Mac Index 9B worker remains unchanged. The observed warm-hit differences are comparable to the **+9.14494%** beginning-to-end control drift, which exceeds the 5% threshold. This result does not establish a precise speed gain, a reliable break-even reuse count, or an always-cache policy.

The single permitted diagnosis of existing results found the drift inside the ordinary shipping `Engine.run`; no concrete repairable cause was isolated. The original controls remain authoritative. There is no expansion to 111 observations or p95 acceptance on this evidence. Revisit only with a stable control or a new, isolated reason that justifies another experiment. [Timing audit](evidence/review/author/cache-screen-independent.json) · [Drift diagnosis](evidence/review/author/screen-drift-diagnosis.json)

## Preserved sequence and scope

| Attempt | Translation API requests | Result |
|---|---:|---|
| Profile r1 | 0 | Failed after model load: the helper imported the bundled legacy worker, whose Engine has no `_prefix`. No prefix result or gate follows. |
| Profile r2 | 40 | 4 shipping anchors + 8 warmups + 28 measured requests; the conditional profiling gate was met. |
| Complete-state smoke | 75 | 67 successful completions, 6 expected cancellations, 2 expected limits; functional evidence supported by a separate reviewer. |
| Cache timing screen | 56 | 28 measured + 28 conditioning requests; completion/parity passed, speed inconclusive. |

This is **171 API requests**, with every attempt and full response preserved. The eight smoke case specifications contain **seven unique source texts**: the four profile inputs, three newly added texts, and one existing text with a changed glossary. These are declared synthetic profiling/state fixtures, separate from the existing 29 ordinary quality cases. Repeating them does not create new quality examples. [Profile r1 raw](evidence/profile-r1/results.jsonl) · [Profile r2 raw](evidence/profile-r2/results.jsonl) · [Smoke raw](evidence/cache-smoke/results.jsonl) · [Screen raw](evidence/cache-screen/results.jsonl)

All model execution used the M1 Max 64 GiB and the accepted Bn: Index 9B, MLX/MLX-metal 0.32.5, the verified extensions and MTP2. The model was resident during each experiment. Preflight model/runtime verification warms filesystem caches; these are not cold-storage load measurements. The original 1536 input-token and 2048 context limits, greedy generation and prefill size 512 remained authoritative, including on cache hits.

| Frozen source | SHA-256 |
|---|---|
| Failed profile helper r1 | `b794a11d62e9cb1124b26756e9ef69dc807e5898b2e39802e42df3ad17980617` |
| Corrected profile helper r2 | `6050aafedc2ba557770c52e79ce44c380cb4181683b244019e75813a401c26cf` |
| Complete-state research helper | `24ba94003ea0888058ee32c69c73560d9dcfabd3d7d7312c478bcb5920d83190` |
| Accepted source worker | `df570e92c066b84de239e2079f28c56957195e1cbb610bc84b593b10c596fe3c` |

The r2 repair put the accepted source-worker directory before the bundled runtime and verified the worker/glossary import origins, hashes and actual API before Engine construction. Production worker/runtime bytes were unchanged. Eleven source-only repair checks passed; the cache preparation subsequently passed 21 source checks and an architecture review. These are source checks, not model executions. Full model/runtime/tokenizer/source pins and schedules are retained in the [profile plan](evidence/profile-r2/predeclared-plan.json), [cache plan](evidence/cache-screen/predeclared-plan.json), [repair receipt](evidence/review/author/source-repair-r2.json), and [frozen preparation](evidence/preparation/freeze-manifest.json).

## Profiling condition

Profile r2 compared the full input with exact segmentation at the reusable prefix boundary, using the same full input token IDs. Four unmodified worker calls anchored the output. The seven measured blocks retained three pairs and a final control.

| Fixture | Prefix / full input tokens | Full median, s | Fenced prefix median, s | Prefix component share | Case control drift |
|---|---:|---:|---:|---:|---:|
| EN→RU short | 21 / 44 | 0.625247 | 0.121414 | 19.42% | −0.54% |
| EN→RU detailed | 21 / 76 | 1.281504 | 0.125478 | 9.79% | +4.29% |
| RU→EN detailed | 21 / 82 | 1.203080 | 0.125724 | 10.45% | +1.76% |
| RU→EN glossary | 48 / 89 | 0.889058 | 0.215114 | 24.20% | +2.83% |

Aggregate drift was **+2.44277%**. The first, third and fourth fixtures met the ≥10% investigation condition in all three pairs; the EN→RU detailed fixture did not. All 12 paired raw/output-token comparisons were exact. All 36 instrumented signatures were stable by case; the anchors matched, and all 36 structural priming/phase checks passed. The separate standard-library audit passed 867 arithmetic/structural assertions, not 867 model tests. [Profile audit](evidence/review/author/profile-independent.json)

The fenced prefix component includes native admission, bookkeeping and synchronization. It is neither a strict upper bound on a reusable cache saving nor a first-token/TTS latency. The profile did not copy or restore tensors; that required the next experiment.

## Complete-state prototype and functional evidence

The prototype uses the pinned runtime's existing MTP prefix sidecar and captures an atomic, exact-prefix pair: backbone attention state plus convolution/recurrent state and metadata, together with the MTP head cache, pending hidden state, offsets and request/UID transfer. It never saves source state beyond the prefix. A scoped prompt wrapper restores the original method and ownership state in `finally`; the ordinary shipping control uses its original worker path.

The exact key binds model/runtime/quantization and worker identity, generation/MTP policy, target, template, actual effective prefix token IDs, declared glossary, relevant environment and Engine epoch. Source text outside the prefix is excluded. Unknown cache shapes/attributes or stale/missing state fail closed into a recorded uncached primed fallback. Full-input limits remain in force. The research store is bounded to **four entries / 256 MiB of held array storage**, not total process allocation.

At a singleton unpadded frontier, complete canonical cache dictionaries are deep-cloned and materialized. Existing extraction canonicalizes inactive nonpositive recurrent padding metadata; this is explicitly guarded and recorded, not described as byte-copying the original batched metadata. Only the first exact boundary publication can supply the atomic pair, and commit waits for successful EOS and the final cancellation check. [Design](evidence/preparation/DESIGN.md) · [Independent source review](evidence/review/independent/review-final24ba.json)

The separate functional reviewer confirmed:

- Eight shipping text anchors and all **51 successful prototype operations** match their controls. Prototype comparisons include complete raw/output strings and output/emitted token IDs, including EOS.
- **57 state-creating operations**, **230 retained fingerprint records**, 28 cold before/after matches and 29 restore/immutability matches establish the recorded state evidence. The frontiers include eight attention layers, 24 conv/SSM pairs, head offset C−1 and pending hidden [1,1,4096], with C = 21, 48 or 50. Successful prototype operations observed actual `head_history_primed`; saved prompt-token counts account for the final token processed by GenerationBatch.
- Five exact keys exercised fill, touch, correct LRU eviction and an actual miss for the evicted key. Peak held arrays in this smoke were **214,859,776 bytes** within four entries. Four damaged-state fixtures produced explicit fallbacks and the original answer.
- Six expected cancellations covered before lookup, observed prefill, a real emitted decode token and EOS before commit. Public results were empty; the observed decode partial “П” remains separately recorded. Both cancelled cold requests left no entry/commit. Each cancellation had different-input and same-input recovery: **12 recoveries**.
- A 1981-token input was rejected before lookup against the 1536 limit; a separate four-token output guard stopped generation. These are admission/output guards, not physical context exhaustion.
- Every created request released request/UID/host-slot ownership and restored the scoped method/original owner. Unload cleared the store; a new Engine epoch produced a miss then a hit with identical answers and IDs.

The reviewer recomputed persisted typed-fingerprint structures; the running harness had hashed the original GPU bytes. Functional fingerprinting affects latency, so no speed claim uses the 75 smoke requests. Cancellation is at observed scheduler boundaries, not inside a Metal kernel or an app/UI callback. [Functional audit](evidence/review/independent/smoke-independent-audit.json)

Nonblinded full-output review found no substantive semantic error in the seven unique source texts under their declared terms. The changed-glossary output correctly uses the requested “circulation pump” and “pressure reading”; unmatched terms do not leak into unrelated text. A register choice and minor grammatical roughness are recorded separately. This establishes no general quality improvement or 100-case quality gate. [Semantic review](evidence/review/independent/smoke-semantic-review.json)

## Timing screen: A shipping, B cold miss, C warm hit

A runs the actual accepted worker. B performs a real cold miss, including capture and storage. C must restore a genuine coupled-state hit. C's measured completion includes key/lookup, clone/allocation/materialization, restore, UID transfer, remaining prefill, decode and cleanup. The main clock covers outer operation completion for every variant; inner count/run clocks remain available. Metrics/JSON serialization are outside it, and tensor fingerprinting is disabled.

The fixed schedule was A1/C1, C2/A2, A3/C3, final A. There were **12 paired requests per variant**, 12 timed cold misses, 12 actual measured hits and four final controls. Before each block, the store/owned state and allocator cache were cleared outside request timing; conditioning was retained separately. The four measured inputs use three exact keys.

| Pair | A total, s | C total, s | Observed C−A |
|---|---:|---:|---:|
| 1 | 3.835566 | 3.498848 | −8.77883% |
| 2 | 4.162521 | 3.682230 | −11.53846% |
| 3 | 4.158148 | 3.927971 | −5.53555% |

The final A total was **4.186326 s**, versus **3.835566 s** initially: **+9.14494% drift**. Every exact-speed gate is false. All full worker texts remained identical; all B/C raw/output/emitted IDs matched the functional controls, with actual primed MTP and clean ownership. A's shipping API exposes text, not output IDs; that distinction is preserved. All recorded thermal boundary samples were 0. The independent arithmetic/integrity audit passed 676 assertions. Twelve paired observations per variant make any p95 preliminary; no acceptance claim follows. [Screen summary](evidence/cache-screen/summary.json) · [Raw audit](evidence/review/author/cache-screen-independent.json)

### Cold misses and reuse

| Fixture | A median, s | B cold median, s | C warm median, s | Observed cold penalty | Observed warm difference |
|---|---:|---:|---:|---:|---:|
| EN→RU short | 0.641951 | 0.660975 | 0.547883 | +2.96% | −14.65% |
| EN→RU detailed | 1.314939 | 1.320862 | 1.218967 | +0.45% | −7.30% |
| RU→EN detailed | 1.231971 | 1.247631 | 1.127009 | +1.27% | −8.52% |
| RU→EN glossary | 0.910372 | 1.019488 | 0.791324 | +11.99% | −13.08% |

These medians are descriptive observations under excessive drift. Their arithmetic gives one additional hit to amortize a miss, but that is **not a reliable break-even prediction**. The estimated hit fraction for the glossary fixture is about 47.8%, also uncertain. Production glossary selection depends on the source, so keys may change frequently; real reuse frequency was not measured. An ideal hit-only series cannot establish an always-cache policy.

### Memory and unload

C retained three exact-prefix entries: **160,653,312 bytes / 153.21094 MiB** of arrays. All A requests recorded zero entries and zero held array bytes. The following are maxima of saved request-boundary observations over paired rows, not continuously sampled peaks:

| Counter | A | C |
|---|---:|---:|
| Process footprint, bytes | 5,757,424,440 | 5,915,726,648 |
| Process RSS, bytes | 5,603,229,696 | 5,603,622,912 |
| Metal allocated, bytes | 5,431,279,616 | 5,589,516,288 |
| Lifetime RSS peak, bytes | 5,926,240,256 | 5,926,240,256 |

Footprint differs by **150.96875 MiB**, Metal allocation by **150.90625 MiB**. These counters and held arrays overlap and must not be added. The same model remains resident and allocator history matters; this is not clean whole-app, Voice or device RAM acceptance. Temporary clone/restore peaks were not sampled.

Smoke unload cleared the store and recorded Metal allocated at 1,703,936 bytes, while process RSS/footprint remained several GiB. It does not prove that all RAM returned to the OS; the residual cause was not measured. A small journal difference is retained: standalone smoke summary precedes final close, while the completed marker includes the later clear event in the shared list. Other summary fields match.

## Narrow diagnosis and return condition

The beginning-to-end completion difference was **350.760 ms**. Of it, **350.483 ms / 99.921%** lies inside the ordinary shipping run, whose own drift is **+9.14325%**. Outer overhead changed by only **0.104 ms / 0.0296%** of the total difference. Count changed by 0.174 ms. Thus outer cleanup does not explain the drift.

The saved texts/input counts, zero-cache A rows, block clears, candidate ownership/UID cleanup, original method restoration and thermal samples reveal no repairable failure. CPU/GPU frequency, power limits and continuous system activity were not measured. **Cause not isolated.** No control window was replaced and no additional run was selected. [Diagnosis](evidence/review/author/screen-drift-diagnosis.json)

The cache remains a reproducible research prototype. Product worker/runtime, Mac defaults and iOS paths are unchanged by E08. Application integration, long sessions, OS pressure, combined Voice memory and physical-device acceptance were not performed for this prototype. Further E09–E11 work can proceed independently.

The author of the profile/screen arithmetic audit also repaired the profiler and wrote the prototype; “independent” there means a separate recomputation from raw data. The functional/architecture review came from a different agent. Neither is an external blinded quality evaluation. Exact reproduction prerequisites and commands remain in the historical [preparation receipt](evidence/preparation/README.md); every rerun requires a fresh output directory and a coordinated M1-only window.
