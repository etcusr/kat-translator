# Kat Translator Android 0.7.9 (39)

[Download APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.9/kat-translator-0.7.9-arm64.apk) · [Release and sources](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.9) · [Checksums](https://github.com/etcusr/kat-translator/releases/download/android-v0.7.9/SHA256SUMS)

If you download an update and decide to install it later, Kat keeps the verified file. After a restart or a cancelled installation, open Settings → About → App updates and tap Install update. This applies to downloads made in version 0.7.9 or later.

Install this version over the previous official app. If you are still on 0.7.8, confirm installation when the download finishes. That version can still lose track of a postponed download.

## Verification

- Upgrading the signed app from 0.7.8 to 0.7.9 on an Android 16 ARM64 emulator preserved the selected language pair and translation history. Offline English to Russian translation worked after the upgrade.
- In a separate test build with networking off, we cancelled Android’s installer, stopped and reopened Kat, then tried checking for updates offline. The original verified APK remained available, installed without another download and was removed afterwards.
- 293 tests passed, including all 23 updater tests. Four tests for speech models were skipped. The signing certificate matches 0.7.8. All 16 native libraries passed the 16 KB alignment check.

Android 12+ · ARM64 · 550,171,122 bytes

SHA-256 `59a76458c5f954d39878d993d275c74c1d097ee16d2176bc0a6b470add0004ad`
