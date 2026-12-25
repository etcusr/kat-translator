# Android 0.7.7 (37) · Model tests only in Quick Setup

Device performance and speech-model tests now run only when you start them in Quick Setup. Switching two-way translation or returning to the app no longer starts a test. Auto uses the saved compatible result or a verified default; manual choices remain unchanged. Installed models still prepare automatically.

Signed APK removes automatic model benchmarks from the main interface and preserves compatible saved profiles. In-place update and verified model preservation passed on ARM64 emulator.

[APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.7/kat-translator-0.7.7-arm64.apk) · [Release](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.7) · [Acceptance](../android/benchmarks/2026-12-25-quick-setup-only-recognition.md).

SHA-256: `66b29c7e6f6537effa45053fc6e433daa2a522f8687d10823c0a4bb8588d6601`
