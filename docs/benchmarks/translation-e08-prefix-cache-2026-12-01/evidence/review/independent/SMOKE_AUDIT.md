# E08: independent audit of the completed cache smoke

**The retained evidence supports the functional result; no blocker to further measurements was found.** Completed results, summary and tokenized inputs are pinned in the [final receipt](smoke-independent-audit.json). This was a read-only standard-library JSON audit: no MLX import, model load, inference rerun or changes to raw evidence.

## Confirmed evidence

The log contains 75 requests: 67 completions, 6 expected cancellations and 2 expected limits. All 8 original shipping anchors match their full-token controls in complete text. All 51 successful prototype operations match those controls in complete raw/output strings, output token IDs and emitted IDs including EOS. The other 8 rows with full IDs are the controls themselves; counts keep that distinction.

All 57 operations that created state contain frontier/cleanup evidence and actual fingerprint structures. The audit checked 230 retained fingerprint records, their canonical structure hashes and all recorded array types/sizes. Cold before/after snapshots match in 28 operations. In 29 restores, stored/restored backbone and head match, as do the immutable entry before/after fingerprints. State includes 8 attention layers, 24 conv/SSM pairs, head offset C−1 and pending hidden [1, 1, 4096], at boundaries C = 21, 48, 50. Every successful prototype completion observed head_history_primed. Actual prompt-token savings account for the final prompt token processed by GenerationBatch.

The store retained at most 4 entries and 214859776 recorded array bytes, below 256 MiB. After touching the first key, a fifth exact key caused exactly one additional eviction of the expected LRU key. Requesting the evicted key produced a miss. Four corrupted head/backbone/key/head-offset fixtures produced explicit uncached fallbacks with the original answer.

Cancellation was exercised before lookup, after observed prefill, after a real decode token and after EOS before commit. The decode probe retained the observed partial text «П»; every cancelled public result was empty. Both cancelled cold requests kept the store empty and added no commit. Each cancellation was followed by a different input and then the original input: 12 successful recoveries. Input admission rejected 1981 tokens against 1536 before lookup; a separate output guard stopped at 4 tokens. Neither is a physical context-exhaustion test.

Every created request released request/UID/host-slot ownership and restored the scoped prompt method and original owner. Unload cleared the store. A new Engine epoch then produced a miss followed by a hit, with matching answers and IDs.

## Semantic review and limits

The [semantic review](smoke-semantic-review.json) retains full source/output and reasons separately for the original 4 profile cases and 4 state scenarios. No substantive semantic error was found. In the changed-glossary fixture, circulation pump/pressure reading are explicitly requested terms. The unmatched fixture does not inject pump/pressure into the translation. Informal singular «принеси» is an admissible register choice where English leaves the addressee unspecified. One state scenario reuses an earlier Russian source under a different glossary: there are 7 unique source texts overall, only 3 newly added. This is a model-assisted unblinded spot review, not human expertise or a new 100-case quality gate.

The running harness hashed GPU array bytes. This independent audit verifies the persisted typed fingerprints and their equality; it does not recompute the original GPU buffers. Diagnostic fingerprinting affects latency, so no speed gain is inferred from these 75 requests. Cancellation occurs at observed scheduler boundaries; kernel interruption, UI callbacks, OS pressure and devices are separate gates.

One minor journal distinction is retained: summary.json is written before final close, while completed.summary.cache_events gains the later clear event through the same mutable list. Other summary fields match. Both raw snapshots remain unchanged; parity/state conclusions are unaffected.

At explicit and final unload, metal_allocated was 1703936 bytes, while process RSS/footprint remained several gigabytes. This establishes only the recorded observations and cleared store; it does not show that all RAM returned to the OS. The residual RSS cause was not measured. Application/device acceptance, combined memory and the separate timing series remain independent work.
