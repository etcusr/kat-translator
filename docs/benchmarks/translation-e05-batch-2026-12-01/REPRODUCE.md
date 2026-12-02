# Reproducing E05: bounded OPUS batching

**Recorded status: accepted for tested Mac Text/OCR paths; fresh app build and 7/7 hosted tests passed.** This document records the current reproduction procedure. Writing it did not run a build, benchmark, model hash, test, signing operation or device operation. Application results and the final stage decision are recorded separately by the research owner.

## Execution boundary and retained inputs

Use Commander — M1 Max and call get_config first. Proceed only when host_id is m1-max. All commands below run from:

~~~sh
cd "${KAT_REPO:?Set KAT_REPO to the project checkout}"
~~~

Reserve the M1 Max 64 GiB through COORDINATION.md. Run builds, model verification and measurements sequentially, with no competing Simulator, Xcode or GPU activity. Examples use new e05-reproduce-* outputs; if one already exists, choose another new name throughout the relevant sequence. Preserve every interrupted or failed attempt. Never execute a completed historical schedule again in its existing directory.

The checkout alone is not sufficient. Reproduction requires the retained local model packages, StandalonePython/OpusPython runtime, metrics dylib, pre-E05 source snapshot, CPU4.6 build archives, research library and original E05 evidence. Restore a missing prerequisite from its pinned retained original into isolation; do not silently substitute a new model, precision, runtime or corpus.

Required reference artifacts are below. SHA256 values describe the retained E05 inputs, rather than a promise that a future compiler emits the same signed whole-file binary.

| Artifact | Required reference |
|---|---|
| Pre-E05 commit | f1dbf2f25ad7940b175cf4cb06237cf4946a88c0 |
| 16-file baseline manifest | .build/translation-continuation-2026-12-01/e05-integration-baseline/manifest.json — 50ec90d6e428c890dd5cd323e5f90daf3a153607d48115ce458ae148d62710e7 |
| Baseline Python worker in baseline tree | cf969d13cbe5a0934c4dd4a439557d81a29be879380d25ee569badfe1d2e9cab |
| E05 production Python worker | aa7b10c4fd98542e55c2e83f8bba6520f4711613364cbbfdbd55df61120b23d1 |
| Big model manifest, e04b-mps/pytorch-model-pins.json | 34e291851d78c049c0bdff3debb1e42a0ff50b3da8fb39fae75b1b9d139f4b4c |
| Directions model manifest, e04a-cpu/model-pins.json | d8aa3fd52f44f227d3fde0990e4dd36b760b4e4c7ee687c8a57438089f868f98 |
| Big original corpus, e05-big-pytorch/corpus.json | e8e0fe8357b80c625d0270cf2ef69434bc7a9997a93de31603c1a6475b36de01 |
| Big derived corpus, e05-big-pytorch/batch8-derived-corpus.json | 5552496e6e60bbe54e7ca38bc4a3c5e4363966df3b5777bfcb6a0d28154e64bc |
| CPU4.6 scalar library, e04a-cpu/build-4.6.0/OpusRuntime.framework/Versions/A/OpusRuntime | cab4de08fb50405ee413681acbbc4bf11681ef932912d635371624b12d405c74 |
| CPU4.6 research library, e05-directions-cpu/research-build/OpusRuntime.framework/Versions/A/OpusRuntime | 3e9d32dc362ecd564208f04de6e5f8938a95d69c31ff05cd9a78d4670c7c7b47 |
| E05 native r2 production library | 0006f37353fe34225cc2e0142f639624c19834be053123cdb5abc7f5e5f34233 |
| E05 native r2 trace library | e5c682555e46f5714e6965fed4e1fcbe8469a0f2ee253a97dbbf3e20c3464b28 |
| E05 native r2 OpusRuntime.cpp | 821b7ca34fc5b187eac8d5816475557dd60b69f79e4950fa841643afbcf92422 |
| Directions map | f3687584a7c85bb80a5a52e4d84f3a8e57c2e5e5de90abec733cd690f79bcda2 |
| Explicit batch2 quality review | e05-directions-cpu/blind-changes-review.json — 4e6669a9857df398ab409f8401d4107550f031c6f204f73b44c225e6729bd816 |

Unless written in full, e04*/e05* paths in this table are under .build/translation-continuation-2026-12-01. The direction map is .build/translation-experiments-2026-12-01/direction-map.json. Model manifests contain the full model/tokenizer file pins. Stage pins additionally fix scripts, metrics, copied workers/libraries, corpora and schedules; retain both original and newly generated receipts.

## 1. Discovery: use the existing research runtime

Historical discovery is retained in e05-big-pytorch and e05-directions-cpu. Do not overwrite it. These research-adapter comparisons are distinct from the direct production confirmations below.

Big discovery:

~~~sh
python3 -B scripts/research/mac-index-runtime/ct2_e05.py \
  --output-root .build/translation-continuation-2026-12-01/e05-reproduce-big-discovery \
  --backend pytorch \
  --runtime-label current-pytorch-mps-float16-residency2 \
  --model model-store/research/opus-gpu-pinned \
  --manifest .build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json \
  --device mps --compute float16 --batch8-if-useful
~~~

Directions discovery must reuse the retained CPU4.6 research library:

~~~sh
python3 -B scripts/research/mac-index-runtime/ct2_e05.py \
  --output-root .build/translation-continuation-2026-12-01/e05-reproduce-directions-discovery \
  --backend native \
  --runtime-label ct2-4.6.0-cpu-int8-directions \
  --library .build/translation-continuation-2026-12-01/e05-directions-cpu/research-build/OpusRuntime.framework/Versions/A/OpusRuntime \
  --model .build/translation-experiments-2026-12-01/models/opus-directions \
  --manifest .build/translation-continuation-2026-12-01/e04a-cpu/model-pins.json \
  --direction-map .build/translation-experiments-2026-12-01/direction-map.json \
  --corpus scripts/research/mac-index-runtime/ct2_e05_directions_corpus.json \
  --device cpu --compute int8_float32 --batch8-if-useful
~~~

Do not replace --library with --native-source in the changed production tree. ct2_prepare_native.py intentionally hard-pins the old OpusRuntime.cpp SHA eac4fd80974d89f5be9cb62ad0e83a5538f2a9da86ba1ea483bbae307925ec9e. E05 changed that production source. Keep the guard; a missing research library requires the pinned old source and archives in a separate isolated tree.

The batch8 flag is conditional, not an instruction to force execution. The original Big gate passed after useful batch4 results and exact segment parity. The original directions gate failed because batch4 changed an output; no directions batch8 series ran. Retain the new gate receipt even when it declines execution.

The Big adapter still uses the scalar-compatible production Engine for initialization, but its discovery batch generation is research code. A current rerun records its current helper/worker hashes; it does not retroactively change the historical pins.

## 2. Direct Big production confirmation and lifecycle

Preparation freezes the old scalar worker, actual E05 production worker, corpus and schedule without inference:

~~~sh
python3 -B scripts/research/mac-index-runtime/e05_production_confirm.py \
  --output-root .build/translation-continuation-2026-12-01/e05-reproduce-big-confirmation \
  --baseline-root .build/translation-continuation-2026-12-01/e05-integration-baseline \
  --e05-evidence .build/translation-continuation-2026-12-01/e05-big-pytorch \
  --model model-store/research/opus-gpu-pinned \
  --manifest .build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json
~~~

Run the real MPS probe with the retained standalone Python 3.11 and the explicit PyTorch environment. The system Python used by the controller does not supply Torch:

~~~sh
python3 - <<'PY'
import os
import subprocess
import sys
from pathlib import Path
sys.path.insert(0, str(Path("scripts/research/mac-index-runtime").resolve()))
from ct2_series import PYTHON, environment
command = [
    str(PYTHON), "-S", "-B",
    "scripts/research/mac-index-runtime/e05_production_probe.py",
    "--confirmation-root",
    ".build/translation-continuation-2026-12-01/e05-reproduce-big-confirmation",
    "--output-root",
    ".build/translation-continuation-2026-12-01/e05-reproduce-big-probes",
]
raise SystemExit(subprocess.run(
    command, env=dict(os.environ, **environment(pytorch=True)), check=False
).returncode)
PY
~~~

The environment pins PYTHONHOME to Dependencies/build/macos15/StandalonePython/python, PYTHONPATH to Dependencies/build/opus-gpu/OpusPython, disables user packages and network model access, and sets PYTORCH_ENABLE_MPS_FALLBACK=0 and PYTORCH_MPS_FAST_MATH=0. It uses the existing /Applications/Xcode.app/Contents/Developer. The probe observes the stopping-criteria decode phase, cancels at step3, requires empty cancellation output and exact same-input recovery, and separately checks the actual worker subprocess wire. A timer-based wire cancellation is not a decode-phase observation.

After the functional gate passes, execute only the newly prepared stage:

~~~sh
python3 -B scripts/research/mac-index-runtime/e05_production_confirm.py \
  --execute-prepared .build/translation-continuation-2026-12-01/e05-reproduce-big-confirmation
~~~

This directly compares the preserved scalar implementation with production Engine.run_batch, max8 / 960 tokens, individual480 input / 512 output / beam5. It does not multiply discovery speedups.

The fixed schedule has seven blocks: three alternating pairs plus the final control. Three passes over 12 document shapes give 36 completed measured requests per block, 108 candidate requests, 108 paired scalar requests, 36 final-control requests and 252 measured requests overall. Two conditioning passes and two warmups per block add 182 warm/conditioning records. The 12 shapes contain eight original documents and four joined eight-segment shapes: 32 unique segments, eight source documents, zero new independent quality examples.

Keep state, admission, pins, config, all JSONL stdout/stderr, receipts, summary, nested audits and before/after model verification. Preparation and execution reject changed pinned inputs; a completed or failed stage cannot be reused as a fresh run. The scripts do not automatically accept an implementation.

## 3. Native production wrapper from the frozen CPU4.6 archives

The accepted historical wrapper is retained under e05-native-production-r2. Reuse it for an exact retained-artifact check, or build a new wrapper into a new output from the same pinned E05 source and frozen archives:

~~~sh
python3 -B scripts/research/mac-index-runtime/e05_native_build.py \
  --build-dir .build/translation-continuation-2026-12-01/e04a-cpu/build-4.6.0 \
  --output-dir .build/translation-continuation-2026-12-01/e05-reproduce-native-production
~~~

The helper recompiles the production wrapper and a separate diagnostic trace library. It reuses the CTranslate2 4.6, SentencePiece and auxiliary static archives, original CMake flags and link command; it does not rebuild CTranslate2. The baseline library is hard-pinned. Compare the complete archives list with e05-native-production-r2/receipt.json before executing a future build; the helper records archive hashes and checks stability, while the historical receipt supplies the required reference values. Two main references are:

| Archive | SHA256 |
|---|---|
| libctranslate2.a | fefd8f9cf0d2587e7ed1b4729d264021398eaa31e5b5de5a1f934c7373ce2d3e |
| libsentencepiece.a | 821b975c7943b3479f0f03ad33c12c5bf725a7235526e958c5dcaf7c07c7f726 |

Retain the complete receipt and logs. They record compiler/SDK/argv, source/header/export/CMake pins, archives and outputs. The historical profile is Xcode's C++ compiler, MacOSX27.2 SDK, arm64, minimum macOS15, O3 and GNU++17. If the live source no longer matches E05, restore the pinned E05 source into an isolated copy; do not overwrite unrelated working changes.

The trace library observes only the replica translation scope and sets the ordinary cancellation flag at a real decode step. Never include it in timing schedules. The wrapper build creates only its new framework and does not replace production Dependencies. Earlier packaging failure and r1 outputs remain retained.

## 4. Direct native production confirmation and lifecycle

This example uses the new wrapper from section 3. To use the retained r2 binary instead, set --build-root to .build/translation-continuation-2026-12-01/e05-native-production-r2 and retain that choice in the new pins.

~~~sh
python3 -B scripts/research/mac-index-runtime/e05_native_production.py \
  --output-root .build/translation-continuation-2026-12-01/e05-reproduce-native-confirmation \
  --build-root .build/translation-continuation-2026-12-01/e05-reproduce-native-production \
  --e05-evidence .build/translation-continuation-2026-12-01/e05-directions-cpu \
  --model .build/translation-experiments-2026-12-01/models/opus-directions \
  --manifest .build/translation-continuation-2026-12-01/e04a-cpu/model-pins.json \
  --quality-review .build/translation-continuation-2026-12-01/e05-directions-cpu/blind-changes-review.json \
  --quality-review-sha256 4e6669a9857df398ab409f8401d4107550f031c6f204f73b44c225e6729bd816

python3 -B scripts/research/mac-index-runtime/e05_native_production.py \
  --probe-prepared .build/translation-continuation-2026-12-01/e05-reproduce-native-confirmation \
  --output-root .build/translation-continuation-2026-12-01/e05-reproduce-native-probes

python3 -B scripts/research/mac-index-runtime/e05_native_production.py \
  --execute-prepared .build/translation-continuation-2026-12-01/e05-reproduce-native-confirmation
~~~

The explicit quality-review gate permits the single reviewed batch2 change by exact pair/document/segment identity and full scalar/candidate text. It is not a general permission for differing outputs. The earlier preparation failure from an overly strict parity gate is retained and contains no inference.

The actual timing API is ot_opus_run_batch_direction: max2, budget960, beam5, with ordered item codes and whole-group cancellation. The 16-check functional probe covers scalar/production/trace output parity, item order, individual input/output limits, invalid group and budget, pre-cancellation, observed decode-step3 cancellation, exact same-context recovery, explicit unload and reload. It preserves all full texts. Explicit unload is not an OS memory-pressure test. The production ABI has no native load-counter function; its load-transition records are source-informed. E06 uses a separate research counter.

Five passes over eight four-segment documents give 40 measured requests per block: 120 candidate, 120 paired scalar and 40 final-control requests, 280 overall. Conditioning and warmup add 140 records. The comparison uses the preserved CPU4.6 scalar library and actual CPU4.6 production batch2 API with the same packages. Instrumented trace timings are excluded.

## 5. Source checks

Run these in a separate quiet window, with a new scratch directory when reproducing:

~~~sh
python3 -B -m unittest scripts.validation.test_opus_gpu_worker -v

xcrun swift test \
  --package-path shared/packages/OfflineCore \
  --scratch-path .build/translation-continuation-2026-12-01/e05-reproduce-swift-package-tests \
  --filter 'OpusModelTests|TranslationProgressTests|RetainedTranslationTests|ImageTranslationTests|ConversationPipelineTests'
~~~

The original Python contract run passed 15 tests, and preparation verifies the scalar Engine AST against the pre-E05 snapshot. The original Swift filtered run completed 129 tests: 128 passed and one new fixture failed because an app catalog was incorrectly assumed to exist in SwiftPM Bundle.main. R2 changes that test only. The original targeted retry passed; this is not a claim that the full suite was rerun:

~~~sh
xcrun swift test \
  --package-path shared/packages/OfflineCore \
  --scratch-path .build/translation-continuation-2026-12-01/e05-swift-package-tests \
  --filter testOpusTextUsesReadyWorkWhileVoiceAndQuickStayScalar
~~~

The R2 source manifest is .build/translation-continuation-2026-12-01/e05-swift-integration-r2/manifest.json, SHA256 c83e8460612ecc6b6e9e1492cea92c91871e2115de5e83c20e5e6338a8f610fe. The app-host checks below supply the positive catalog/resource route.

## 6. Fresh app host: prepare, build, seal, run

The existing accepted research host is ~/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3. A reproduction uses a fresh child named e05-reproduce-1. The helper is scripts/research/mac-index-runtime/e05_prepare_app_host.py, SHA256 9c328a243ca5e308d9b203cdb141f9f7cbbe85c7113041312c5566366b52c936. Use template-v2.json: 21 overlays and seven exact test filters.

~~~sh
python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py freeze \
  --template .build/translation-continuation-2026-12-01/e05-app-host-prep/template-v2.json \
  --host-root "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1" \
  --opus-framework .build/translation-continuation-2026-12-01/e05-reproduce-native-production/OpusRuntime.framework \
  --output .build/translation-continuation-2026-12-01/e05-reproduce-app-freeze.json

python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py prepare \
  --freeze .build/translation-continuation-2026-12-01/e05-reproduce-app-freeze.json
~~~

For a retained-r2 check, explicitly select that framework instead. Freeze/prepare reject drift and existing output. They preserve the old project, scheme, signing xcconfig, entitlements, bundle ID and command environment. The research bundle identity remains app.kattranslator.mlxacceptance.e0120261202.r3 and its existing identity remains "-"; this creates fresh source/DerivedData/results, not a new account or container identity. The helper does not regenerate the project or alter accounts, keys, profiles, production projects or user data.

Build only the exact recorded argv, preserving the full log and exit code:

~~~sh
python3 - <<'PY'
import json
import os
import subprocess
from pathlib import Path
p = Path.home() / "Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/preparation.json"
r = json.loads(p.read_text())
env = dict(os.environ)
env.update(r["command_environment"])
raise SystemExit(subprocess.run(r["build_argv"], env=env, check=False).returncode)
PY
~~~

The recorded command uses build-for-testing, arm64, jobs4, disabled parallel testing and the fresh DerivedData. Preserve the existing research sandbox/packaging settings. Source preflight of the old parent-path exception does not prove runtime access.

For models, use the retained verified public research fixtures at:

- Big: ~/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/opus-big
- Directions package root: ~/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/TranslationPackages

Check these against their retained fixture manifest and the pinned model/catalog artifacts before and after the test. They contain owned public-artifact copies, not production user-data symlinks. Big has en-zle/zle-en. The directions root has package-ID directories, receipts and the RU↔DE catalog layout. If absent, the research owner must prepare fresh owned copies from those exact public pins under the allowed parent; do not rerun the original hardcoded fixture creator over an existing directory.

Inspect the built app's existing entitlements:

~~~sh
codesign -d --entitlements :- \
  "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/DerivedData/Build/Products/Release/Kat translator.app" \
  > .build/translation-continuation-2026-12-01/e05-reproduce-signed-entitlements.plist
~~~

This command only reads the signature. The original fresh build produced KatTranslatorMac_macosx27.2-arm64.xctestrun. Use the actual file under the new host's Products; if its name differs, select that newly produced file explicitly rather than an older host's file.

~~~sh
python3 scripts/research/mac-index-runtime/e05_prepare_app_host.py seal \
  --prepared "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/preparation.json" \
  --app "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/DerivedData/Build/Products/Release/Kat translator.app" \
  --xctestrun "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/DerivedData/Build/Products/KatTranslatorMac_macosx27.2-arm64.xctestrun" \
  --signed-entitlements .build/translation-continuation-2026-12-01/e05-reproduce-signed-entitlements.plist \
  --opus-path "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/opus-big" \
  --directions-path "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1/public-fixtures/TranslationPackages" \
  --output "$HOME/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/e05-run" \
  --result-name E05Acceptance.xcresult
~~~

Seal requires unchanged frozen sources/settings, matching fresh TestHostPath, the retained bundle ID and parsed signed entitlements, the exact packaged E05 worker, matching loadable native Mach-O section bytes, and all eight accepted MLX resource pins. Native signing/install-name changes can change the whole-file SHA; the actual packaged SHA is separately recorded. No repeated MLX inference is selected.

Execute the sealed launch record, retaining the full test log and xcresult:

~~~sh
python3 - <<'PY'
import json
import os
import subprocess
from pathlib import Path
p = Path.home() / "Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-reproduce-1/e05-run/launch.json"
r = json.loads(p.read_text())
env = dict(os.environ)
env.update(r["environment"])
raise SystemExit(subprocess.run(r["argv"], env=env, check=False).returncode)
PY
~~~

The seven required filters, all under MacRuntimeTests, are:

| Class / method | Boundary |
|---|---|
| OpusGPUIntegrationTests/testRealReadyBatchesTextOCRAndScalarVoiceParity | Actual Big scalar/ready Text/pre-recognized OCR, return to scalar and worker/resource lifecycle |
| OpusGPUIntegrationTests/testRealDirectionsReadyBatchAndScalarParity | Actual RU↔DE packages, scalar/ready2 parity and cancel/reuse |
| OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse | Existing real Metal direction-cancellation/reuse contract |
| MacIntegrationTests/testOpusCancellationKeepsWarmWorker | Cancellation with a retained warm worker |
| MacIntegrationTests/testOpusReadyBatchWireRetryCancellationAndReuse | Actual worker protocol with a fake engine, ordered retry/cancellation/reuse |
| MacIntegrationTests/testOpusDirectionRoutingOnQueue | Queue routing and unsupported/fallback behavior |
| OpusRoutingTests/testSwitchingRoutesTranslationAndUnloadsPreviousEngine | Route switching, ready forwarding and previous-engine unload |

Require seven PASS, zero skipped, actual E05_APP_OUTPUT full texts and E05_APP_RESOURCE_PINS_OK, sealed resource receipt, complete logs/xcresult and unchanged fixture/source pins. A successful build alone does not satisfy this gate.

The Big app case uses eight known maintenance/travel segments; directions use four known RU→DE delivery segments and one DE→RU museum segment. These are integration checks, not new quality examples. Voice checks cover scalar MT and mode routing, not live microphone/ASR/TTS/audio-session behavior. OCR checks cover already recognized blocks, order, geometry and MT routing, not camera/Vision recognition. A 100 ms request cancellation does not establish a decode phase. Physical iPhone, supported OS profiles, background behavior, whole-app memory pressure, production release/install and Store publication remain separate E11 or release work.

## Interpretation and archival rules

Report each fresh pair delta and initial/final control drift. Above the 5% drift threshold, do not claim a precise speed difference or selectively rerun only a favorable pair. Keep all full answers, error/exit/thermal records and unchanged-input proofs. For paired p50/p95, use the three paired blocks and exclude the final drift control; repeats are repeated requests, not independent quality cases.

First-completed-batch latency is distinct from first token, Voice, TTS or visible UI latency. The original first_token_seconds values are null. Process RSS, footprint and Metal values are sampled, separate, nonadditive metrics; they do not measure whole-app ASR+MT+TTS memory and may miss transient peaks.

The original audit's word “independent” means a separate recalculation from retained raw records and receipts. Its author also prepared part of the harness. It is not an independent blinded quality review or an independent human panel. Preserve the original masked review, explicit exact-output whitelist and later arithmetic/raw-data audit as separate evidence.

Publish only the selected evidence with original/published SHA mapping and documented path sanitization. Keep weights, binary builds, local model packages and private machine paths out of Git. The original ignored raw directories remain intact. No command in this document authorizes a push, account/profile/signing-setting change, Store upload or publication.

## Recorded local dependency integration

After app acceptance, the exact tested native r2 binary/header was installed into the normal Mac OpusRuntime.xcframework slice. The former framework is retained under e05-native-product-install/before-OpusRuntime.framework; its module map is preserved in the new slice. iOS/Simulator slices and container metadata were verified unchanged. See [installation receipt](evidence/e05-native-product-install/receipt.json). Reproduction helpers above create isolated artifacts and do not automatically replace normal dependencies or install the application.
