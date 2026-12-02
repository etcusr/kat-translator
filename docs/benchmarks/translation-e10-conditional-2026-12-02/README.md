# E10 — conditional model branches, 2 December 2026

**English** | [Русский](README.ru.md)

**E10 applicable work is complete. No new candidate is promoted: Hy-MT3 30B-A3B is stopped after final100, NativeLong retains its negative document-screen decision, and Omni's scoped technical sidecar does not change its negative semantic result. Accepted Bn remains in place; E11 application acceptance is the next stage.**

Continuation from local checkpoint `d6ea2b654618b6e5cadf3e1069842a516d1a14fc`; the last completed stage was E09, `7885015544a640d638a643b8637d782829d7771b`. The [original plan](../../research/TRANSLATION_TEST_PLAN.md) defines the criteria; the [pause report](../translation-research-pause-2026-12-02/README.md) preserves the previous state. Research success, application integration, installation and release are separate levels of evidence.

All actual downloads, builds and measurements in this route ran on the M1 Max 64 GiB. The continuation reused saved results; completed working80 inference, analysis and blinded extraction were not repeated. Heavy jobs run serially; the technical sidecar reads only small source and JSON files. Accounts, keys, profiles, signing settings, Store and push remain unchanged; user models, settings and history are preserved.

## 1. Conditions and decisions

| Branch | Launch condition | Actual coverage | Decision |
|---|---|---|---|
| Hy-MT3 30B-A3B | Important errors remain after 7B; investigate a separate Mac quality profile with an explicit memory cost | Native smoke, screen, working80, final100, both complete reviews/disclosure and independent decision audit | not_promoted_after_final100; no app trial or product integration |
| NativeLong | A concrete document scenario and officially confirmed required directions | 7 unique documents / 57 source blocks; 14 documents per configuration; two complete frozen reviews | Not promoted; retain Bn chunking |
| Omni 2B audio | EN↔ZH speech translation is useful on declared directions; local research only, no redistribution | 2 unique synthetic WAV × ASR/translation × 2 repeats = 8 calls | Stop the current MPS profile: translation returns the source language |
| New base artifacts | Actual changed weights or a usable new official artifact/runtime are required | Verified Index 2B/9B/9B MLX weights are unchanged | The condition for another screen is not met |

The original plan judges a new quality model by fewer substantial errors in required directions, its resource cost and confirmation on held-out cases. A new confirmed critical regression requires resolution or an explicit scope restriction for a new model. This decision applies no universal zero-new-major requirement. A branch stops when its applicable conditional gate does not support progression; fixed parameters are not retuned to obtain a more favorable result.

The [condition matrix](evidence/e10-final-decisions-r1/condition-matrix.json) records each conditional entry gate and whether it was met. The [original criteria snapshot](evidence/e10-final-decisions-r1/original-criteria.json) is bound to the final decision. Hy app integration, NativeLong expansion, Omni functional32/app-baseline and another unchanged-Index screen were not triggered by their respective gates; these are evidence decisions rather than unverified access/device/signing blockers.

## 2. Hy-MT3 30B-A3B — not promoted after final100

Official `tencent/Hy-MT3-30B-A3B-GGUF`, revision `f42e8581c94e4d1b2259d6171fa199a7fae56edd`, Q4_K_M **19,502,694,048 bytes**, SHA256 `6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea`. Weights, tokenizer/template/EOS, runtime and sampler are pinned; completed downloads and bridge builds were reused.

### Screen and working80 admission

The initial screen contained 16 processes, 492 measured requests and 32 warmups. Its [separate decision](../translation-research-pause-2026-12-02/evidence/e10-hy30-screen-decision-r1.json) admitted only unchanged production greedy/native to working80. Sampling alternatives and failures are retained. Catalog changes, Auto, Voice default and product integration were not admitted.

Working80 completed 7 processes in A B B A A B A order: 560 measured requests + 14 warmups, no skips. Both reviews read all 82 cases and all 156 unique answers; warm2 is separate from the 80 measured inputs. After both freezes, disclosure verified all 574 occurrences and exact public/full-output hashes against the seven raw files. The primary review checked the reconstructed prior draft against complete public answers; that draft was not treated as an earlier freeze.

Both frozen reviews found **4/40 major cases for Bn versus 0/40 for Hy in EN→RU**, and **0/40 versus 0/40 in RU→EN**. The second direction preserves the observed level rather than demonstrating improvement in substantial errors. All 80 sources were previously exposed in E09. Historical cohort names do not make them new independent cases. The primary review discloses prior context; the independent reviewer received a clean packet without the other review, model mapping or timing.

The three working paired full-request deltas were **+12.5108%, +9.5827%, +8.7909%**; positive means slower. Bn control drift was **−1.8311%**. The existing analyzer was not rerun. Observed RSS was approximately **19.88 GB versus 5.59 GB**. The separate repeated-block stress remains defective and is outside ordinary working80 quality.

The [working decision](evidence/e10-hy30-working80-disclosure-r1/working-review-decision.json) admitted prospective final100 confirmation only. Profile fingerprint `27bbd6258e9519e7b3448eba7740e8506659ae965607f17a495ab23d4def9b8a` remained fixed: native-control greedy, native EOG, context2048/prompt cap1536, Mac MTP0. The new heldout20 were unread at admission; the previously disclosed E09 twenty were not substituted as unseen inputs. Fresh Bn/input verification preceded final100.

### Final100 coverage and quality

The final series completed **7 fresh sequential processes, 700 measured requests + 14 warmups, zero skips**, in the same planned A B B A A B A order. Each ordinary run contains 100 cases, 50 per direction. Both reviews were frozen before final mapping/timing disclosure. [Disclosure](evidence/e10-hy30-final100-disclosure-r1/joined-review.json) verifies all **714 occurrences, 102 public cases and 195 unique answers**. The exact 156 previously reviewed answers were transferred by complete-text/hash equality; both reviewers fully read the remaining 39 answers from the new20. This is disclosed provenance, not a claim that the known80 became unseen again.

The following substantial-error counts agree between both reviewers. Warm2 is excluded; both warm cases pass separately.

| Cohort | Direction | Cases | Bn major | Hy major |
|---|---|---:|---:|---:|
| Previously known working80 | EN→RU | 40 | 4 | 0 |
| Previously known working80 | RU→EN | 40 | 0 | 0 |
| New heldout20 | EN→RU | 10 | 0 | 1 |
| New heldout20 | RU→EN | 10 | 0 | 0 |
| Final100 total | EN→RU | 50 | 4 | 1 |
| Final100 total | RU→EN | 50 | 0 | 0 |

No critical error is confirmed in either final100 configuration. The new20 are mixed: RU→EN minor cases improve from **3 Bn to 0 Hy**; EN→RU minor cases are **2 Bn versus 1 Hy**, alongside the candidate's new substantial error. These are small descriptive cohorts, not population accuracy estimates.

**H012, technical warm-up:** both reviewers mark Hy's “необходимую разминку” as a substantial wrong-sense translation of required equipment warm-up in a calibration/measurement instruction; Bn correctly says “необходимый период прогрева.” Hy retains the negation, permission to postpone calibration until tomorrow, and the six-minute waiting requirement. The error concerns the type of required preparation; it is not classified as a critical inversion of time or permission. Full source and both complete answers, reasons and exact hashes are retained in disclosure; Hy answer SHA `800694256bbb0af09cba8961f0ded759f824a966e03e830f84af307b58fdbc2c`.

Final100 comparison judgments retain stylistic/minor uncertainty separately from substantial-error counts:

| Reviewer | Direction | Hy wins | Ties | Hy losses | Uncertain |
|---|---|---:|---:|---:|---:|
| Primary | RU→EN | 2 | 44 | 0 | 4 |
| Independent | RU→EN | 6 | 41 | 0 | 3 |
| Primary | EN→RU | 3 | 41 | 1 | 5 |
| Independent | EN→RU | 5 | 41 | 3 | 1 |

The four unchanged minor-grade disagreements are K027 valve-negation wording, K028 profit/loss syntax, N017 the possible implication that a cause was identified, and N042 receipt terminology. The independent review retains minor candidate losses. There is no forced consensus or retrospective severity change. Full counts and reasons are in the [cohort summary](evidence/e10-hy30-final100-disclosure-r1/cohort-summary.json) and joined review.

The independent decision audit additionally preserves **16 answer-level uncertainty-flag differences and 15 normalized frozen-comparison differences**. These categories overlap with each other and the four grade differences; they must not be added as independent cases. For example, both reviewers mark Bn's F002 answer major, but the primary comparison remains uncertain because of report ownership in the other answer. H006 and H015 retain Bn minor grades with different comparison judgments. Agreement on severity does not imply a unanimous frozen preference. The [explicit disagreement indexes](evidence/e10-hy30-final100-decision-review-r1/source-verification.json) and complete frozen comparisons remain available without rescoring.

### Final100 time and memory

The [existing analysis](evidence/e10-hy30-finalist-final100-r1/analysis.json), SHA `1ac451b03c1de85d35d08c0ddb7dbec47d6f83d4ae70e000fc7c876dc5db2fe4`, was successfully executed once. The figures below come from that saved result.

| Planned comparison | Bn sum, 100 requests | Hy sum, 100 requests | Observed Hy delta |
|---|---:|---:|---:|
| Pair 1 | 135.829941 s | 146.343778 s | +7.740441% |
| Pair 2 | 128.575738 s | 145.856591 s | +13.440213% |
| Pair 3 | 128.812945 s | 148.140695 s | +15.004509% |

The predefined endpoint control01→control07 drift is **−4.403896%** (135.829941→129.848132 s). Keep that planned endpoint unchanged. Intermediate control04 is 128.575738 s, about **−5.340651%** relative to control01; therefore the exact general slowdown percentage is not established as a stable constant. All three observed pairs are slower. No run was repeated to obtain a more favorable drift.

Per-run sampled **process RSS** is approximately **19.475–19.877 GB for Hy versus 5.581–5.589 GB for Bn** (decimal GB). This is not a measured whole-app peak or proof of additional private physical RAM. Metal allocations and footprint are recorded separately; footprint counters show a different picture, and the cause has not been separately established. **RSS, Metal and footprint are not summed**, and these standalone measurements do not establish whole-app ASR+MT+TTS memory. The complete per-run latency quantiles, load records and memory fields are preserved in [metrics](evidence/e10-hy30-final100-disclosure-r1/metrics-from-existing-analysis.json).

### Frozen decision — not_promoted_after_final100

The [frozen final decision](evidence/e10-final-decisions-r1/decision.json), SHA `f776be02ca40a23117e706d20bc0a7c70d8323bcefbbc176d372ce31c3d9fbb9`, is **not_promoted_after_final100**. The [independent post-disclosure decision audit](evidence/e10-hy30-final100-decision-review-r1/decision-review.json), SHA `e506da4bcde2b4c3eac6f81ec417997f9fe07c7bcf7fe90e66c0cfd7c8013c75`, supports this evidence judgment with the qualifications below. The aggregate benefit on known examples is real in this record: EN→RU major cases decrease from 4 to 1 over the complete hundred. However, the substantial-error benefit that justified working80 admission is concentrated in already familiar cases and is not confirmed on the new20; their EN→RU comparison instead has Bn0/Hy1 major, while RU→EN offers minor improvements with no substantial-error gain. Against roughly 19.5 GB weights, substantially higher RSS and slower observed pairs, the evidence does not establish a sufficiently confirmed separate quality profile under the original heldout/resource criteria.

This is a scoped evidence decision, **not an automatic ban on every new major error and not a claim that Hy is universally worse**. No critical regression was found here. The candidate is not retuned or rerun; an application transfer/integration gate is conditional on a supported quality prospect and is not triggered by this decision. Product catalog, Auto, Voice default, iOS and accepted Bn stay unchanged.

A [source-only app feasibility review](evidence/e10-hy30-app-feasibility-r1/README.ru.md.txt) found a feasible native route but did not apply, build or execute an app patch. Its overly strict initial zero-new-major wording was explicitly withdrawn in a [separate erratum](evidence/e10-hy30-app-feasibility-r1/ERRATUM-quality-gate.ru.md.txt) before this author read final100. The original freeze is retained. Technical feasibility is not model admission.

## 3. NativeLong — not promoted from the limited document screen

### Inputs and scope

Official Index-Nailong 9B Q4_K_M: revision `6a495efa273b70f41ac94ce649b1bdb2465dc520`, **5,629,108,800 bytes**, SHA256 `8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7`. The tested profile is pinned native d812 / MTP0 / greedy, context8192, separate prompt/output budgets4096. This is not a test of the advertised maximum context.

The actual document need and official support for the specific RU↔EN directions met the launch condition. The preparatory v1 requirement for a mandatory Bn major error was stricter than the plan; a separate plan-aligned adapter corrected it **before candidate admission**, preserving the old source/manifest. A fresh Bn document run and review still preceded admission.

The corpus contains 3 known + 4 new documents, **5 RU→EN and 2 EN→RU**, with 57 source blocks. Two repeats per configuration provide 14 documents, but only 7 independent quality inputs. Both configurations retained every source block; completeness alone does not establish correct conditions or terminology.

### Two complete reviews and disagreements

Both model-assisted reviews were frozen before mapping disclosure. Each contains 104 criterion/label assessments: 90 agree and 14 differ. These are descriptive assessment counts, not 104 independent examples or a statistical model-quality score. Prior reviewer context is disclosed in the originals; independent review does not mean blind human validation.

| Review | RU→EN: Bn → candidate, major cases | EN→RU: Bn → candidate, major cases | Total |
|---|---|---|---|
| Primary | 1/5 → 1/5 | 1/2 → 0/2 | 2/7 → 1/7 |
| Independent | 1/5 → 2/5 | 1/2 → 1/2 | 2/7 → 3/7 |

The new error confirmed by both reviews is the operational qualifier **“signed upon unloading”** in the logistics document. Several Bn terminology defects improve. A lower major count in one reading does not replace the opposite result in the other.

The main disagreements remain without rescoring:

- Retaining a backup **until** verification finishes becomes saving it **before** completion: both see the shift but grade it minor/major with different treatment of surrounding context.
- One identifier changes between C-218 and S-218 within a document: the materiality differs; consistent transliteration is separately graded minor/pass.
- Wednesday afternoon becomes midday on Wednesday: primary minor versus independent major because the condition threshold changes; no invented number of hours is claimed.
- Other differences concern grammar, terminology and uncertain/minor. Uncertainty was not converted into a confirmed error by voting.

The [complete disagreement table](../translation-research-pause-2026-12-02/evidence/e10-nativelong-independent-comparison-r1/comparison.json) and [disclosure with ratings and metrics](../translation-research-pause-2026-12-02/evidence/e10-nativelong-disclosure-r1/joined-review.json) are retained.

### Resources and decision

Control drift is **+11.935% for Bn** and **+33.631% for the candidate**. These were not paired A/B blocks; model, runtime and document policy differ together. No precise comparative speedup or slowdown is claimed. Mapped footprint, RSS and Metal have different accounting scopes; they cannot be added or used to claim application RAM savings.

The documents are mostly short and medium; full-long, application, combined Voice and maximum-context acceptance are absent. The [final decision](../translation-research-pause-2026-12-02/evidence/e10-nativelong-disclosure-r1/decision.json), SHA `5d45f6bb8937f7f7b6110e57c5238f41d0fba017507feb1a1994255f4ab87aa0`, is **not_promoted_from_limited_document_screen**. Retain Bn chunking; no expanded screen/final100 or integration without a new concrete basis.

Return requires a concrete changed artifact/runtime/profile or a newly defined document need addressing the observed tradeoffs. It is a new preregistered experiment with fresh controls.

## 4. Omni 2B — technical clarification does not change negative quality

### Tested profile

`IndexTeam/Index-Translate-omni-2B`, revision `00303f1ec75bc736f81e3be0561e151ff0c4ec72`; 37 audio-only files, **6,116,516,678 bytes**. Isolated environment: Python3.11.17, Torch2.14.1, Transformers5.6.0; BF16/MPS/SDPA, without CPU fallback, FLA, Triton or CUDA. Primitive smoke passed; 8 owned WAV fixtures were prepared, with only 2 used in the minimal run.

The `isolated_local_research_no_redistribution` admission does not authorize product distribution. The license scope and audio-tensor provenance remain in the original scope decision.

### Actual calls and meaning

The actual r2 child exited0 and all 8 calls are retained. The two unique synthetic audio inputs each receive ASR and translation twice:

| Task | Observation |
|---|---|
| EN and ZH ASR | 4/4 calls passed the frozen semantic review |
| EN→ZH | Both repeats returned an English transcript instead of a Chinese translation |
| ZH→EN | Both repeats returned a Chinese transcript instead of an English translation |

The [frozen semantic decision](../translation-research-pause-2026-12-02/evidence/e10-omni-minimal8-quality-r1/review.json), SHA `e0c8923cfc1e8db82f51f67c89ae748af37ddec560aa8eb41aeb1657d1991ba5`, is **stop the current profile after recording technical revalidation**. Four wrong translations are two unique inputs, not four independent examples. Outputs match ASR on the same input; official prompt/template/call paths were checked.

The instruction-following cause is not isolated: these data do not establish an MPS numerical cause or failure of every Omni/CUDA profile. Human speech, microphone/audible TTS, streaming, app fullchain and a paired speed comparison are absent.

### Static-null guard and separate r3

The historical r2 outer result remains **status=fail** with `Unexpected generation configuration`. Its source SHA is `c0b0e72ef28cd1645a2f1a633c46db1ed3b58e78139578eb8c75a4db11b8d884`; the [preserved public copy](../translation-research-pause-2026-12-02/evidence/e10-omni-minimal8-r2/run.json) has a separate published SHA after redaction of local paths only.

Transformers5.6 stores static fields as null, fills global defaults1/1/false and then applies kwargs. The exact official call has no beam/return/generation_config kwargs; actual do_sample=false was captured in all 8 calls. **Effective greedy is inferred from pinned code and captured kwargs; effective runtime GenerationConfig was not directly captured.**

The separate r3 sidecar accepts only exact r2 report/origins/run and replaces one static guard. All other report/origin criteria remain identical in source and AST: devices/dtypes/versions, input provenance, tuples, token/EOS/full output, captured kwargs, shapes, times and memory. The old validator still rejects the same static-null report; the new check passes the preserved remaining evidence. Historical failure is not rewritten.

18 pure unittest tests passed, including null/missing/default/nondefault/kwargs priority and 23 negative mutations of the other report boundaries. ML imports=0 and new inference calls=0. Exact installed source hashes and wheel RECORD are verified now; the old preflight is not credited with per-file hashes of the two generation.py files it did not capture. **Independent source review passed** (review SHA `4a75f1d80e954e60b543c89fc46ac2a192308d5f760739f5961f42de7e8bc5f6`; freeze SHA `8bde170173e0a9badeb4f3198e2583a2de69ae6f659e8684f75300f69fc7e20d`). The reviewer independently checked the exact extraction, one changed guard, unchanged remaining AST, all 18 tests and 23 negative mutations, 20 original input pins and all 16 r3 source/result files. [Separate scoped technical acceptance](evidence/e10-closure-prep-r1/omni-technical-acceptance.json) accepts this saved-data sidecar. Frozen r3 retains its original pending-review status; this later decision and the peer evidence are attached separately. Historical outer fail and negative semantic gate remain unchanged.

Functional32, app-baseline, integration and redistribution are not launched: the basic translation purpose fails. Return requires a concrete upstream/runtime/prompt compatibility correction or a changed official artifact explaining the earlier failure; it is not prompt tuning for a favorable screen.

## 5. Failed attempts are preserved

| Attempt | Actual result / correction |
|---|---|
| Hy working80 timeout7200 | Outer guard rejected before inference; the successful launch used allowed3600. This is not an extra model series |
| Hy working80 masking r1 | Required absent optional gold fields; narrow r2 correction preserved the frozen corpus and presence/null semantics; outputs did not change |
| Hy final100 analysis outer launch | System Python3.9 inherited standalone Python3.11 PYTHONHOME and failed before the analyzer; corrected environment applies only to the exact child. Analyzer ran successfully once; no inference repeated |
| NativeLong corpus preparation | Empty corpus preparation retained as a failed attempt; continued with the original pinned corpus |
| NativeLong bridge r1 | Smoke stopped because ot_mt_load_config was not exported; r2 added only the export, then smoke14 and screen14 passed |
| Omni minimal8 r1 | argv separator stopped the child before ML import; r2 changed argument handling only |
| Omni minimal8 r2 | Child8/exit0; outer static-null failure remains separate from semantic failure |
| Omni r3 unit-test harness | Initial cls.run name shadowed unittest runner; source/traceback retained; only the saved_run variable name changed |

No failure was deleted or presented as a previous successful check. Results were not rerun for favorable drift.

The [failed analyzer-launch receipt](evidence/e10-hy30-final100-analysis-launch-failure-r1/receipt.json) and full diagnostic output are retained. The failure occurred while initializing the outer interpreter's encodings, before functional_outer_guard/analyze_series executed. The correction retained the system environment for the outer guard and applied the pinned standalone environment only to the exact analyzer child through /usr/bin/env. [Execution provenance](evidence/e10-hy30-final100-disclosure-r1/analysis-execution-provenance.json) records one successful analyzer execution and unchanged analyzer source, schedule, inputs and model measurements.

## 6. Evidence and the next boundary

The old 982 evidence files remain in the [checkpoint index](../translation-research-pause-2026-12-02/evidence-index.json), SHA `e747108814f420fd03db2704e62347205ae0d35b89617acc455e04412e93df11`. Source and published hashes differ only where recorded local-path/service-label redactions apply; complete synthetic source and answer strings are preserved.

The [new evidence index](evidence-index.json), SHA `2e3086c720dfa11d9c9970717205b63bf9e392d58b3a4a518e89e2e5366a5049`, contains **152 files / 7,397,824 bytes** and records **3,572 protected synthetic text fields**, including complete source/answer/output/prompt/transcript values. These are preservation fields, not independent quality cases. Every source and published SHA is recorded; all recorded SHA values are preserved. Exactly eight explicitly reviewed metadata pointers—six artifact reference paths and two interpreter diagnostic-output fields—undergo only repository/home-path redaction, with their own before/after hashes. No actual synthetic answer is exempted. Models, binaries, secrets, device identifiers and absolute home paths are excluded. [Packaging source, diff and guard results](evidence/e10-closure-prep-r1/pack-source-review-r2.json) are included. Publication ran once after the final decision freeze and did not rerun scientific analysis.

Completed E10 does not replace E11: the selected combination still needs available app functional/interaction gates, actual Vision, combined ASR→actual transcript→MT→TTS, delivery profiles, data-preserving update, lifecycle/pressure and physical-device acceptance. E05/E06/E09 effects are not added; a research host is not a production installation or release.
