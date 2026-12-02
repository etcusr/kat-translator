# E03: Hy-MT3 7B against the accepted Mac Index 9B configuration

**English** | [Русский](README.ru.md)

Experiment date: **1 December 2026, America/Los_Angeles (PST)**, corresponding to **2 December, Europe/Moscow**. All downloads, builds and inference ran on **Apple M1 Max 64 GiB, macOS 27.2.1**.

## Decision

**Defer product integration of both tested Hy-MT3 7B profiles: greedy and README sampling.** The candidate corrects a scientific-term error, but introduces other substantial errors. Across 37 ordinary inputs, the conservative confirmed count is **3 cases for Hy versus 2 for Index**; the same three Hy errors persist across all three sampled seeds. The 100-case finalist gate is therefore **not entered**. The production catalog, Auto routing and accepted Mac runtime remain unchanged. The next stage is **E04a, CT2 CPU**. [Decision and limits](evidence/decision.json).

Timing remains **inconclusive** because control drift is **+5.134955%**, above the predeclared 5% threshold. Cross-runtime memory accounting also does not establish a qualifying whole-application RAM reduction. This decision applies to the measured configurations and RU↔EN screen, not every Hy setting or language.

## Pinned configurations

| Input | Accepted control Bn | Candidate |
|---|---|---|
| Model | Index-Translate 9B, retained MLX weights | Official Hy-MT3 7B Q4_K_M GGUF |
| Runtime | MLX / MLX-metal 0.32.5, verified custom extensions, MTP2 | Existing llama.cpp/Metal bridge, source d81235049384534c167caea52b85a694f6103d14; no MTP |
| Primary profile | Existing greedy MTP2 product configuration | Native greedy; sampled profiles isolated later |
| Native context / prompt maximum | Existing product limits retained | 2048 / 1536 tokens |
| Weights | 5,223,280,226-byte safetensors | 5,145,531,232-byte GGUF |

Hy GGUF revision is `4447cb3fa166b0a9b7219fe942a7fa979ac46423`; its SHA-256 is `e08a5098918c6615e1a84fbe714637237bfdc832e17761bdde4bb65878eb17c9`. Base-model metadata is pinned at `769b1a2c00af445807aa1b623a43f21549b9feae`, with Apache-2.0 licensing. [Model manifest](provenance/model-manifest.json), [metadata manifest](provenance/metadata/manifest.json), [license](provenance/metadata/LICENSE.txt).

Index weight SHA-256 is `cdd9bfb2fa7471edb8616b4cb42c2b68bc3b502e5dbde1ba21d8fa9c584ebd05`. Fresh verification matched all **6,574 runtime files** and eight model/metadata files. Immutable B0 0.32.2 remains separate. [Bn verification](provenance/bn-input-verification.json).

This is a comparison of complete usable model/runtime configurations. Differences cannot be attributed solely to model architecture, parameter count, runtime or MTP. Sampler and stop-policy comparisons hold the Hy weights and research bridge fixed.

### Template and generation

The actual 7B template uses one explicit `<|startoftext|>` (127958), the plain translation instruction and source, then `<|extra_0|>` (127962). Source text is not parsed as control tokens. The 662-byte official template matches the GGUF template, SHA-256 `788ac16c5d7bfefc28655928ad524c8f378a44cb24d24fb125d6a5859b167677`. The 1.8B user/assistant template is not reused. [Prompt pins](evidence/gguf-metadata.json).

Native EOG recognizes 127957/127960; the HF generation configuration specifies 127960/127967. A separate stop-only control preserved **38/38 outputs**. The generated bridge's native-greedy mode also matched the original bridge **38/38**. Thus those adapter differences did not explain this screen's quality results. [Parity evidence](evidence/profile-parity.json).

README sampling uses temperature **0.7**, top-k **20**, top-p **0.6**, repetition penalty **1.05**, and fixed seeds **2301/2302/2303**. History includes the prompt and generated tokens; RNG/history reset per request. Top-p 0.8 from HF generation_config.json is retained as a distinct, untested alternative. The implementation uses llama sampling; bitwise HF RNG/numerical equivalence is unverified. Product context limits remain in place. The preparation manifest records its original pre-build state; [build receipt](provenance/sampler/build-receipt.json) and run receipts establish subsequent compilation/execution.

## Protocol and checks

The predeclared screen separates **29 known ordinary cases**, one repetitive stress case and **eight new cases**. The seven main blocks comprise three alternating pairs plus an identical-seed/order final Bn control. Fresh examples and sampler studies are separate schedules. [Plan](evidence/plan.json), [main schedule](evidence/greedy-schedule.json), [fresh schedule](evidence/fresh-schedule.json).

Completed: **416 measured requests + 28 warmups**—210 main, 16 fresh and 190 sampler/parity requests. Every generation returned code 0 and nonempty output; recorded thermal state was nominal (0). Repeated greedy outputs were byte-stable for both configurations. Scheduling/coordination interruptions before measurement remain in the evidence; historical raw results were not overwritten.

Functional coverage includes **16/16 native checks** and **11/11 sampler checks**: load, translation, literal control strings, input/output limits, cancellation and reuse, token boundaries, actual EOG sets and configuration smoke. Cancellation after a partial produced an empty cancelled result and a successful next request. Load cancellation is not supplied by this native API. Source-level regression suites passed **13 Hy-profile tests and 10 harness tests**. [Native checks](evidence/native-smoke.jsonl), [sampler checks](evidence/sampler-native-checks.jsonl), [validation](evidence/cpu-validation.json). These are native tests, not Swift/app/device acceptance.

## Quality and reviewer uncertainty

Two model-assisted masked reviews were frozen before their mappings were opened. Additional-seed review hid seed identities and timings but inherited earlier task context. These are qualitative synthetic-screen judgments, not independent human certification. Raw annotations and disagreements are preserved. [Normalized comparison](evidence/quality-unmasked-summary.json), [known review](evidence/review-known.json), [fresh review](evidence/review-fresh.json), [profile review](evidence/review-profiles.json), [additional seeds](evidence/review-additional-seeds.json).

| Ordinary cohort | Inputs | Bn confirmed major cases | Hy greedy / each sampled seed |
|---|---:|---:|---:|
| Known RU→EN | 16 | 0 | 1 |
| Known EN→RU | 13 | 1 | 0 |
| New RU→EN | 4 | 0 | 0 |
| New EN→RU | 4 | 1 | 2 |
| Total, with cohorts retained separately | 37 | 2 | 3 |

Hy corrects `nucleobases` being translated as nucleosides. It introduces `коса`→brook/stream and 09:30→after 08:30. Both configurations corrupt the report ownership/recipient sentence. Sampling changes wording, but all three seeds retain the same three ordinary Hy failures; no best-of-seed selection is used.

The station-name issue is medium-confidence and unresolved. Reviewers also differ on booked→bought: one calls it major, others minor or acceptable in context. Neither disputed item determines the conservative decision. Cyrillic `АБ-407` becomes Latin `AB-407` in all profiles, failing strict identifier preservation.

Stress completeness is **Hy 11/12 versus Bn 9/12**, both incomplete. All sampled seeds retain 11 blocks. Hy's diagnostics show EOS 127960 with 936 prompt tokens and 418 greedy / 407 sampled decoded tokens, before the 2048 context budget. This is a generation-completeness failure; it does not by itself establish an application chunking defect.

## Timing and memory

| Pair | Bn ordinary-29 sum, s | Hy ordinary-29 sum, s |
|---|---:|---:|
| 1 | 35.7755 | 66.0824 |
| 2 | 37.8613 | 67.8688 |
| 3 | 38.9442 | 66.0644 |

The final Bn control is **37.6126 s**, versus 35.7755 initially: **+5.134955%**. Raw differences remain descriptive; no precise speed improvement or slowdown is accepted. Reported p95 values from 29 cases are preliminary. GGUF first-token time is a native prefill clock; MLX partial callbacks have a different origin, and neither establishes audible TTS latency. [Verified timing summary](evidence/greedy-summary.json).

| Block peak range, MiB | Bn | Hy |
|---|---:|---:|
| Sampled RSS | 5325.33–5328.31 | 5344.14–5347.19 |
| phys_footprint | 6219.25–6311.04 | 398.82–401.85 |
| Metal allocations | 5925.61–6017.94 | 5228.23 |

Low footprint alongside multi-gigabyte RSS is consistent with the read-only mmap/shared Metal resource path; the exact VM-category breakdown was not measured. These metrics overlap and must not be added. **No 94% RAM saving, whole-app saving, battery benefit or iPhone result is claimed.** [Source/metric audit](provenance/memory-audit.ru.md), [Apple memory accounting](https://developer.apple.com/documentation/xcode/analyzing-the-memory-usage-of-your-metal-app).

## Retained evidence and next step

The [100-case corpus](corpus/quality100/freeze.json) was frozen as 50 cases per direction, with 20 held out. The additional 43 working cases and 20 heldout cases were **not run in E03** because no finalist qualified. Reconsideration requires a concrete new profile, artifact or defect fix with a predeclared benefit hypothesis. Continue with E04a.

[Reproduction](REPRODUCE.md) requires retained pinned runtimes and weights; Git contains text evidence, not model binaries or a self-contained executable environment. The [evidence index](evidence-index.json) distinguishes original hashes from sanitized publication hashes. Production integration, signed release, Store publication and physical-device acceptance remain separate.
