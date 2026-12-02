# E06 retained inputs and reproduction

This experiment ran only on the verified M1 Max 64 GiB. Heavy commands are serial and require the local coordination window to be free of other builds, Simulator and GPU jobs. Run commands from the repository root. Use a fresh output directory for every attempt; preserve previous records.

## Fixed inputs

The model manifest is [retained here](evidence/e04a-cpu/model-pins.json). The research library is the already built E05 CPU 4.6.0 library, not the live source rebuilt after E05 product integration:

- Library: `.build/translation-continuation-2026-12-01/e05-directions-cpu/research-build/OpusRuntime.framework/Versions/A/OpusRuntime`, SHA256 `3e9d32dc362ecd564208f04de6e5f8938a95d69c31ff05cd9a78d4670c7c7b47`.
- Model root: `.build/translation-experiments-2026-12-01/models/opus-directions`; exact file pins are in the manifest.
- Corpus: `scripts/research/mac-index-runtime/ct2_e06_directions_corpus.json`, SHA256 `2688770bf149a312e84ccb6de3826ab0ae54565c8c44ac02b5d46be8de647ee1`.
- Direction map: `.build/translation-continuation-2026-12-01/e05-directions-cpu/direction-map.json`, SHA256 `f3687584a7c85bb80a5a52e4d84f3a8e57c2e5e5de90abec733cd690f79bcda2`.
- CTranslate2 CPU INT8_FLOAT32, four threads, beam five, batch one. One versus two prepared resident contexts is the measured factor.

The pilot is three passes over four alternating turns. Its predeclared gate is 10% loaded-preparation share. After admission, seven fresh process blocks use capacities 1,2,2,1,1,2,1 with ten corpus passes each. Three pairs and the initial/final control are retained. The [predeclared plan](evidence/e06-directions-cpu/predeclared-plan.json), [schedule](evidence/e06-directions-cpu/e06-residency-schedule.json), and [raw audit](evidence/e06-independent-review.json) identify every command and response.

```sh
env PYTHONHOME="$PWD/Dependencies/build/macos15/StandalonePython/python" \
  PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 \
  Dependencies/build/macos15/StandalonePython/python/bin/python3.11 -S -B \
  scripts/research/mac-index-runtime/ct2_e06.py \
  --output-root .build/translation-continuation-2026-12-01/e06-directions-cpu-reproduction \
  --runtime-label cpu46-directions \
  --library .build/translation-continuation-2026-12-01/e05-directions-cpu/research-build/OpusRuntime.framework/Versions/A/OpusRuntime \
  --model .build/translation-experiments-2026-12-01/models/opus-directions \
  --manifest .build/translation-continuation-2026-12-01/e04a-cpu/model-pins.json \
  --direction-map .build/translation-continuation-2026-12-01/e05-directions-cpu/direction-map.json \
  --corpus scripts/research/mac-index-runtime/ct2_e06_directions_corpus.json \
  --device cpu --compute int8_float32
```

The separate native pool probe has its [plan](evidence/e06-pool-functional/plan.json), [pins](evidence/e06-pool-functional/pins.json), [full results](evidence/e06-pool-functional/result.json) and [27 checks](evidence/e06-pool-functional/checks.json). It does not replace the Swift-owner test.

## Hosted application confirmation

The four source files are frozen by the [integration manifest](evidence/e06-apple-integration/final-manifest.json). The fresh isolated Release host was prepared with the frozen `e05_prepare_app_host.py` schema; E06 is explicitly recorded in its overlay and selected tests. The schema's inherited E05 names are not claims of E05 test reuse. Preparation retains 1,413 source hashes and unchanged project/scheme/xcconfig/entitlement bytes. The [preparation](evidence/e06-app-host/preparation.json) and [build state](evidence/e06-app-build-r1/state.json) identify the exact build. No source was changed after that successful build.

The parent is `~/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3`; the E06 child is `e05-e06-20261201-r1`. Its 15 model files comprise ten fresh APFS clones and five read-only retained RU→DE files, with three research fixture receipts. These are isolated fixtures, not a production model installation or an installation-acceptance receipt. The [fixture manifest](evidence/e06-app-host/public-fixtures-manifest.json) and [sealed resources](evidence/e06-app-host/seal/e05-resources.json) pin the contents. The native app binary SHA256 is `2bb1a9747b3ae596a70dfd4a3d56c419cd9886c0db26150f7a15bc66c32c98ae`; its code/data sections match the accepted E05 bridge. Existing MLX resources were verified without repeating E01 inference.

First launch r1 failed before XCTest connection and produced zero measured requests. Preserve its [state](evidence/e06-app-host/series-r1/state.json) and [diagnosis](evidence/e06-launch-diagnosis.json). r2 changed only test loader search order to prefer the sealed app's embedded frameworks, enabled actual dyld path evidence, and used unique result paths. The app, source, signing settings, entitlements, TCC permissions and process-session handling were unchanged. The [r2 schedule](evidence/e06-app-host/series-r2/schedule.json) records the exact eight launches and their environments.

A reproduction of the existing sealed host uses a new series path:

```sh
/usr/bin/python3 -B scripts/research/mac-index-runtime/e06_app_confirmation.py schedule \
  --sealed-launch "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1/e05-e06-run-r1/launch.json" \
  --fixtures-manifest "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1/public-fixtures/manifest.json" \
  --output "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1/e05-e06-series-reproduction"
/usr/bin/python3 -B scripts/research/mac-index-runtime/e06_app_confirmation.py run \
  --schedule "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1/e05-e06-series-reproduction/schedule.json"
```

The helper refuses stale source/fixture/resource pins and existing output results. If subsequent source changes make the old host stale, create a fresh source-frozen host with the same existing build settings and correct fixtures; do not remove its guards or reuse historical PASS results.

The [independent app audit](evidence/e06-app-independent-review.json) recalculates all 322 timed-block full outputs, 18 actual test executions, eight app PIDs, counters, pairs, drift, sampled and lifetime memory separately. Its [source](evidence/e06-confirmation-prep/audit_app.py) imports only the standard library. The [decision](evidence/e06-decision.json) admits the Mac integration with explicit E11 limits. Neither standalone nor hosted timings establish microphone/ASR/audible TTS, OS pressure delivery, production in-place update or physical-device performance.

## Preservation

The [evidence index](evidence-index.json) separately records original and published SHA256 values. Public text replaces repository/home/device paths; complete synthetic source and translation fields remain unchanged. Full raw files and `.xcresult` bundles remain on the M1. Model weights, app bundles and build products stay outside Git. Existing user models, settings, history and five unrelated modified files were preserved. Rollback of this source stage uses its preceding local commit; it does not delete application data.
