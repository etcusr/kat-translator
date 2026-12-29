# Documentation index

**English** | [Русский](README.ru.md)

- [Windows Direct Preview 0.1.4 (51)](publication/windows-preview-0.1.4-2026-12-29.md) · Main language, Ukrainian and image translation · 29 December 2026
- [Main language and image captions](benchmarks/primary-language-2026-12-29/README.md) · 29.12.2026
- [Mac Direct 1.6.7 (142)](publication/macos-direct-1.6.7-2026-12-29.md) · [Mac App Store 1.6.6 (141)](publication/macos-1.6.6-2026-12-29.md) · 29.12.2026
- [iOS 1.6.6 (155) · Quick Setup, dictation and upgrade checks](publication/ios-1.6.6-2026-12-29.md) · 29 December 2026
- [Adaptive Auto model selection — shared product decision](AUTO_MODEL_SELECTION.md) · 25 December 2026
- [Android 0.8.3 (43)](publication/android-0.8.3-2026-12-29.md) · Translate phrases as you dictate on the Kat keyboard. Replace a selection in your editor with the finished translation. Quick setup buttons scroll with the form in short windows.
- [Apple 1.6.0 / Android 0.7.0](publication/kat-1.6.0-2026-12-23.md) · 23.12.2026

- Local voice transfer on M1 Max ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · OmniVoice, Chatterbox, Supertonic 3 and Piper · 21 December 2026
- [Updated Kat 1.5.0 builds for App Review](publication/kat-apple-1.5.0-90-97-2026-12-20.md) · iOS 90, Mac 97 · 20 December 2026
- [Android 0.6.1 (29) · Thai voices on iPhone and Pixel](benchmarks/thai-voices-2026-12-20/integration.md) · Wayu, MakHam · 20.12.2026
- [Android 0.6.0 (28) release and Apple 1.5.0 submissions](publication/kat-1.5.0-2026-12-20.md) · iOS and iPadOS 87, Mac 96 · 20 December 2026
- [Mac selection translation](macos/README.md) · ⌥1 in direct build 92 and the Brave check · 17 December 2026
- [Kat 1.4.0 submission to Apple](publication/kat-apple-1.4.0-2026-12-15.md) · iOS and iPadOS 84, Mac 90

- Android 0.5.1 (25) · [Russian ↔ Vietnamese on Pixel 9 Pro](benchmarks/android-vox-after-2026-12-16/README.md) · VoxNexus, TinyASR, GigaAM, Whisper
- Russian ↔ Vietnamese on Pixel 9 Pro ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · 25 travel exchanges and 50 synthetic recordings · 16 December 2026
- [Android 0.5.0 and Apple 1.4.0 candidates](publication/kat-2026-12-16.md) · 16 December 2026
- Android 0.8.3 (43) · [Release and checksum](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.3) · [Screenshots](https://etcusr.github.io/kat-translator/screenshots/?language=en&platform=android)

[Pending checks and next steps](open-experiments-2026-12-16.md) · 16.12.2026

- [Index conditional quality, 7 December](benchmarks/index-quality-integration-2026-12-07/README.md) — source integration and backend validation.

- [Apple 1.1.0 local release preparation](publication/2026-10-22/README.md) — copy, gallery, artifacts and remaining gates.

- [Deferred Android parity](android/DEFERRED_PARITY.md) — source checkpoint and resume criteria.

Living documentation exists in two languages: `NAME.md` is English and is the default, `NAME.ru.md` is Russian. Both versions state the same facts and are updated together ([rule](GIT_WORKFLOW.md#documentation-languages)). Dated reports, benchmarks and research notes are evidence of a specific run; they stay in their original language and are not the current specification.

## Start here

| Document | Purpose |
|---|---|
| [README](../README.md) | Project overview, releases, quick links |
| [CURRENT_STATE](CURRENT_STATE.md) | Current releases, verified results, limitations and experiments |
| [Future work](BACKLOG.md) | Deferred product tasks and acceptance criteria |
| [Translation test plan](research/TRANSLATION_TEST_PLAN.md) | Sequential model/runtime experiments, baselines, acceptance criteria and current status |
| [Translation checkpoint](research/TRANSLATION_CHECKPOINT.md) | Current resume point, accepted baseline, evidence and remaining route through E11 |
| Translation resume plan ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) | Completed E10 decisions and current E11 route, exact inputs and observed blockers |
| Index optimization integration plan ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) | Planned conditional instTrans and clock normalization; further compact Index 2B/9B runtime research |
| [E10 outcome](benchmarks/translation-e10-conditional-2026-12-02/README.md) | Hy30 final100, NativeLong and Omni sidecar: complete decisions and limitations |
| Translation continuation prompt ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) | Copyable instructions for a new session after the user-requested stop |
| [ARCHITECTURE](ARCHITECTURE.md) | Code map, shared and platform layers, build commands |
| [Publication queue](publication/OPEN_QUESTIONS.md) | What remains before App Store / Google Play publication |
| [Project description](../PROJECT_DESCRIPTION.md) | Product description and identifiers |

[iPhone Simulator checks](../scripts/simulator/README.md) — repeatable settings and navigation tests without a physical phone.

## Platforms

| Document | Purpose |
|---|---|
| [Mac](macos/README.md) | Translating a selection with ⌥1, first-time access, direct and Mac App Store builds, packaging and testing |
| [Android app](../apps/android/README.md) · [Android install and build](android/INSTALL.md) · [Android architecture](android/README.md) | Android release, build and porting history |
| [Platform layout](android/PLATFORM_LAYOUT.md) | Directory map shared by all platforms |
| [Android package storage](android/PACKAGE-STORAGE.md) · [Android media runtime](android/MEDIA.md) | Technical references |
| [OPUS Big](IMPLEMENTATION-opus-big.md) | OPUS engine and direction packages |
| [Shared model store](../model-store/README.md) | Local cache of weights for development |

## Rules and licensing

| Document | Purpose |
|---|---|
| [Licensing](LICENSING.md) | GPL-3.0-or-later for Kat's code; third-party terms; source kit |
| [Repository privacy](REPOSITORY_PRIVACY.md) | What may and may not be committed |
| [Git workflow](GIT_WORKFLOW.md) | Commits, releases, public history, documentation languages |
| [Contributing](../CONTRIBUTING.md) | How to propose changes and report bugs |
| [Branding](branding/README.md) · [Processing animations](branding/loading-animations/README.md) | Icon, theme, animations |

## Dated evidence (original language)

- [Hy-MT3 1.8B / Index 2B screening, 2 December](benchmarks/translation-e02-hymt3-2026-12-02/README.md) — seven M1 Max blocks, full outputs and two blind reviews; tested greedy profile not promoted, numerical speed comparison inconclusive due to control drift.

- [Apple MLX integration, 2 December](benchmarks/apple-mlx-integration-2026-12-02/README.md) — modern 0.32.5, independent compatible 0.32.2, six Mac hosted checks and iOS simulator verification; no installed or Store update.

- [Translation models and runtime review, 1 December](research/translation-models-2026-12-01.md) — Hy-MT3, unchanged Index checkpoints, CTranslate2 MPS, MLX updates and proposed comparisons; source research, not a new benchmark.
- [M1 Max baseline and MLX 0.32.5, 1 December](benchmarks/translation-e00-e01-2026-12-01/README.md) — E00/E01 timings, blind quality review and native bridge evidence; historical screening; the subsequent 2 December integration is recorded separately.
- `publication/*-2026-10-*.md` — store builds, privacy, licensing and runtime acceptance reports. Key ones: [Mac App Store builds](publication/macos-appstore-build-2026-10-14.md), [runtime acceptance 50/69](publication/runtime-acceptance-2026-10-14.md), [model download privacy](publication/model-download-privacy-2026-10-14.md), [localizations](publication/2026-10-14/LOCALIZATIONS.md).
- `licensing/2026-10-*/` — license reviews, notices and dependency source kit.
- `benchmarks/`, `android/benchmarks/` — measurements and device runs.
- `research/`, `android/ASR-OPTIONS.md`, `android/OCR-OPTIONS.md` — research and decision records.
- `maintenance/` — cleanup, migration, signing and source audits. Latest: [project cleanup, 21 October](maintenance/cleanup-2026-10-21.md).
- Historical implementation logs: [IMPLEMENTATION](IMPLEMENTATION.md) (RU), [startup verification cache](IMPLEMENTATION-startup-verification-cache.md) (RU), [language downloads](IMPLEMENTATION-language-downloads.md) (EN), [device testing protocol](../DEVICE_TESTING.md) (RU), [Android feature parity](android/FEATURE_PARITY.md) (EN), [Android interface parity](android/IOS_INTERFACE_PARITY.md) (EN), `macos/2026-10-10-shortcuts.md`, `macos/diagnostics/`, `branding/round-*`, `history/`.
