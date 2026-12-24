# Android 0.7.2 (32) — faster speech and more convenient updates

**English** | [Русский](android-0.7.2-2026-12-24.ru.md)

Published 24 December 2026 for Android Direct, ARM64, Android 12+. [Download signed APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.2/kat-translator-0.7.2-arm64.apk) · [release, SHA-256 and supplemental source inputs](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.2). Install over the previous official APK. Real signed 31 → 32 in-place upgrade, synthetic history/settings/model preservation and offline translation passed on an ARM64 emulator. Physical phones have not been tested.

- Corrected selected-language flags in Voice, Text and Camera at normal and large text sizes; added flags to Quick Setup.
- Whisper Android runtime 1.9.6: approximately 22% shorter recognition time in matched offline ARM64 emulator tests; fixed-language word error rate 5.97% → 4.75%, automatic language cancellation 6.63s → 0.17s. [Benchmark and limitations](../android/benchmarks/2026-12-24-whisper-1.9.6-ab.md).
- TinyASR v10 whole-file API: faster recognition and cancellation while preserving the previous fixed-language matched transcripts. [Benchmark and limitations](../benchmarks/tinyasr-v10-2026-12-24.md).
- Updated optional Parakeet v3 model; the old downloaded version remains usable until the new package is verified and manually selected. Existing Auto routing remains unchanged; automatic model selection is not overridden.
- In-app update checks in Settings → About → App updates. Automatic metadata check at most once a day, optional reminder once per week per build, explicit opt-out and manual check. Downloads and Android's installation confirmation remain separate actions. [Update guide and trust boundaries](../android/UPDATES.md).
- Includes the already published VoxNexus 0.1.3 optimization and existing Q4_0 weights.

These benchmark results are from matched emulator or recorded-audio tests, not physical-device performance. Existing offline models and automatic recognition routes are unchanged except for the separately verified runtime/optional model updates. Corresponding source inputs include exact Android Whisper 1.9.6 and TinyASR v10 source files; see the supplemental source-input manifest delivered with the release.

APK: 547671333 bytes, SHA-256 `5869f1319de4abc7e23a6ee14bf33cb32d092f73ed079c27c91eadbb4608365f`.

The official update feed is live; signed production build 32 on an isolated ARM64 emulator reported up to date from the live feed with automatic checking disabled, without offering a download or install. Both public asset downloads matched SHA-256 and exact sizes.
