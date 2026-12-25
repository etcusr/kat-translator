# Fluid Speech Pro Android 0.7.3 (33), optional preview

Normal Android build enables the native engine, not the model download.
The old local-preview package ID, file names, digests and archive root remain
unchanged to retain verified installations. Download is user-initiated through
the ordinary package flow (or Import). No model weight is bundled in APK.
The existing signed migration path, manual ASR preferences, history and models
are not reset. No Apple, Windows, TinyASR, Whisper or SDK pin changes here.

## Scope and policy

* Manual: 25 languages, explicitly selected, audio up to 30.0 seconds; no native
  detected language is claimed. Unknown literal tokens preserve original text
  and prevent translation. The user can retry in Whisper.
* Auto: verified installed model only; RU/UK explicit single-direction voice
  source, sufficient memory (total >= 5.5 GB, memory saving disabled), baseline
  would be Whisper or missing. Preserve existing available faster recognizers,
  explicit manual choices, legacy policy and two-way/auto-language route.
  A >30 s request routes to verified Q8/F16 Whisper (visible runtime notice)
  or asks the user to install/choose a recognizer; no automatic download.
* Runtime rejects memory pressure and unsupported requests. No claims of
  physical chip/thermal performance or full multilingual quality.

## Provenance and license

[Fluid Speech Pro by FluidVoice-Labs](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro)
and [official ONNX export](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-onnx/tree/fa588e9f87f1b9ad0ca2e2d8f7eaf84dc3803581),
CC BY 4.0, based on [NVIDIA Parakeet TDT v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)
and [Moondream Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra), both CC BY 4.0.
[CC BY 4.0 license](https://creativecommons.org/licenses/by/4.0/).
Kat modified activation precision (MatMulNBits accuracy_level=4: 267 encoder,
3 joiner nodes; external weight bytes unchanged). Archive:
`fluid-experiment.tar.bz2`, 726424587 bytes,
SHA-256 `a1dab28f73422ceea211f5167a2d53d21761a042aea2e72f2e8e457657c3fb83`.
Historical NOTICE inside exact immutable archive describes its preparation as
experimental/not released; distribution as optional preview is a later status
change, not a license change. Retain all attributions; preserve exact identity.
The remote release asset URL must be checked for matching bytes/hash before
publishing the APK. The ordinary runtime uses the existing Sherpa/ORT stack.

## Actual acceptance (disposable 8 GB ARM64 API36 emulator)

* Full local JVM suites: app 201, inference 72, no failures/errors; four
  pre-existing/opt-in skips in aggregate. Normal unsigned release build plus
  acceptance/debug and instrumentation APKs compiled. Source readiness,
  release notices and zip alignment checked. Signed release 33 SHA-256
  `db9e0e0d0ee9bd346d5df81119c196ccb39b575cd3caa068da3c61aee05ab0e0`.
* Real official signed 32->33 `adb install -r`, no uninstall. Existing
  EN->RU sentinel history "Coffee costs five dollars." / "Кофе стоит пять
  долларов.", manually selected Whisper and five verified GigaAM files
  (all SHA-256 identical before/after, receipt retained). Fluid showed
  Not installed and did not auto-download.
* Signed 33 actual Models UI: Imported exact local 726 MB archive through
  Android document picker. Full extraction/verification completed; UI
  Downloaded and verified then Use for recognition. Explicit EN semantic
  negation/time and RU greeting/time decoded and translated correctly.
  Explicit 63 s input rejected with ordinary preview guidance. English FLEURS
  unknown-token example retained unknown markers/raw transcript, empty
  translation and explicit choose Whisper/retry warning. No microphone used.
* Actual ART JNI harness linked the exact signed APK library bytes and current
  Kotlin classes. All 51 cases produced runtime-labelled transcripts:
  24 FLEURS (8 languages), one synthetic preview for each advertised language
  (25), two EN/RU controls. Warm total 17.269 s (FLEURS 13.194 s), cold load
  3.644 s; not directly compared as paired speed to prior hardware/setup.
  Four cases contained literal unknown tokens, including Greek preview;
  manual warning gate is necessary. Auto/VI/480001-frame rejected, silence
  returned No speech detected, cancel 0.651 s, same owner reuse and release
  passed. See production-art-summary.tsv and FluidProductionArtProbe.java.
* Prior same-corpus controlled A/B: 36 short/medium clips 190.182 s Whisper
  vs 12.999 s Fluid (14.63x) with 25 vs 27 edits/607 words; 24 FLEURS 128.129
  vs 11.362 s, 16 vs 23 edits/560 words. RU 0/45 vs 0, UK 1/43 vs 0; other
  languages had regressions or unknown tokens. Long 63 s and dense 189 s
  not admitted. No claim of all 25 languages matching Whisper quality.
* Opt-in actual product instrumented `FluidProductionFlowTest` PASS: separate
  acceptance package, exact verified Fluid only. Native RU Auto chosen,
  explicit Whisper preserved, two-way and EN excluded; Russian fixture
  recognized and translated via product route. Initial test-harness-only
  pre-seed failure corrected by creating the acceptance package root through
  the app (not shell-owned). No product source change was needed.
* Same opt-in product test with exact verified Whisper Q8 (874188075 bytes,
  SHA-256 317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1)
  and 64.44 s real Russian fixture: short Fluid Auto -> long Q8 with visible
  Whisper route and nonempty translation -> Fluid remains planned for next
  short input. PASS, 25.707 s for both imports and test setup. The rerun
  fixed only fixture-directory read permission, not app behavior.
* The 24 FLEURS outputs from normal production ART were 24/24 string-exact
  to prior matched accuracy4 benchmark; thus the prior 23 vs 16 edits/560
  comparison still applies to these identical transcripts.

### Broader emulator regression scope and limits

A 32-test extra instrumentation group initially had 10 configuration or
fixture-dependent failures (fresh AVD Wi-Fi then unseeded TinyASR/Index,
plus view/preparation expectations). First attempt with onboarding open was
stopped; completed normal onboarding and enabled opt-in arguments.
Verified package lifecycle 5/5, updater archive/cadence/controls/settings
5/5, language flags 3/3 including extreme text scale, recognition missing
model notice 1/1, menu navigation 2/2, parity details 2/2. Then reran the
model/network-sensitive 13-test subset on offline emulator with exact
TinyASR EN/RU/UK and Whisper Q8: 11/13 passed. Loopback TLS transfer 4/4
(resume/cancel/storage/consent) passed; language swap 4/5, workspace
navigation 3/4. Four TinyASR direction swaps 21/27/20/26 ms, 0 reloads,
explicit Whisper swap 0 reloads.

Two remaining failures: recorded-fixture language swap expects persistent
recognition readiness after import; actual first EN result was correct but
ready=false, existing unchanged MediaCachePolicy requires total RAM >=
11.5 GB to retain after processing (this AVD 8 GB). Landscape voice
navigation expects a pre-prepared voice.record control; test environment
suppresses automatic load and does not prepare. These cases are not passed.
Existing Index9B text-cancel test was attempted without its required
Index9B fixture and cannot be accepted on this setup (no forced download
or memory policy changes). Other physical/shared-model-dependent tests
outside this focused regression set were not run; no whole-device suite
or physical performance claim. Full JVM suites and scoped Fluid, signed
migration, verified archive, language/quality and actual long fallback
gates above passed.

### Follow-up memory/readiness fixture acceptance

Both residual non-Index failures were re-run successfully on a fresh isolated
ARM64 API36 AVD with 16 GB RAM (actual MemTotal 16358160 kB), offline, exact
verified TinyASR EN/RU/UK and Fluid packages installed simultaneously.
No app code or cache policy changes. Original retention assertion now passes:
both EN->RU and RU->EN real imported fixtures backend TinyASR, ready=true,
reloads=0. Landscape test explicitly prepares the verified real Tiny/Vox
voice route before the original orientation and control-display assertions;
all original assertions retained. Both tests PASS (11.052 s total).
Thus 31/32 unique cases in the scoped supplementary regression suite passed
with correct fixtures/settings; remaining Index9B text-cancel was attempted
without its required exact model, unavailable in checked project QA/local
translation model paths. Not accepted, no download or production bypass.
This does not represent every Android test requiring physical hardware/other
model sets. Separate Fluid short+long product test, 51 native cases and
signed update migration passed as described above.

### Published production smoke

Public source commit 5561b040b22a308339962342f16762d808087a79, Android release 0.7.3 (33), model release models-fluid-speech-pro-accuracy4-v1, site and update feed commit 385a6eda16af5f4769710c7edba91a011e8996b6. Public GitHub asset digests/byte counts and HTTPS 200 length matched both exact APK and model. All four guides and both site download buttons verified. Fresh isolated signed 33 emulator with automatic update checks disabled opened the live feed on explicit manual check and displayed “You have the latest version”. New model appeared as optional Preview, 726.4 MB, Not installed, Download and Import. No download initiated; no Fluid payload, no install offered. Only the test AVD was removed. No physical device or personal data touched.
