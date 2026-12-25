# Android 0.7.4 (34) · Automatic local speech-model calibration

Android 0.7.4 (34) is published with automatic local speech-model calibration. On supported devices and languages, compatible installed models are compared using reference speech and actual latency; manual choices remain. An optional 726 MB Fluid Speech Pro download is easier to find. Unknown/wrong-script output is guarded and quiet PCM16 import is corrected. On ARM64 API 36 emulator, 276 JVM tests (four existing skips), 6/6 real app instrumentation, RU both 0/56 words, Tiny faster; UK Tiny 5/58, Fluid 0/58; signed in-place 33→34 preserved preferences. Physical-device speed and general language accuracy are not inferred.

[APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.4/kat-translator-0.7.4-arm64.apk) · [Release](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.4) · [Acceptance](../android/benchmarks/2026-12-24-whisper-latency-current/fluid-speech-pro/auto-calibration-074.md) · [Auto](../AUTO_MODEL_SELECTION.md).

SHA-256: `0324599f46586157da8a0b039459f1c9a21a7097ae274f3c1653714222950922`
