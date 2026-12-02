# Translation research — paused checkpoint, 2 December 2026

**English** | [Русский](README.ru.md)

**Research is stopped at the user's request. E03–E09 have separate completed local commits; E10 is partial; E11 is prepared but actual acceptance has not started.** This report preserves state and does not close E10/E11.

After the earlier transport outage, Commander again confirmed `host_id=m1-max` on M1 Max64GiB at06:23PST on2December. No process belonging to the research task was found active. This checkpoint performed no new inference, build, download, semantic assessment, device check or application behavior change.

Entry documents: [current checkpoint](../../research/TRANSLATION_CHECKPOINT.md), [full protocol](../../research/TRANSLATION_TEST_PLAN.md).

## 1. Accepted combination and completed stages

Modern Mac Bn remains Index9B, MLX/MLX-metal0.32.5, verified custom extensions and MTP2. Immutable B0 0.32.2 is separate. Compatible uses its own6561-file0.32.2 tree, not the6587-file immutable B0. iOS retains the existing llama.cpp/Metal/MTP2.

| Stage | Result and limits | Local commit |
|---|---|---|
| [E03](../translation-e03-hymt3-2026-12-01/README.md) | Hy-MT3 7B not adopted:3major-error cases versus Bn2 across37ordinary cases; control drift+5.135% makes exact speed inconclusive.416measured+28warm. | `c2eef2698df254e0d87f700e09c1d61c8141b245` |
| [E04a](../translation-e04a-ct2-2026-12-01/README.md) | Keep CT2 CPU4.6. Directions improved1.55–2.98%, below the guide; Big drift+7.765% makes exact speed inconclusive.266measurements with identical outputs. | `9f16a9bff382b19646ea9f335d2faa317102ca43` |
| [E04b](../translation-e04b-mps-2026-12-01/README.md) | CT2 MPS not selected: slower than actual PyTorch MPS Big and CPU4.6 directions.54process blocks/882measurements/146functional checks; backend and precision factors are separated in the report. | `f1dbf2f25ad7940b175cf4cb06237cf4946a88c0` |
| [E05](../translation-e05-batch-2026-12-01/README.md) | Accepted ready Text/OCR batches: Big max8, directions max2, total budget960. Actual production-path confirmation: about61% and25.50–30.97%; hosted Mac7/7. The first ready group arrives later than one segment; Voice/Quick/audio stay scalar and iOS uses sequential fallback. | `68d1444b1bdad82b268d79bc53d5637223d59910` |
| [E06](../translation-e06-residency-2026-12-01/README.md) | Accepted Mac prepared CPU-direction LRU2; iOS capacity1 and shared queued-cancellation fix. Hosted18/18:−52.06/−53.40/−52.19%, drift−1.785%;322exact outputs. App footprint increased264.75MiB; real OS-pressure delivery remains unverified. | `51898bbdc7f7ff120ecc315eada0a3f261191936` |
| [E07](../translation-e07-llama-gdn-2026-12-01/README.md) | llama1.1/GDN passed native checks. Standalone footprint−37.62%, RSS−3.09%, Metal−10.92%; no speed gain established. Generic unsigned iOS arm64 compile/link passed; candidate held for target-app/physical-phone memory acceptance. | `a2b6b74075f63f5ab6cf843d6ed0487e2f404c3d` |
| [E08](../translation-e08-prefix-cache-2026-12-01/README.md) | Entry condition met and coupled backbone/MTP-state prototype checked. Control drift+9.145% prevents adopting a speed claim;153.21MiB cached arrays. No product integration. | `8e6b22b2f7ef7a12529e0162b501929206d38e8a` |
| [E09](../translation-e09-decoding-2026-12-01/README.md) | Accepted only Mac OPUS Big RU↔EN scalar beam3. UK/BE scalar and ready remain beam5. Working80/final100:24shared major-error cases per profile,0new confirmed major/critical; beam1 rejected. Actual scalar−9.508/−8.943/−12.517%, drift−0.395%, pooled−10.348%;300observations/variant, p95 817.95→646.19ms. Fresh host4/4PASS. This is separate MT, not whole Voice. | `7885015544a640d638a643b8637d782829d7771b` |

E00/E01, MLX integration `3f01fb8`, E02 `488cf6b` and original checkpoint `7539b10` remain retained. Do not repeat completed stages without a concrete new basis. E05/E06/E09 effects cannot be added arithmetically: E11 must check their actual combination.

## 2. E10: entry conditions, completed work and decisions

### Hy-MT3 30B-A3B: promising screen, working80 review incomplete

**Entry condition met:** important quality errors remain after7B and an explicit Mac quality profile is being considered, with its memory cost stated.

Official `tencent/Hy-MT3-30B-A3B-GGUF`, revision `f42e8581c94e4d1b2259d6171fa199a7fae56edd`, Q4_K_M19,502,694,048bytes, SHA256 `6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea`. Apache2; tokenizer/template/EOS and profiles are pinned. Smoke passed55checks. Reuse existing weights and bridge.

Initial screen:16fresh processes,492measured+32warm. Two frozen masked reviews and subsequent disclosure showed production greedy/native fixing two Bn major errors with no new confirmed major across37ordinary cases. Sampling2301/2302/2303 did not show a consistent extra benefit; seed2301 retained a time error. The separate12-unit stress is still wrong: Bn9blocks, greedy18; extra blocks are not improved completeness. Greedy control drift+8.872% makes exact speed inconclusive. Hy RSS/Metal is about19.8GB versus Bn about5.6/5.9GB; mapped footprint uses a different accounting scope and does not prove a RAM saving.

The [screen decision](evidence/e10-hy30-screen-decision-r1.json) admits only fixed greedy/native working80, not Auto, Voice default, catalog or integration.

**Working80 execution completed:**7processes A B B A A B A,560measured+14warm,0skips, exit0. Fresh6574-file Bn verification and a full19.5GB model SHA check passed before execution. [Receipt](evidence/e10-hy30-working80-series-operation-r2/receipt.json).

Analysis exists, but its numerical summary remains unread by the primary/independent reviewer. Masked extraction r2 succeeded: [receipt](evidence/e10-hy30-working80-blinding-execution-r2/receipt.json), [public manifest](evidence/e10-hy30-finalist-working80-blind-r2/packet-manifest.json). R1 incorrectly required optional absent gold fields; the narrow r2 schema correction retained the exact frozen corpus and presence/null semantics without inventing gold answers. The original failure is preserved.

The primary reviewer previously read69of80measured cases; the packet also includes2warm cases, both still unread: K001–K029, F001–F008, N001–N032. N033–N043 and W001–W002 remain. **No complete freeze exists; independent working80 review has not started; mapping/timing remain undisclosed; the new heldout20 are unread.** A draft reconstructed from retained session notes is saved, not a byte-exact recovery of the unavailable session-store payload. It is not a finished review and must not reach the independent reviewer before freeze. On resumption, verify these notes against full public answers.

All80sources are known from E09. Former fresh-cohort names describe historical origin, not current novelty. New20 are frozen separately; the old E09 heldout20 have been exposed. Final100 has not run. Admission requires two complete reviews, then mapping/metric disclosure and a decision under the original quality/resource/interactivity criteria.

### NativeLong: limited screen completed, not promoted

**Entry condition met:** a concrete document need and official RU↔EN route support were confirmed. A mandatory Bn-major-error requirement was not part of the plan and was removed only in a versioned adapter before admission.

Official Index-Nailong9B Q4_K_M: revision `6a495efa273b70f41ac94ce649b1bdb2465dc520`,5,629,108,800bytes, SHA256 `8ae7b1b66f52a854a3bfb65fff30ffc6bbda6db071b3c4d98972c2a3e61525f7`. Checked d812/MTP0, ctx8192, prompt/output4096, greedy; this does not validate the advertised maximum context.

After restoring the missing `ot_mt_load_config` export in a separate r2 bridge,14smoke checks passed. Bn and candidate each produced14completed documents:7unique×2repeats,57source blocks. Both masked reviews are fully frozen, with104criterion-label assessments each. Mapping was disclosed after both freezes;90assessments agree and14differ.

[Final decision](evidence/e10-nativelong-disclosure-r1/decision.json): **not_promoted_from_limited_document_screen**. Primary major-error cases: Bn2/7 versus candidate1/7; independent: Bn2/7 versus candidate3/7. A new confirmed operational qualifier, “signed upon unloading”, and deadline/ID/terminology disagreements prevent a robust benefit conclusion. Original reviews and disagreements are retained.

Bn control drift+11.935%, NativeLong+33.631%; the series do not support an exact speed comparison. Different footprint/RSS/Metal accounting cannot establish app-memory savings. Most documents are short/medium; no full long-document or app acceptance is claimed. Retain Bn chunking; no expanded screen/final100/integration without a concrete new basis.

### Omni2B: negative minimal speech screen; technical sidecar pending

**Entry condition met:** a useful EN↔ZH speech scenario on declared routes. Admission was only `isolated_local_research_no_redistribution`: the official repository is Apache2, but separate model-license fields/audio-tensor lineage do not grant new product-distribution permission.

Pinned `IndexTeam/Index-Translate-omni-2B`, revision `00303f1ec75bc736f81e3be0561e151ff0c4ec72`;37audio-only files totaling6,116,516,678bytes verified. Isolated environment: Python3.11.17, Torch2.14.1, Transformers5.6.0; BF16/MPS/SDPA, without CPU fallback/FLA/Triton/CUDA. Primitive compatibility passed. Eight synthetic EN/ZH WAV fixtures exist; these are neither microphone capture nor human recordings.

R1 failed on the argv separator before model import. R2 changes only argv parsing; the original failure remains. **Actual r2 child exit0 with all8calls completed; the outer runner still has status=fail.** Its postflight incorrectly demands static defaults instead of null GenerationConfig fields in Transformers5.6. [Historical run](evidence/e10-omni-minimal8-r2/run.json), [full report](evidence/e10-omni-minimal8-r2/model/report.json).

[Frozen quality decision](evidence/e10-omni-minimal8-quality-r1/review.json):4ASR pass and4wrong-target translations on2unique audio inputs×2repeats. EN→ZH returned English transcription; ZH→EN returned Chinese; each matched ASR for the same input. Official prompts/template/call path were checked. MPS/model instruction-following causation is unresolved; this does not generalize to CUDA or all Omni configurations.

The remaining technical step is a separate source-bound sidecar for existing r2 results: resolve null defaults only from the pinned GenerationConfig source and actual kwargs, preserving all other checks. **The revalidation-r3 directory and generation_defaults.py are absent:** the uncertain write during the transport failure was not saved. Preserve historical outer fail; do not rerun inference. Technical clarification does not override the negative semantic gate: functional32, app baseline and integration are not admitted. The partial app-baseline sketch was neither built nor executed.

### New base artifacts

**Rerun condition not met:** checked actual Index2B/9B/9BMLX weights are unchanged. Card/revision metadata updates without changed payloads do not admit a benchmark.

## 3. E11: prepared work and outstanding acceptance

Two controls were built from pinned sources: B0-r2 and Bn-r3. Their receipts explicitly say `build_passed_not_executed`. Each has395staged fixture files; the shared4synthetic audio files already exist. Hosts are not sealed; E11 apps/tests have not run. Reuse them unless a concrete defect requires rebuilding. [B0 build](evidence/external-host-receipts/b0/root-build-r1/receipt.json), [Bn build](evidence/external-host-receipts/bn/root-build-r1/receipt.json).

Selected-E09 r2 sources, supervisor, separate shipping-profile/update/physical/memory-pressure recipes and source reviews are prepared. **The selected host does not yet exist.** Proposed test changes do not mean application or acceptance. The owned dirty MacMLXIntegrationTests.swift is preserved separately as a source snapshot and left in the worktree; this checkpoint does not integrate unverified test code.

Open gates: actual AppModel/Text/Vision/Voice; whole ASR→MT→TTS against B0 and Bn; combined memory/interactivity; Direct/Store/Compatible profiles; real OS pressure, background/foreground, long session; microphone/audible TTS; update preserving models/settings/history and rollback; physical iPhone and E07 whole-app memory. Generic builds, file PCM, injected handlers, source review and an owned update fixture do not replace these checks.

Fresh installed-app/physical-phone/UI/audio inventory **has not been performed**. Do not infer missing devices or signing. Availability and allowed shared actions must follow local coordination. The adjacent session owns release/signing and has paused publication; research changed no account/key/profile/signing settings and performed no Store action or push.

## 4. Preserved evidence and checkpoint limits

- [Machine-readable state](checkpoint/state.json) and [source-file manifest](checkpoint/source-manifest.json).
- [Evidence index](evidence-index.json): full outputs, schedules, smoke/measurement receipts, original failures, reviews and source preparations. Public copies replace only local paths/identifiers; original and published SHA values are distinct.
- Historical evidence Markdown uses `.md.txt` to distinguish past records from current linked instructions.
- Working80 raw/analysis is preserved but **must remain unread by reviewers until both freezes**. Partial primary notes must not reach the independent reviewer. Private mappings/label keys and new20 remain at their original local paths; this documentation does not disclose them.
- Weights, runtime, native binaries, build outputs and WAV remain on M1 under pinned manifests and are excluded from Git. A local commit is not an external backup of those files.
- Five unrelated dirty files were checked by SHA/size and excluded. Owned unvalidated E11 work is preserved as a snapshot, not accepted behavior.
- No new research tests ran during this stop. Preservation checks cover copy/output integrity, links, paired live documentation, file ownership and staged scope.

E10 needs a separate closure after the remaining review/sidecar. E11 needs its own actual acceptance report with supported scenarios and open limits. The checkpoint commit means results were saved, not that the research route was completed.

## Preservation verification

[Validation receipt](checkpoint/validation.json): complete text/output preservation, explicit diagnostic path redactions, relative links and protected file checks. [Independent document review](checkpoint/document-review.json) and [documentation parity checks](checkpoint/docs-parity.log) are retained. The [checkpoint validator source](checkpoint/validate_checkpoint.py) records the exact narrow diagnostic exceptions. No research test was rerun.
