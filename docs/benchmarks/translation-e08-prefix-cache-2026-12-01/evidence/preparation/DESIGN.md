# E08 coupled-state prefix cache — research design

Status: source feasibility only. Root runs all MLX/model/GPU work sequentially. The accepted production worker and frozen dependency runtime remain unchanged.

## Admission

Completed profile r2 (helper SHA 6050aafe…) admits investigation for short EN→RU, detailed RU→EN and the fixed two-term RU→EN glossary. Component shares are not predicted cache gains. The fourth detailed EN→RU card remains in the small screen as a boundary/control case.

## Three references

A is the actual accepted source Engine.count/Engine.run with no custom prefill wrapper, full prompt, the existing partial-decode work and fresh generator. An instrumented full control additionally supplies output/emitted token IDs for functional comparison; its timing is not substituted for A.

B is a segmented cold miss. It computes exactly the prefix IDs, captures a complete immutable boundary, then completes the same full request. Prefix capture and storage costs remain in B latency.

C is a real cache hit. Key construction, lookup, backbone clone, head/pending restore, materialization, UID transfer, remaining prefill, decode, cleanup and output creation all remain in C latency. No cost needed to serve a hit is subtracted. Cold penalty and break-even reuse count are reported separately; final speed compares A directly with C.

## Backbone and head ABI

1. A fresh request calls pinned `prepare_prefix_context(model, request_id, prompt_tokens, cached_tokens, prefix_cache, extra_keys)`.
2. `BatchGenerator.insert_segments` receives a whole cold prompt split at the exact prefix or only the uncached suffix with cloned backbone caches and `all_tokens=[prefix_ids]`. Returned UID is bound with `bind_uid`.
3. Ordinary BatchGenerator does not install the scheduler's prompt scope. B/C use a request-local context manager wrapping `PromptProcessingBatch.prompt` with the existing `prefill_scope(self.model,self.uids,tokens,self.prompt_cache)`. The original method is restored in finally; A runs without this wrapper. Only one request runs at a time.
4. After the cold prefix's actual nonfinal prefill boundary, `gen.extract_cache([uid])` exposes attention plus each hybrid conv/recurrent ArraysCache state. The cache list and every nested MLX array are detached and materialized. Unsupported cache classes/state attributes fail closed.
5. The owned UID context must have offset C, folded C−1, pending hidden, a nonempty head cache, no deferred history and a valid fresh timeline. Pinned `_publish_boundary_candidate` supplies `_MtpPrefixSnapshot` through the store protocol. Only boundary C is accepted; later text/decode boundaries cannot replace it.
6. A bounded research store atomically holds the backbone and exact matching head snapshot. It implements the existing `store_mtp_prefix_snapshot/restore_mtp_prefix_snapshot` protocol without constructing a paged scheduler. A new cold snapshot is committed only after successful EOS. Cancellation/limit discards any pending new entry.
7. A hit returns only the exact matching sidecar. Pinned `prepare_prefix_context` clones head KV and pending hidden; the helper explicitly materializes restored arrays before charging the end of restoration. Its return must be true. Backbone offset, copied state, head offsets and UID ownership must agree.
8. Finally: synchronize the generator stream, close generator, release request/UID state and verify no owned records remain. Cache entries remain detached; clearing/unloading frees them.

## Key and storage

Exact key: model file/revision hashes, quantization/config, frozen runtime inventory and critical source identity, worker/template/suffix, target, complete declared glossary and effective glossary-selected prefix text, exact prefix token IDs. Original source text is excluded unless it actually enters the exact prefix. No state after the prefix boundary is stored.

The store is memory-only, bounded to four entries and 256 MiB of recorded array storage. It never keeps unknown or partially detached objects. Entry miss/eviction/restore/capture counters and stored bytes are recorded. Unsupported state fails rather than falling back to a purported hit.

## Functional smoke before timing

Compare A text, fresh full control IDs, cold B and warm C for all four original cards. Require complete decoded UTF-8 output, output IDs and emitted IDs (including EOS), observed MTP and real saved prompt-token counts. Capture fingerprints during functional probes only; verify immutable stored backbone/head/pending values before/after continuation and copies without mutable aliasing.

Fresh state probes cover a different previous source with the same prefix, language changes, glossary changes (including different selected terms), pre-cancel, cancellation at an observed prefill return and after an observed decode token, input/output limits, exact same-input recovery, explicit clear, unload/reload and expected miss after reset. Cancellation is at observed API boundaries, not within a Metal kernel. No product lifecycle or physical-device claim is made.

## Timed screen

Only after functional smoke succeeds: three fresh paired blocks A/C with alternating order and A begin/end control, using the four fixed cards. Record separate B cold misses/conditioning and allocation snapshots. Before each block release request state and clear stored entries; candidate conditioning prepares exact entries, baseline conditioning uses the same inputs uncached. A and C memory observations remain separately identified.

Use full completion wall time, all outputs, exact workload, thermal boundaries and overall/per-case drift ≤5%. Do not claim precise speed with excessive drift or output/ID differences. State fingerprinting is a functional diagnostic and is excluded from timed blocks; all actual service costs remain included. A promising screen requires independent larger known/fresh confirmation and app acceptance before any production change.

## Final source refinements

The prepared helper uses an outer A/B/C operation clock that includes return-frame cleanup, while retaining the original inner timings. It preserves the original owner-attribute presence/value for shipping A and drops its strong model-host reference before unload. Canonical extraction records the source's inactive nonpositive recurrent padding metadata; it never claims to copy that original batch object byte-for-byte. Numerical arrays and the complete canonical cache dictionaries are cloned/fingerprinted. Actual `head_history_primed` at activation is required. Cold pending snapshots are not committed on cancellation, including cancellation after the final decode fence. Five distinct keys exercise four-entry LRU eviction and recovery. The expanded source plan expects 75 smoke requests and 56 paired-screen/conditioning requests; those are schedules, not completed measurements.
