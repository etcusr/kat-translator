# E08 coupled-state prefix cache — prepared research launcher

Status: prepared only. No model load, inference, MLX import or build was run by this preparation task. Root owns the serial M1 Max window. The production worker and frozen dependency runtime are unchanged.

Helper: `scripts/research/mac-index-runtime/mlx_prefix_cache.py`.
SHA-256: `24ba94003ea0888058ee32c69c73560d9dcfabd3d7d7312c478bcb5920d83190`.
Required profile helper: `6050aafedc2ba557770c52e79ce44c380cb4181683b244019e75813a401c26cf`.

`source-checks-r2.json` contains 21 successful stdlib checks against this exact helper: key separation, no source text outside the prefix in the key, first-only sidecar publication, stale-prefix rejection, and exception-safe restoration of the scoped method. The older `source-checks-r1.json` is retained. These checks do not establish MLX copy/restore or performance success.

## Exact smoke command

Run from the project root only after builds, downloads/hashing and other GPU activity have completed:

```sh
env \
  PYTHONHOME="$PWD/Dependencies/build/macos15/StandalonePython/python" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 \
  HF_HUB_DISABLE_TELEMETRY=1 TOKENIZERS_PARALLELISM=false \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/mlx_prefix_cache.py \
  --model model-store/research/index9b-mlx-60fdfb \
  --runtime Dependencies/build/index-mlx/IndexPython \
  --metrics .build/mac-index-runtime/libmetrics.dylib \
  --profile-dir .build/translation-continuation-2026-12-01/e08-prefix-profile-r2 \
  --output-dir .build/translation-continuation-2026-12-01/e08-cache-smoke \
  --mode smoke
```

Every output directory must be new. Preflight binds the actual model root, all model files, runtime inventory, metrics, accepted source worker/glossary and critical profile sources before Engine load. The old failed E08 profile r1 remains separate.

Expected smoke workload: **75 translation API requests**, with four original profile cards plus four declared fresh state fixtures. It includes actual shipping anchors, full token controls, segmented cold misses and warm hits; altered previous sources, direction/term selection changes; five-key LRU fill/touch/eviction/recovery with capacity four; cold and warm cancellation; input/output limits; missing/stale head/backbone/key fallbacks; explicit unload/reload. A failed assertion stops the smoke and preserves all previous rows.

Functional results retain full raw text and output/emitted IDs. Non-success public outputs stay empty; separately labelled observed partial text/IDs are retained as evidence. Actual warm hits must prove restored offsets/pending hidden, saved prefix token count, and observed `head_history_primed` at MTP activation. Exact array fingerprints include typed shapes and SHA-256 of their uint8 bit representation; these are functional diagnostics.

## Paired screen command after smoke PASS

Use the same environment and common arguments, changing only:

```sh
  --output-dir .build/translation-continuation-2026-12-01/e08-cache-screen \
  --mode series \
  --smoke-receipt .build/translation-continuation-2026-12-01/e08-cache-smoke/summary.json
```

The screen additionally checks the completed smoke marker, exact helper SHA, model/runtime/profile identity, actual Engine policy/environment, and tokenized corpus identity. It contains **28 measured requests + 28 conditioning requests** in A1/C1, C2/A2, A3/C3, A1-end order. A is the actual accepted worker; C requires a genuine warm hit. Candidate conditioning supplies 12 real cold-miss costs. Each case has three warm-hit comparisons, three cold-miss observations and a separate final control; this is a small screen, not p95 acceptance.

Both A and C use outer operation-completion wall time, including returned-frame cleanup. Original inner count/run timing is also retained. Metrics snapshots and JSON serialization are outside this clock. Key computation, lookup, clone, allocation/materialization, restore, UID transfer, remaining prefill/decode, and cleanup remain inside C. Functional tensor hashing is disabled for timed rows.

Summary reports cold-miss penalty, warm-hit improvement and additional repeated hits needed to amortize the cold miss for each exact key/case. The glossary may select different terms for each source and create different keys; an ideal hit-only gain cannot justify an always-cache product policy.

## Lifecycle and interpretation boundaries

- Backbone extraction is admitted only at a singleton unpadded exact prefix boundary. Original recurrent padding metadata is recorded; nonpositive inactive masks are explicitly canonicalized by the existing extract API. The complete canonical object dictionaries, including conv/recurrent arrays and metadata, are deep-copied. Positive padding, unknown attributes/classes or speculative stashes fail closed.
- The request wrapper restores the original prompt method in `finally`. UID/request/host-slot state is drained, and the original presence/value of the owned-priming attribute is restored so that A follows its original branch before and after B/C.
- `Runner.release()` drops its strong TextModel reference before `Engine.close()`. Negative-fixture snapshot locals are cleared before unload. Warm adapter publication is disabled; cold publication accepts only the first exact prefix boundary, and global commit occurs only after successful EOS and the final cancellation check.
- Four entries / 256 MiB is the predeclared research limit for these keys, not a product policy. Recorded bytes are held array storage, not whole-app memory or a sampled peak. Before/after clear and request snapshots are separate from lifetime RSS/Metal counters.
- Source/model identity and full-input 1536/2048 limits apply even on hits. Missing/stale coupled state produces an explicit recorded miss and an uncached primed fallback; it is never reported as a successful hit or silently downgraded MTP.
- No app, Voice, physical-iPhone, update, long-session or production-cache acceptance follows from this smoke/screen. A positive result still requires independent expanded confirmation and the applicable app/device gates.
