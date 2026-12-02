# E06: keeping two CT2 directions in memory

**English** | [Русский](README.ru.md)

M1 Max 64 GiB, 1 December 2026. This stage follows the accepted E05 batching work and measures one different factor: one or two prepared native CT2 models. CTranslate2 4.6.0 CPU INT8_FLOAT32, four threads, beam five and batch one are fixed; weights and language markers are unchanged. PyTorch Big already retains both sides and is outside this comparison.

**Decision: accept capacity two for the Mac catalog-direction path, within the measured MT and exercised lifecycle scope.** The loading gate, standalone comparison, native LRU probe and fresh hosted-app confirmation passed. Combined E11 acceptance, physical-iPhone testing and actual OS pressure-event delivery remain open. The standalone and hosted-app gains are separate capacity comparisons; they are not multiplied together or with E05 gains.

## Admission condition and standalone screening

The pilot runs three passes over four short EN↔ES turns in strict alternation, including repeat boundaries. It observes the actual native load_count. There were 12 loads for 12 measured requests; preparation of the model being loaded took **37.195%** of total request time. This passed the predefined 10% threshold, admitting the comparison.

The comparison uses three alternating pairs, ten passes over four turns per block, followed by a final control block. Warmup and conditioning run in each fresh process. A new process does not establish an empty filesystem cache.

| Metric | One resident context | Two resident contexts |
|---|---:|---:|
| Requests across three paired blocks | 120 | 120 |
| Total request time, p50 / p95 | 159.973 / 200.180 ms | 92.974 / 137.365 ms |
| Loads per measured block | 40 | 0 |
| Cache hits per measured block | 0 | 40 |
| Maximum live contexts | 1 | 2 |
| Maximum sampled process footprint | 456.30 MiB | 635.77 MiB |
| Maximum sampled process RSS | 471.16 MiB | 650.53 MiB |

The three changes in total time are **−38.615 / −37.097 / −37.786%**. Aggregate control drift is **−1.075%**. For the individual turn e06-en-es-two, drift of −5.276% exceeds the reference threshold; no precise individual speed gain is claimed for that turn in this screening series. The p50/p95 values use nearest rank over the 120 paired requests per configuration, excluding the drift block.

The difference between sampled footprint maxima is approximately **+179.47 MiB** in this test process. Footprint, RSS and Metal are separate, non-additive measurements. Sampling may miss a brief peak; this series does not establish the application's combined ASR/MT/TTS memory.

The pilot and comparison together comprise eight processes, **292 measured requests, 48 warmup/conditioning requests**, and 24 in-process functional checks. Every measured return code and process exit is zero; thermal state is nominal, with no missing requests. Outputs are byte-identical across every paired request. The [standalone raw-evidence recomputation](evidence/e06-independent-review.json) preserves the counters, full responses and individual drift qualification.

## Quality and corpus limits

The screening corpus contains four synthetic source texts new to E06: two EN→ES and two ES→EN. Hosted confirmation reuses these frozen turns. Repeats provide latency observations, not additional independent quality examples. These are prepared transcript turns without a microphone, ASR or TTS.

Both configurations retain a substantial baseline time error: “Our appointment starts at ten past nine.” becomes “Nuestra cita comienza a las diez y nueve.” instead of expressing 09:10. The other three short responses preserve the meaning in the limited review. Selecting cache capacity does not repair the model's quality. There are no output changes between capacities, or between the screening and hosted-app answers. Semantic review took place after the configurations were revealed and is not described as blind assessment.

The separate raw recomputations verified schedule, complete outputs, counters, p50/p95, memory and drift. Their reviewer also contributed to the harness. “Independent” here means separate recomputation from raw evidence; it does not mean a blinded independent expert panel.

## Native LRU and recovery

A separately prepared probe was admitted after the positive loading gate, at least 10% improvement in all three pairs, aggregate control drift no greater than 5%, matching outputs and demonstrated warm cache hits. It uses three other synthetic inputs, EN→ES, ES→EN and RU→DE, as a separate functional set.

**All 27 checks passed.** The sequence A,B,A,C,B produces four loads, one hit, and eviction of B followed by A. The previous handle is freed before the next is created, and no more than two contexts are live. Checks cover separate complete reference responses, pre-cancellation of each remaining resident handle, the same input after cancellation, explicit unloading of both models, reloading each exactly once, and freeing all contexts.

This native probe establishes its own lifecycle behavior. Cancellation during active decode, delivery of OS memory-pressure events and Swift application behavior have separate evidence requirements.

## Production integration

Only the Mac catalog-direction construction opts into capacity two. The initializer defaults to one; iOS retains its single-context direction path, and native legacy Big remains single-context. PyTorch Big, E05 batch sizes and token budgets, model weights and Index/MLX are outside this source change.

The queue-confined cache key comprises load generation, canonical root, package ID, direction and SHA-256 of the existing bounded nonempty receipt. No new receipt schema or installation-admission rule is introduced. A hit requires successful preparation. Eviction finishes before a provisional handle is created, and a request pins its context across scalar fragments or ready batches. Failed preparation frees its provisional context. Explicit unload or a model/root switch clears the cache. The translation stopwatch begins before metadata creation and explicit prepare, retaining their cost in processing time.

Review found and corrected a pending-cancellation race in the initial draft: registering only the active flag on the queue could lose backend.cancel() before activation. A locked submission epoch now rejects older submissions before validation, preparation or output; a new request can proceed. Task cancellation remains local to its own flag. This is a shared Apple owner/lifecycle change: iOS preserves capacity one and scalar behavior, but its source is not byte-unchanged.

The capacity-two Mac backend owns a memory-pressure source. Its weak callback records pressure state and a trim epoch, then schedules a coalesced queue wakeup. It does not cancel the request or invoke global unload. Safe checkpoints can free an inactive spare; the active pin survives until release. A warning followed by normal still owes a trim. The selected root and external retention lease remain available for later lazy reload. Normal permits future on-demand capacity two without prefetching.

Source diagnostics distinguish successful metadata/context creation, explicit Swift prepare calls, accepted preparation, cache hits and completed frees. These counters count Swift API operations; the separate native screening directly observes the underlying model-load counter. Timing runs keep full event recording disabled; functional runs record a bounded event stream. System pressure deliveries and injected pressure events have separate counters.

## Fresh hosted-app confirmation

The fresh E06 host reuses the E05 native framework sections and exact public model artifacts. Its fixture comprises 15 pinned files and three receipts: ten fresh APFS clones for EN↔ES and five retained read-only public RU→DE files. User Application Support models are not used. The four-file Swift source freeze, 1,413 copied source files and settings remained unchanged before/after the completed series. No rebuild was needed for the launch correction described below.

### Preserved failed launch and corrected runtime lookup

The [r1 attempt](evidence/e06-app-host/series-r1/) failed before establishing the XCTest connection. Its xcodebuild exit code is 65; the [xcresult summary](evidence/e06-app-host/series-r1/functional-xcresult-summary.json) records the launch failure and zero passed tests. There are **zero E06 result rows and zero translation requests** in that attempt. None of its data enters timing statistics.

Launch diagnostics identified a pending Downloads-folder TCC request when dyld followed the BuildProducts framework symlink into the research project under Downloads. The new host executable's ad hoc CDHash did not match the earlier E05 grant. The correction prepends the actual app's Contents/Frameworks to both DYLD search paths in both xctestrun environment dictionaries, and enables DYLD_PRINT_LIBRARIES. It changes runtime lookup only; the app, its signature, permissions, TCC grants and session remain unchanged.

The [sealed resource receipt](evidence/e06-app-host/seal/e05-resources.json) pins embedded OpusRuntime to SHA-256 2bb1a9747b3ae596a70dfd4a3d56c419cd9886c0db26150f7a15bc66c32c98ae. The [r2 schedule](evidence/e06-app-host/series-r2/schedule.json) records that policy. Actual dyld lines for **all eight app PIDs** resolve to this app-bundled OpusRuntime. The runner requires an observed matching path; an unknown log format would remain unverified. The failed r1 series and its diagnostics are preserved separately.

### Counts, full responses and timing

The [completed r2 state](evidence/e06-app-host/series-r2/state.json) and [hosted-app recomputation](evidence/e06-app-independent-review.json) confirm:

- **18 passed test instances:** 11 functional tests, followed by seven separate measured tests; 12 unique methods, zero failures, zero skips and no xcresult runtime warnings.
- **Eight distinct app processes**, including the functional run; xcodebuild PIDs are recorded separately. No Python worker is active.
- **280 measured requests**, 14 warmup and 28 conditioning requests: **322 completed requests** in the timing blocks. Each variant contributes 120 requests to paired percentiles; the final 40-request control is separate. Functional internal requests are not added to these totals.
- Every full response is identical across capacities, phases and repeats, and matches its standalone reference. Every measured block proves 40 create/prepare operations and zero hits for capacity one, or zero create/prepare operations and 40 hits for capacity two.
- All sampled thermal states are nominal. The capacity-two listener is registered; no system pressure events are recorded during the measured blocks. Capacity one deliberately has no listener, so its zero event counter cannot establish the absence of OS pressure.

The full wall clock surrounds the awaited actual routed scalar request, including queue, package lookup, context creation and prepare. Snapshot collection and JSON serialization are outside that clock. No first-token timing was measured.

| Comparison | Result |
|---|---:|
| Pair 1, capacity two vs one | −52.056% total request time |
| Pair 2 | −53.400% |
| Pair 3 | −52.186% |
| Initial → final capacity-one control drift | −1.785% |
| Capacity-one p50 / p95, 120 paired requests | 201.956 / 249.895 ms |
| Capacity-two p50 / p95, 120 paired requests | 92.714 / 134.969 ms |

The four per-case control drifts are −1.232%, −1.928%, −1.533% and −2.559%, respectively. Both aggregate and individual drift gates are within ±5% for this app confirmation. This does not revise the separate screening-series drift exception. Percentiles use nearest rank; the final drift control is excluded from the paired pool.

### Hosted-app memory and unload

Memory belongs to the **process hosting the Mac app with this XCTest MT fixture**. It does not establish combined Voice ASR+MT+TTS memory. Sampling runs every 100 ms and at request boundaries; short peaks can be missed. Process-lifetime peak fields include earlier process activity and remain distinct from the sampled measured-window peaks.

| Memory, maxima observed in paired measured requests | Capacity one | Capacity two |
|---|---:|---:|
| Sampled footprint peak | 1,056,769,944 B / 1007.81 MiB | 1,334,380,656 B / 1272.56 MiB |
| Sampled RSS peak | 1,140,637,696 B / 1087.80 MiB | 1,413,300,224 B / 1347.83 MiB |
| Reported process-lifetime footprint peak | 1,056,835,480 B | 1,334,380,656 B |
| Reported process-lifetime RSS peak | 1,140,670,464 B | 1,413,300,224 B |

The difference between the paired-pool sampled footprint maxima is **+277,610,712 B, or +264.75 MiB**; the RSS difference is +260.03 MiB. These metrics are not additive and are not an isolated weight-size measurement.

All seven measured blocks finish with zero live/prepared contexts and matching create/free counts. Actual post-unload footprint ranges from 1,007,585,128–1,056,458,648 B for capacity one and 407,602,736–481,773,224 B for capacity two; post-unload RSS ranges are 1,089,683,456–1,140,211,712 B and 606,322,688–674,824,192 B. Every per-block sample and lifetime peak remains in the raw record. Allocator/OS retention after unload is reported as observed memory, not inferred to be a native-handle leak.

### Hosted lifecycle scope

The eleven functional tests include nine owner/routing tests and two real-native tests. They exercise LRU identity/bounds, failed preparation and recovery, receipt/root generation changes, model/lease switching, cancellation and pressure handling.

Actual A,B,A,C,B creates and prepares contexts with cumulative counts 1,2,2,3,4, records one hit, evicts B then A, and never exceeds two live handles. Queued cancellation is observed before activation and performs zero native creates/prepares; the next same-input request succeeds. Cancellation after observed request progress recovers eight complete same-input outputs. Injected warning→normal pressure preserves four outputs, records four injected events, trims the spare and releases the active handle safely; the event trace never frees a pinned handle.

These checks observe queue entry or request progress, not an active native decode step or cancellation latency. Pressure injection establishes the owner's reaction with real handles; actual OS warning/critical delivery was not demonstrated. Normal system notifications alone are permitted; non-normal state, trimming or broken create/prepare/hit proof invalidate a measured candidate block. Those boundaries remain explicit in E11.

## Preservation and next step

E05 and baseline commit 68d1444 are retained. The standalone research series do not replace the previous native libraries or models. All source texts, responses, schedules and metrics remain in separate e06-* directories; public evidence copies receive their own hashes after local-path sanitization. User models, settings and history are preserved.

No account, key, profile or signing setting changed. This stage does not claim a signed production release, Store publication, push or physical-iPhone acceptance. The Mac capacity-two integration is accepted within the measured MT and exercised lifecycle scope; combined E11/device acceptance and observed OS pressure delivery remain outstanding.

The next stage is E07: an isolated llama.cpp/GDN comparison with the same GGUF inputs and state/cancellation/recovery checks, followed by all applicable E08–E11 stages.
