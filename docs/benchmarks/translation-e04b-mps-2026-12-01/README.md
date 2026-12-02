# E04b — CT2 MPS, FP16 and existing INT8 packages

[English](README.md) | [Русский](README.ru.md)

Date: 1 December 2026. All experiments, conversions and downloads ran sequentially on the designated M1 Max with 64 GiB. Primary and follow-up stages completed.

## Decision

**Retain the current routes: macOS OPUS Big uses PyTorch MPS float16 with both directions resident; OPUS directions uses CT2 4.6.0 CPU INT8.** No tested CT2 MPS profile is accepted.

MPS substantially reduces elapsed time relative to CPU float32 using the same new FP16 artifact. Ready-configuration comparisons favor the existing product routes. A separate test using installed directional INT8 weights also found no benefit. Production runtimes, catalog, weights, Auto, Index Bn and iOS routes remain unchanged. [Machine-readable decision](decision.json).

## Comparison boundaries

The primary comparison uses **CT2 4.9.1 and the same serialized FP16 package** on both sides: CPU executes float32, MPS executes float16. Backend and execution precision vary together. Runtime telemetry confirms cpu/float16→float32 and mps/float16→float16 after each successful preparation.

Separate product comparisons use the selected CPU4.6 INT8 control or the existing PyTorch MPS route. PyTorch already retains both directions; CT2 retains one. New FP16 weights were converted from original checkpoints. Historical source revisions for the shipping directional INT8 packages were not recorded: matching tokenizers do not prove identical original weights. New-FP16 versus shipping-INT8 comparisons therefore explicitly include those additional differences.

The shipping follow-up records actual saved_compute_type **int8_float16**, with effective **int8_float32 on CPU** and **float16 on MPS**, through native telemetry. The older CPU4.6 production bridge lacks the research-info ABI; its fixed CPU/int8_float32 profile is pinned by source and metadata. The PyTorch control fixes MPS/float16 without CPU fallback.

Beam5, batch1, 480/512 token limits, CPU threads4, no sampling. Every process performs one warmup per direction and one full unmeasured conditioning pass. Each full series contains three pairs plus a same-seed/order repeat of the initial control. Primary request_seconds includes token count, loading/preparation and complete translation. [Plan](evidence/primary/predeclared-plan.json), [runtime pins](evidence/primary/runtime-pins.json).

## Numerical results

Δ = 100 × (candidate time / baseline time − 1); negative values mean lower elapsed time. Big aggregates 29 ordinary inputs; its separate stress case is excluded. Directions includes eight known EN↔ES and RU↔DE inputs.

| Comparison | Ordinary n | Pair 1 | Pair 2 | Pair 3 | Control drift | Changed* / pair |
|---|---:|---:|---:|---:|---:|---:|
| Big: same FP16 CPU32 → MPS16 | 29 | -68.301% | -68.072% | -68.549% | -0.058% | 3/3/3 |
| Big: current PyTorch MPS → CT2 MPS | 29 | +44.828% | +33.165% | +37.041% | +0.198% | 4/4/4 |
| Big: legacy CPU INT8 → new FP16 MPS | 29 | +21.139% | +15.924% | +18.333% | +1.717% | 8/8/8 |
| Directions: same FP16 CPU32 → MPS16 | 8 | -63.905% | -65.443% | -63.794% | +0.127% | 0/0/0 |
| Directions: shipping CPU INT8 → new FP16 MPS | 8 | +20.557% | +30.190% | +29.589% | -0.123% | 0/0/0 |
| Same shipping INT8: CT2 4.9 CPU → MPS | 8 | +99.440% | +125.756% | +114.596% | -0.761% | 0/0/0 |
| Same shipping INT8: selected CPU4.6 → MPS4.9 | 8 | +106.004% | +104.519% | +119.161% | -0.177% | 0/0/0 |

*Changed-output counts include stress where present; stress timing is reported separately.*

Every full series has absolute control drift below 5%. These are observations of the recorded blocks, without confidence intervals or whole-application extrapolation. Full sums in seconds, separate stress metrics and timing components are retained in [decision.json](decision.json) and the original summaries.

Totals: **882 measured requests**, 1052 warmup/conditioning requests, **146 passing functional checks** across 54 process blocks. All measured/warmup responses returned code0, no requests were skipped, and thermal state was 0 throughout. Primary E04b contributed 762 / 868 / 102; the shipping follow-up contributed 120 / 184 / 44. Repeated blocks do not create independent quality examples; the combined known corpus contains 38 unique inputs.

## Why the shipping follow-up was admitted

New-FP16 directional MPS was 20.6–30.2% slower than shipping CPU INT8. An independent smoke had established operational MPS support on installed INT8 packages. The [admission record](provenance/shipping-admission.json) allowed one bounded comparison using **exactly the same saved INT8 artifacts**, removing the source-weight change and testing the distinct loading/dequantization path. A benefit was not assumed.

The follow-up first compared CPU int8_float32 and MPS float16 within CT2 4.9.1, then used a fresh selected CPU4.6 product control. MPS was approximately twice as slow; all eight outputs were byte-identical in each pair. Expanding INT8 weights into float16 does not recover discarded information. [Follow-up plan](evidence/shipping/predeclared-plan.json), [same-version series](evidence/shipping/e04b-shipping-directions-same-version-summary.json), [selected CPU comparison](evidence/shipping/e04b-shipping-directions-selected-cpu-summary.json).

Shipping Big was not launched: the current Big route already uses PyTorch MPS, and new CT2 MPS was slower in all three pairs while adding a semantic regression. Big rejection was not used to automatically reject directions.

## Quality and the sentence-planner boundary

Across the three Big comparisons, outputs changed on **eight ordinary known inputs plus one stress input**. Every unique changed variant was retained and reviewed. The first three FP16 differences were model-reviewed with runtime labels masked; the later comprehensive review explicitly declares prior exposure to those three cases. This is not a human-panel review or a new independent holdout.

CT2 MPS added a high-confidence condition reversal in technical-standby: “until the main server is functional” instead of the source meaning “while the main server is functioning.” In prior-ru-paragraph, an airport service counter became “rack,” conservatively classified as a minor terminology error. Shared major omissions and mistranslations in cooling/software/standby remain recorded. Stress preserves only one repeated sentence seven or eight times, not seven/eight complete source blocks out of twelve.

[Initial masked review](evidence/primary/blind-fp16-changes-review.json), [all changed Big answers](evidence/primary/blind-big-all-review.json), [Big decision](evidence/primary/big-decision.json).

Directional comparisons contain no changed answers. Byte equality on eight known inputs does not establish error-free translation generally.

**The harness passes whole multi-sentence inputs; the application OPUS planner first splits sentences.** Long-input omissions cannot automatically be reported as reproduced application failures. A promising integration would require actual segments and every discovered condition/terminology case. Code0 and EOS establish decode completion, not semantic completeness.

## FP16 sources and runtime

| Route / source | Frozen revision |
|---|---|
| [Helsinki-NLP/opus-mt-tc-big-en-zle](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-en-zle/tree/708be1d372fe4c358a352f404e6dc9ca0126ba48) | 708be1d372fe4c358a352f404e6dc9ca0126ba48 |
| [Helsinki-NLP/opus-mt-tc-big-zle-en](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-zle-en/tree/09a40f722d6d8b76aaad6fe51a06c914622a13d1) | 09a40f722d6d8b76aaad6fe51a06c914622a13d1 |
| [Helsinki-NLP/opus-mt-tc-big-en-es](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-en-es/tree/8f4d4924189681076e9c642b2fd85278d793fd4d) | 8f4d4924189681076e9c642b2fd85278d793fd4d |
| [Helsinki-NLP/opus-mt-tc-big-cat_oci_spa-en](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-cat_oci_spa-en/tree/bf61da0ad53492bb780ec0b2c52981b9c95332e9) | bf61da0ad53492bb780ec0b2c52981b9c95332e9 |
| [Helsinki-NLP/opus-mt-tc-big-zle-de](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-zle-de/tree/b2e247f0c413ca6aa51a32f2f2be8666cf72405e) | b2e247f0c413ca6aa51a32f2f2be8666cf72405e |
| [Helsinki-NLP/opus-mt-tc-big-de-zle](https://huggingface.co/Helsinki-NLP/opus-mt-tc-big-de-zle/tree/d4db2a2cbaa6c2f1ea57d0ed40924d35767b05f9) | d4db2a2cbaa6c2f1ea57d0ed40924d35767b05f9 |

Big reuses existing pinned originals from the PyTorch package catalog. Four directional checkpoints were downloaded from frozen official revisions. Manifests preserve source-weight, tokenizer/config and converted-model SHA-256 values. Converter environment: CT2 4.8.2, torch 2.14.1, transformers 4.57.6, SentencePiece 0.2.2; the measured **C++ runtime is CT2 4.9.1**, a separate version.

[Big conversion](evidence/primary/fp16-big/conversion-state.json), [Big FP16 manifest](evidence/primary/fp16-big/model-manifest.json), [directional source/download receipt](evidence/primary/direction-originals/state.json), [directional FP16 manifest](evidence/primary/direction-originals/ct2-fp16/model-manifest.json).

## Checks and applicable next steps

Functional checks cover pre-cancel/recovery; the new native harness also checks explicit unload/reload. They do not prove cancellation during active MPS decode. An exact diagnostic probe is prepared, but its pre-adoption condition is false because the backend was rejected; **the probe was not built or run**.

E05 remains applicable independently: batch1/2/4 on the current Big PyTorch runtime and native CPU4.6 directions, with batch8 conditional on its predeclared gate. E06 measures actual native CT2 direction-loading cost; PyTorch Big already retains both sides.

Sampled process footprint, RSS and Metal are non-additive and do not establish whole-app ASR+MT+TTS memory. Whole Voice/OCR latency, energy, first audible phrase, OS memory pressure, physical iPhone, signing, production installation and publication were not tested in E04b. Complete raw outputs, schedules, receipts, reviews and controls are retained; weight/tokenizer binaries are excluded from the report. [Reproduction](REPRODUCE.md).
