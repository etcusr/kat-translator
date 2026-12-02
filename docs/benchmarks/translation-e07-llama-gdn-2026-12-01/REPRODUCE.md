# E07 retained inputs and reproduction

Run only on the verified M1 Max 64 GiB, in a serial coordination window without competing builds, Simulator or GPU work. Every new attempt needs a fresh result directory. This stage preserves the selected product runtimes and does not change the vendor checkout, application project, signing settings or devices.

## Fixed inputs

| Input | Exact identity |
|---|---|
| Baseline llama.cpp | `d81235049384534c167caea52b85a694f6103d14`, v0.6.0; clean retained vendor source |
| Candidate llama.cpp | `171527522610996f5f0acf12334e185156ca8f44`, v1.1.0 |
| Candidate archive | 39,780,440 bytes; SHA256 `00fe7d900aac2906edb7fee0a11c7255709f72c022ac1ba54a58984562eaf60c` |
| Index 9B GGUF | 5,780,090,304 bytes; SHA256 `9cc6758b0007f4cbf42ea3400768cbff91ae74ef8d640e467158348426d33713` |
| Official model revision | `IndexTeam/Index-Translate-9B-GGUF` / `d01404384ba429b93f5f63d43573812d103b5bcd` |
| Timing profile | Same GGUF, prompt/template, greedy, MTP two drafts, native context2048, prompt1536; ordinary non-trace wrappers |
| Native build comparison | Same current compiler/SDK; arm64 Mac deployment target14.0, SDK27.2, four build jobs |

The [input pins](evidence/primary/input-pins.json), [actual runtime pins](evidence/primary/runtime-pins.json), [predeclared plan](evidence/primary/predeclared-plan.json), [baseline build receipt](evidence/primary/baseline-build/build-receipt.json) and [candidate wrapper receipt](evidence/primary/candidate-wrapper-refresh/build-receipt.json) identify compiler flags, source and binaries. The initial candidate receipt records the retained seed build. The launcher relinks protocol-two wrappers in a new directory from those verified static archives, then pins their actual resulting binaries. It builds the baseline afresh with the same toolchain; it does not use the diagnostic `--reuse-static` option.

Archive builds can inherit a parent repository Git banner. The candidate's historical `7539b10` banner is not the llama source identity; the verified source archive and receipt establish the exact candidate revision. This limitation is recorded explicitly in the runtime proof.

## Command

From the repository root, using the existing pinned standalone Python and previously prepared source/build artifacts:

```sh
env PYTHONHOME="$PWD/Dependencies/build/macos15/StandalonePython/python" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/llama_e07.py \
  --output-root .build/translation-continuation-2026-12-01/e07-reproduction \
  --ios-compile
```

The existing candidate seed is `.build/translation-continuation-2026-12-01/llama-prep/candidate-build-r2`; the downloaded source is retained under the same preparation area. The ordinary and trace build sources used for this run are published alongside the build receipts. [Archive metadata](evidence/preparation/archive-manifest.json) and [source metadata](evidence/preparation/source-manifest.json) preserve preparation provenance; model weights, archives, static libraries and executable artifacts remain outside Git.

## Execution order and acceptance boundaries

The [completed state](evidence/primary/state.json) retains every command and exit status:

1. Refresh candidate wrappers, then build the baseline with matching compiler and SDK.
2. Eight sequential native profiles: old/new × target-only ordinary, target-only trace, MTP2 trace and MTP2 ordinary. Trace wrappers observe state and cancellation but are excluded from timing.
3. Require strict UTF-8 output parity between trace and ordinary wrappers, complete same-input recovery and actual natural context-budget coverage. The separate four-token output guard is not called physical context exhaustion.
4. Execute and verify the three upstream rollback, rollback_bound and replay cases, including no skipped cases and an executable SHA checked before and after the run. Upstream replay uses its own multi-sequence settings; it complements the product MTP2 profile.
5. Seven timed processes in A,B,B,A,A,B,A order, with two warmups per process. Three paired blocks use the 29 ordinary cases; one known synthetic stress is retained separately. The [schedule](evidence/primary/timing-schedule.json) and [receipts](evidence/primary/timing-receipts/state.json) pin exact commands/order/seeds/full responses.
6. Configure, build and link a standalone iOS arm64 library, then inspect its Mach-O platform. The [iOS receipt](evidence/primary/ios-generic/receipt.json) proves min iOS18 / SDK27.2 and no signing identity, installation or physical-device execution.

The [profile audit](evidence/review/summary-after-08-profiles.json), [state/trace audit](evidence/review/state-trace-review.json), [timing audit](evidence/review/timing-independent.json) and [semantic review](evidence/review/semantic-review.json) are separate standard-library recomputations from the completed raw results. Their scripts are retained in the review evidence. They did not load models or rerun native tests.

All measured timing outputs are the complete retained strings after the existing UTF-8 replacement decode and edge whitespace stripping. Equality of those strings does not assert equality of uninterpreted C-buffer bytes. Functional comparisons use strict UTF-8 and are reported separately. The known synthetic stress omits one of twelve repeated units in both runtimes despite code0; this is not shortened work counted as a speed improvement. The separate lifecycle long input preserves all eight entries.

## Decision and preservation

The [root decision](evidence/e07-decision.json) defers product promotion. Ordinary speed differences are small and comparable to control drift. Native-process footprint is promising, while RSS and Metal metrics differ and cannot be added or equated to whole target-app memory. E11 rechecks physical target-device access and the target application's memory/lifecycle; the standalone generic iOS library is not a device result. Modern Mac continues using the accepted MLX control, and existing iOS/Android runtimes are retained.

The [evidence index](evidence-index.json) separately records original/public SHA values. Published text sanitizes local paths and the local Mac identifier; full synthetic inputs and outputs are preserved. All original results, frozen inputs and binaries remain on the M1. None of the commands installs an application, changes user models/settings/history, or publishes/pushes a release.
