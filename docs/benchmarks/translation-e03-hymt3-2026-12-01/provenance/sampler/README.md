# Hy-7B isolated sampler preparation

This directory contains a generated copy of the current production no-MTP bridge,
an additive research header/API and an explicit build recipe. Preparation is not
compilation, inference, application acceptance or product integration.

manifest.json pins the generated source, original source, headers, static libs,
compiler command, API and sampler profiles. build.py verifies all recorded input
hashes and the M1 Max hardware before compilation; it refuses library overwrite.
There are no downloads or changes to production dependencies.

## Profiles and attribution

- Default: existing native greedy and native GGUF EOG, unchanged decode budgets.
- Stop-only control: greedy with explicit HF-7B EOS IDs 127960 and 127967.
- Sampled: repetition -> temperature -> top-k -> top-p -> distribution; README
  values 1.05 / 0.7 / 20 / 0.6, explicit seeds 2301, 2302, 2303.
- Stop policy is independent of sampler mode. HF-stop is deliberately opt-in.
  Native-7B normally recognizes 127957/127960; verify with the actual GGUF.
- HF generation_config top_p 0.8 is a different profile and is not the README
  profile. Model-declared max_tokens 4096 is not silently applied: existing native
  context 2048 / prompt<=1536 / remaining-context output budget remain unchanged.

Repetition uses the HF sign rule for every distinct token present in the complete
prompt plus generated sequence. The sampler accepts all prompt tokens once;
llama_sampler_sample accepts generated tokens once. penalty_last_n=context
covers all relevant history within this bridge's unmodified context budget.
Frequency/presence penalties are zero. The chain is recreated per request with
the configured seed, so request order does not carry RNG/history across calls.

This is an explicit llama implementation of the README settings, NOT bitwise
Hugging Face sampling: numerical kernels, RNG, top-k ties and top-p cutoff details
may differ. First compare the generated library's default greedy output with the
production library on identical prompts, then hold runtime/stop policy fixed for
sampler comparisons. Do not select the best seed after viewing outputs.

## API and concurrency

See TranslationRuntime.h. Configuration belongs to each Engine; there is no
mutable global sampler setting. Configure/get reject concurrent inference with
code 3. ot_mt_run additionally returns 3 for a concurrent run on the same handle.
Diagnostics expose last/stop IDs and sample/decode counts. Token-text and EOG
queries validate token bounds; sampled/HF-stop config checks Hy-7B control-token
IDs. The caller must retain the handle; freeing during any call is unsupported.

Sampler chains are scoped to one request and destroyed on success, error or
cancellation. Existing native cancellation flags, memory resets and limits remain.
Load cancellation is not added by this adapter.

## Required validation after explicit build

1. Native token IDs and EOG sets; defaults/get-config; invalid config leaves state.
2. Same-library default greedy byte equality against production (same weights).
3. Repeated sampled seed produces the same output; different requests/seeds are
   independent; never accept outputs by best-of-seed selection.
4. Greedy native vs greedy HF-stop isolates the stop-policy difference.
5. Pre/during generation cancel, next request equality, limits, reload.
6. Two Engine configs remain independent; config during a run returns busy.
7. Full repeated-history penalty and generated-token acceptance checked against
   a synthetic logit/history case or source-equivalent diagnostic.
