# E09: independent actual scalar raw recomputation

[Русский](README.ru.md)

**RAW_INTEGRITY_SUPPORTED.** Seven sequential actual `Engine.run` processes exited0. The completed experiment was unchanged. This stdlib audit independently recomputed arithmetic and checked full responses, inputs, scope and pre/post receipts. Its author also wrote the adapter: this is independent recomputation, not independent implementation authorship or a new blind linguistic review.

## Full-request time

| Pair | Baseline total, s | Candidate total, s | Change |
|---|---:|---:|---:|
| 1 | 30.461072 | 27.564913 | -9.507736% |
| 2 | 30.331973 | 27.619398 | -8.942958% |
| 3 | 31.428778 | 27.494757 | -12.517257% |

Begin/end control drift: **-0.395236%**. The three pairs provide300 observations per variant: totals **92.221823 → 82.679068s**, change **-10.347610%**. P50 **222.339708 → 203.924041ms**; p95 **817.947292 → 646.189000ms**. Quantiles use nearest rank; even-n p50 is not averaged.

Drift is within5% and thermal=0, allowing precise descriptive observations for this experiment. Strict all-three-pairs≤−10% is **false**; pooled≤−10% is **true**. Root owns an approximately10-percent admission decision and the subsequent app gate. This is not a new ready-batch8 comparison and gains must not be multiplied across stages.

The timer includes count, prepare and complete actual run. First-completed-scalar p95 **817.941667 → 646.182625ms** is almost request completion: **not first-token, streaming or audible-TTS latency**.

## Completeness and response parity

700measured +700conditioning +14warmups +28lifecycle = **1442harness requests**:1435code0 and7expected empty pre-prepare cancellations,0skipped. Seven fresh PIDs and21lifecycle records; each unload/reload record contains two requests. Internal count calls are not added as translations. All1400corpus responses and input token counts exactly match the appropriate frozen functional/research profile. The same23baseline/candidate changed inputs were reviewed earlier; no new conditioning/final-control outputs or within-variant instability. Timing does not capture raw generated IDs; their proof belongs to the pinned separate functional bridge.

| Cohort | Unique inputs | Paired n/variant | Pooled change | Control drift |
|---|---:|---:|---:|---:|
| known | 29 | 87 | -10.777242% | -0.590382% |
| fresh-screen | 8 | 24 | -12.352109% | -0.163225% |
| new-working | 43 | 129 | -9.278615% | 0.052656% |
| heldout | 20 | 60 | -10.276828% | -1.182611% |

These are the existing100inputs, including20previously disclosed heldout items, not a fresh quality corpus. Cohort p95 for known87/fresh24/heldout60 observations remains preliminary. No new linguistic assessment was made.

## Process memory and lifecycle

| Metric | Baseline, MiB | Candidate, MiB | Change |
|---|---:|---:|---:|
| footprint | 1465.376350 | 1471.860748 | 0.442507% |
| resident | 561.328125 | 559.812500 | -0.270007% |
| resident_process_peak | 570.843750 | 567.312500 | -0.618602% |
| metal_allocated | 1075.765625 | 1083.765625 | 0.743656% |

Values are maxima of sampled per-request peaks over the three paired measured blocks in the Python process. Columns are non-additive; resident_process_peak is a lifetime high-water mark, separate from sampled current RSS. Sampling interval100ms. This is not whole-app or combined Voice memory. After close, Metal=3801088B in every block while footprint remains about1.48–1.50GB; complete RAM release is not claimed. Every after-close snapshot is retained in the audit.

Actual before/after receipts agree on18model fingerprints and runtime23303files/818822520B, Python3.11.17/Torch2.14.1/MPS. Verification lies outside timed processes. The auditor checked small receipts/source/raw SHA without rehashing or importing live models/runtime.

## Evidence and remaining scope

[Full audit](audit-r1.json), [all1442responses without truncation](full-responses.jsonl), [recomputation source](audit_actual_scalar.py). The seven original raw JSONL files remain byte/SHA-pinned in the completed experiment; this derived ledger does not replace them. The revisions folder preserves an initial auditor-only summary-key collision; its fix changed only the auditor, with no experiment edits or measurement reruns.

Actual app resources/profiles/wire/segmentation/cancellation remain separate gates. UK/BE stay scalar5 and ready stays beam5; this timing100 covers onlyRUEN scalar3. ASR/TTS, all Mac build profiles, iOS/physical device and Store acceptance are outside this result.
