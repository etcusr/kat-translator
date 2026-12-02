# E09: recomputation of completed phases

**RAW_ARITHMETIC_SUPPORTED; PROFILE_DECISION_PENDING.**

Release confirmation metrics only after both blind reviews freeze. This arithmetic audit does not assess semantic quality.

| Phase / candidate | Ordinary pair deltas | A drift | Pooled p50 / p95, baseline→candidate, ms | Paired n/variant | Strict all3≤−10% |
|---|---|---:|---|---:|---|
| screen / beam3 | -10.111%/-10.057%/-10.106% | -0.030% | 316.88 / 1078.45 → 292.83 / 940.02 | 111 | True |
| screen / beam1 | -34.738%/-35.520%/-35.444% | +0.234% | 314.94 / 1079.16 → 220.07 / 665.03 | 111 | True |
| working / beam3 | -8.960%/-9.713%/-8.982% | +0.475% | 236.64 / 819.39 → 212.83 / 740.31 | 240 | False |
| confirmation / beam3 | -10.238%/-7.638%/-11.770% | -0.516% | 223.23 / 818.92 → 204.52 / 641.12 | 300 | False |

## Completeness and scope

Totals: 28 processes, 1792 measured + 1792 conditioning + 56 warmups + 112 lifecycle requests = 3752 requests; 84 lifecycle validation records. These are harness request API calls, not individual tokenizer/count/generate operations.
All three phases have zero extra corpus output strings or coupled text/token variants beyond paired measured references. Synthetic warmup/lifecycle inputs outside the corpus are retained separately.
Full source SHA, cohort arithmetic, first-completed-batch and process-memory maxima are in `audit-summary-r1.json`; complete original text/IDs remain in the pinned JSONL.

- Strict all-three-deltas<=-10 flag is retained as arithmetic; the plan around-10-percent wording and quality decision belong to root.
- First completed batch/request is not first token, app/Voice/TTS latency.
- All pooled p50/p95 use nearest rank and exclude the final control; repeated observations are not additional unique quality examples.
- Known/fresh/stress/working/heldout cohorts remain distinct; ordinary scope is complete, not only exact-output subset.
- Memory values are process-level sampled maxima, overlapping footprint/RSS/Metal and lifetime process RSS peak; not whole-app RAM.
- Recorded lifecycle is pre-prepare cancellation and unload/reload; active scalar decode/wire/app acceptance is not established by E09 discovery/confirmation.
- Arithmetic author also helped build research harnesses; this is a separate raw recomputation, not external or blind semantic review.
