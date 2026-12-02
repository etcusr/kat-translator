# Hy-30B-A3B isolated research sampler

Preparation only. No weights, compilation, inference, or application integration.
Generated from retained production TranslationRuntime.cpp and clean pinned llama
d81235049384534c167caea52b85a694f6103d14. E03 generated artifacts remain untouched.
build.py verifies every source/static-library/generated SHA and Apple M1 Max
before an explicit compilation; it refuses library overwrite.

## Independent factors

- Default: existing native greedy plus native GGUF EOG. Compare byte-for-byte to
  the production library on this same model and exact prompt before attribution.
- Stop-only: greedy plus explicit official EOS120025; native EOG set must first be
  inventoried from the actual GGUF, not inferred from the HF config.
- README sampled: temp0.7, top_k=-1 (disabled), top_p1.0, repetition1.0;
  fixed seeds2301/2302/2303, a fresh sampler on each request. Evaluate all seeds.
- Chain: full-history repetition (neutral1.0), temperature, optional top-k,
  top-p, distribution. Numerical/RNG identity with HF is not claimed.
- product2048: context2048, prompt1536, output remaining context; default.
- readme4096: context8192, prompt4096, output capped4096. This is a separate
  experiment requiring an explicit gate and a fresh output directory. It must
  never replace the product comparison silently. ot_mt_research_limits exposes
  the actual context and generated limits for wrapper readback.

## Template and ABI

Use hy30_profile.py only: single user, no tools/custom system, explicit no_think.
BOS120000 + ordinary reasoning-mode text + User120006 + ordinary instruction/source
+ Assistant120007 + ordinary <think></think> (120029/120030). EOS120025 is not in
the prompt. Source remains the controls=False segment. A real GGUF token/EOG
check remains mandatory, especially for literal control strings in source.

Per-engine configuration, mutex-protected configure/run, default greedy behavior,
cancellation and memory reset follow the E03 bridge design. Caller retains handle;
concurrent free and load cancellation remain unsupported. No iOS MTP claim.

## Required native checks after admission/build

Token IDs, stop inventory, limits, default parity with production; native/HF
stop-only parity; repeated seeded outputs; two-engine config independence;
pre-cancel/during-cancel and reuse; oversized input/tiny output behavior; reload.
No native check has run merely by preparing this directory.
