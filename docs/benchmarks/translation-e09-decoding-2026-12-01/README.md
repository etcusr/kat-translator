# E09 — OPUS parameters selected from the measured bottleneck

[Русский](README.ru.md)

**NARROW MAC SCALAR PROFILE ACCEPTED; combined E11 and shipping profile/device gates remain separate.** Scalar EN→RU/RU→EN changes from beam5 to beam3. Actual `Engine.run` confirmed about10% lower full-request latency with stable control and improved p50/p95; a fresh modern Mac app passed4/4tests with no failures or skips. Other supported scalar routes remain beam5; ready Text/OCR retains beam5 and the E05 batch policy. This accepts the bounded change, not the complete Voice/Store/Compatible/physical-device configuration. [Final decision](evidence/e09-decision.json), [app acceptance](evidence/e09-app-tests-r1/acceptance.json), [shared Mac worker scope](evidence/e09-shared-mac-worker-scope.json).

## Why E09 was applicable

The E09 condition is met: accepted E05 PyTorch MPS measurements place about99.9% of a warm request in `run_seconds`. This aggregate includes worker tokenization, encoder, generation/beam search, synchronization, output transfer and decoding. Autoregressive decoder time was not isolated. One factor changed: beam5→3/1 at batch1. Further batch, token-budget, threads, context or runtime sweeps were not launched without a separately established bottleneck. Sampler results must not be multiplied with E05 batching gains. [Derivation from original E05 data](evidence/e09-prep/bottleneck-evidence.json), [test plan](../../research/TRANSLATION_TEST_PLAN.md).

The host was M1 Max64GiB; experiments ran sequentially without competing GPU/build/Simulator work. OPUS Big used the same18source files in en-zle/zle-en, FP16 on PyTorch2.14.1/MPS, Python3.11.17, macOS27.2.1, residency2, batch1, budget960, input480/output512 and no sampling. Model manifest SHA `34e29185…`; complete runtime receipt SHA `03621ed8…`,23,303files/818,822,520B. Weights, precision and runtime stayed fixed across beam profiles. [Model pins](provenance/pytorch-model-pins.json), [runtime freeze](evidence/e09-runtime-freeze-r1/runtime-input-receipt.json), [final profile](evidence/e09-final-profile.json).

## Research route and timing

Each series uses fresh processes A1/B1, B2/A2, A3/B3, Aend. Paired blocks have identical input order, and drift compares first/last A using the same seed. Values below are candidate versus baseline total full-request time; negative is faster. Warmups, conditioning, lifecycle checks and separate stress do not enter ordinary statistics.

| Series | Ordinary inputs | Paired n/variant | Three paired changes | Control drift |
|---|---:|---:|---|---:|
| Screen beam3 | 37 | 111 | −10.111 / −10.057 / −10.106% | −0.030% |
| Screen beam1 | 37 | 111 | −34.738 / −35.520 / −35.444% | +0.234% |
| Working beam3 | 80 | 240 | −8.960 / −9.713 / −8.982% | +0.475% |
| Confirmation beam3 | 100 | 300 | −10.238 / −7.638 / −11.770% | −0.516% |
| Actual scalar beam3 | 100 | 300 | −9.508 / −8.943 / −12.517% | −0.395% |

[Research raw audit](evidence/e09-review/audit-summary-r1.json), [actual scalar audit](evidence/e09-actual-scalar-independent-review/audit-r1.json). All control drifts are within5%, thermal is nominal and full original responses/control blocks are retained. These are descriptive observations of these blocks, not confidence intervals or a promise of the same improvement for every request.

Screen contains29known ordinary,8fresh ordinary and one prior synthetic stress case reported separately. Working80 adds43new inputs. After both working blind reviews, beam3 was frozen for one confirmation100 exposing the previously heldout20:50RU→EN and50EN→RU. There was no retuning after those20 and no repeat selected for favorable drift. Screen stress has only3paired observations per variant and is outside quality100. Functional/actual-scalar transfer reuses the same100; it is not another independent quality corpus. [Original corpus freeze](provenance/quality-corpus-v1/freeze.json), [working decision](evidence/e09-working-decision.json), [confirmation decision](evidence/e09-confirmation-decision.json).

The plan guides toward stable primary-latency improvement of about10% or more. Working was borderline and admitted only to one unchanged confirmation. Confirmation pooled change was−9.8995%; actual scalar was−10.3476%. The strict diagnostic “each of the three pairs≤−10%” is **false** in both final comparisons and is explicitly retained. Root justified bounded acceptance after the app gate through improvement in all three pairs, stable control, p50/p95 and no new confirmed major/critical error. Speed does not replace quality assessment.

## Quality: beam1 rejected; beam3 scope remains explicit

Two model-assisted reviews assessed blinded A/B packets and froze decisions before mapping/timing disclosure. Exact previously assessed responses reused retained assessments; all new/changed responses were read. This is not independent human linguistic expertise. Both original assessments, notes, freezes and subsequently disclosed mappings are included. [Screen root](evidence/e09-blind-review-root/semantic-review.json), [screen second review](evidence/e09-blind-review-independent/root-independent-review.json), [working root](evidence/e09-working-blind-review-root/semantic-review.json), [working second review](evidence/e09-working-blind-review-independent/root-independent-review.json), [confirmation root](evidence/e09-confirmation-blind-review-root/semantic-review.json), [confirmation second review](evidence/e09-confirmation-blind-review-independent/root-independent-review.json).

At final review, root already knew the previous working-part labels:80 assessments were reused after exact source/paired-output matching, not reread under fresh blinding. The20 newly held cases were assessed before current mapping and timing disclosure. Both reviewers knew the preceding decision context; the original method notes retain these limits.

Beam1 reduced ordinary time by about35%, but introduced a major standby-condition reversal, “while”→“until”, while fixing major cache-return negation elsewhere. These occur within already problematic long answers; one repaired and one introduced substantive error does not establish suitability for a speed substitution. Beam1 did not advance to working/heldout expansion. [Screen decision](evidence/e09-screen-decision.json).

Final100 beam3 retains **24shared major cases per profile for each reviewer:11EN→RU and13RU→EN; critical0 and new confirmed asymmetric major/critical0**.23of100outputs differ, which does not mean23corrections. Minor tradeoffs remain explicit:

- Candidate «донос» adds an adverse connotation to a neutral report; both reviewers prefer baseline.
- Candidate completion-status wording is closer, while shared grammar/backorder defects remain; the improvement is limited.
- Candidate omits explicit “separate” for delivery. The second reviewer assigns a minor baseline preference; root records uncertainty.
- Root prefers candidate Alex inflection and lamp-event aspect as minor improvements. The second reviewer does not treat admissible ambiguity as a confirmed semantic win.

Shared errors in time, actions, document type and completeness of long OPUS answers remain. No general quality improvement is claimed. Research translates whole inputs; the real app planner segments long text, so these scores cannot be presented as complete application quality. [Full decision preserving both views](evidence/e09-confirmation-decision.json).

Coverage across every conditioning/final-control block found no new corpus case/profile output values outside the three paired blocks. Warm/lifecycle synthetic inputs are counted separately and do not enlarge the quality corpus. [Screen/working coverage](evidence/e09-review/screen-working-output-coverage-r1.json), [confirmation coverage](evidence/e09-review/confirmation-output-coverage-r1.json).

## Transfer to actual scalar and preservation of r1

The first functional bridge `prepare` completed successfully, then was superseded by r2 before model execution following source review: a model manifest could verify a different root from the one actually loaded by Engine. R1 preparation remains unchanged. R2 binds exactly18files to the actual model root, pins config/receipts/beam slots, rejects aliases and requires pre/post hashes. A separate reviewer assessed the narrow diff. This fixed harness provenance before execution, not a measurement rerun for a better result. [R1 archive](evidence/e09-scalar-bridge-prep/revisions/r1-before-model-root-binding/snapshot-manifest.json), [r2 source review](evidence/e09-scalar-bridge-independent-review/review-final-r2.json).

R2 completed two processes: **220 `Engine.run` calls and separately220 `Engine.count` calls**, both actual exits0. Per variant:100confirmation+6route+4lifecycle;108code0, one expected decode cancellation and one input limit. All100/profile input counts, tensors, complete text and generated IDs matched research references. Cancellation was observed at the third decode step, public output was empty, and same-input recovery/logical unload-reload were exact. Six route specifications test actual RU/UK/BE prefix routing; the four UK/BE routes stay beam5 with equal baseline/candidate results. This is a technical regression smoke, not beam3 qualification for UK/BE. Ready batch was not executed in the functional bridge; its AST remained unchanged. [Actual operations](evidence/e09-scalar-bridge-execution-r2/operations.json), [functional decision](evidence/e09-scalar-bridge-execution-r2/comparison/decision.json), [root raw check](evidence/e09-scalar-functional-root-check.json).

A separate fresh series then times actual `Engine.run` without generate instrumentation. Baseline/candidate differ by exactly one conditional sampler expression:

`3 if (source, target) in {(en, ru), (ru, en)} else 5`.

| Actual scalar,300paired observations/variant | Baseline5 | CandidateRUEN3 | Change |
|---|---:|---:|---:|
| Total full requests | 92.221823s | 82.679068s | −10.347610% |
| Full-request p50 | 222.339708ms | 203.924041ms | −8.282671% |
| Full-request p95 | 817.947292ms | 646.189000ms | −20.998699% |
| Sampled process footprint, max | 1465.376350MiB | 1471.860748MiB | +0.442507% |
| Sampled process RSS, max | 561.328125MiB | 559.812500MiB | −0.270007% |
| Metal allocation, max | 1075.765625MiB | 1083.765625MiB | +0.743656% |

Timing includes count, prepare and complete actual run. First completed scalar is almost response completion, not first-token, streaming or audible-TTS latency. Nearest-rank p95 is descriptive;300observations satisfy the numerical gate but repeat100inputs. Memory concerns a separate Python worker, uses100ms sampling and has non-additive columns. After close, Metal is about3.63MiB while process footprint remains about1.48–1.50GB; full RAM return is not claimed. This is not whole-app/Voice memory. All1400measured/conditioning corpus responses exactly matched their functional profile, with0new output variants. [Detailed actual audit](evidence/e09-actual-scalar-independent-review/README.md), [all1442full responses](evidence/e09-actual-scalar-independent-review/full-responses.jsonl).

## Evidence counts

| Group | Completed calls | Counting scope |
|---|---:|---|
| Research screen+working+confirmation | 3752API requests | 28processes;1792measured+1792conditioning+56warmups+112lifecycle;84validation records |
| Functional actual scalar | 220run+220count | Two processes;216code0+2cancel+2limit; count is not translation |
| Actual scalar timing | 1442harness requests | Seven processes;700measured+700conditioning+14warmups+28lifecycle;1435code0+7cancel |
| Fresh actual app gate | 4PASS/0FAIL/0SKIP | Separate hosted application acceptance, not added to corpus-request totals |

These counts are not unique quality examples. Original JSONL files remain complete. Published copies may normalize local paths, while source/translation strings and generated IDs must remain exact, with separate source/public SHA. Runtime binaries, weights, signing secrets and E10's new heldout corpus are excluded.

## Integration, actual app acceptance and E11 limits

The trial changed the shared Python worker and neutral readiness log; previous sources are retained and signing/project settings stayed unchanged. This worker is packaged into **all three Mac profiles: Direct modern, Store modern with no-TLS CPython, and Compatible with a separate Index0.32.2 runtime**. Modern research measurements do not limit the source change to modern packaging. E11 must independently verify actual bundle/runtime/signature/dependency properties for every affected profile. Execution on macOS27.2.1 does not prove execution on macOS15. iOS/Android and native CPU direction beam are unchanged by this experiment. [Trial receipt](evidence/e09-product-trial-r1/receipt.json), [full applicability and E11 gates](evidence/e09-shared-mac-worker-scope.json).

The short app gate completed **4PASS/0FAIL/0SKIP, actual app PID35422, xcodebuild exit0**. Default packaged worker35439 returned six exact scalar route outputs. A separate observer35448 imported the same packaged worker and recorded six exact scalar kwargs/token sequences plus the ready group8: beams[3,5,5,3,5,5,5], with the final call batch8/beam5. Ready worker35457 confirmed exact Text/OCR outputs and request-level cancellation with the exact next output in the same worker. Active decode cancellation was separately observed in the direct functional bridge; app cancellation is not represented as an observation of the internal decode phase. [App outputs](evidence/e09-app-tests-r1/app-outputs.json), [observer trace](evidence/e09-app-tests-r1/host-evidence/observer/trace.jsonl), [xcresult summary](evidence/e09-app-tests-r1/xcresult-summary.json).

Scalar3 and ready5 use separate exact oracles: six scalar route cards from functional r2 and retained **actual E05 ready8/beam5** outputs. Acceptance is not based on nonempty output or a general scalar5==batch5 assumption.28retained model files,1413source files,4settings and10resource pins remained unchanged. The actual packaged inventory of25,511files (24,179inResources/OpusPython +1,332inResources/python) matched before/after. DYLD confirmed the embedded native library, and strict signature verification exited0 without signing-setting changes. Existing Python worker contract checks separately passed15tests. [App acceptance](evidence/e09-app-tests-r1/acceptance.json), [complete packaged inventory before](evidence/e09-app-tests-r1/packaged-runtime-before.json), [after](evidence/e09-app-tests-r1/packaged-runtime-after.json), [signature read](evidence/e09-app-tests-r1/strict-signature-read.json), [15worker checks](evidence/e09-worker-contracts-r1.json).

The retained native RU→DE check preserved previous outputs, including known locks→Burgen and package opening→Autopsie errors. This proves unchanged applicable native behavior, not improved quality. OCR uses prepared blocks, without a new image-recognition acceptance. [Native outputs](evidence/e09-app-tests-r1/native-outputs.json), [app preparation](evidence/e09-app-gate-prep/README.ru.md), [Swift/shim review](evidence/e09-app-gate-review/source-review-final-r3.json), [oracle provenance review](evidence/e09-app-oracle-review/source-review-final-r2.json).

A separate [raw app review](evidence/e09-app-independent-review/README.md) confirmed32/32consistency checks with no blockers using retained receipts/outputs, without reloading or rehashing models/runtime. Root accepted this narrow change in the [final decision](evidence/e09-decision.json). Full Voice ASR→MT→TTS, every target profile/device, physical iPhone, production update/installation and release remain E11. The shared Mac worker change still requires separate Store/Compatible checks. This stage performs no App Store publication, push or account/key changes. Previous worker aa7b10c4… is preserved for rollback; reverting the runtime/config change does not require deleting models, settings or history.
