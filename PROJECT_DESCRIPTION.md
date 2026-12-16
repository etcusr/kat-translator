# Kat translator

**English** | [Русский](PROJECT_DESCRIPTION.ru.md)

Working title: **Kat translator**.

**Short description:** Offline AI translator.

Kat translator uses on-device AI models to translate speech, typed text and text in images on iPhone, Apple Silicon Mac and ARM64 Android devices. Choose your languages, download the models and translate without an internet connection.

- Voice input, audio import and text translation; phone cameras and image files, photo library or clipboard where supported.
- On-device speech recognition, translation and speech output for supported languages.
- Language search, favourites and quick direction switching.
- Text copying, translation history and sharing of generated audio.
- A choice of models and voices, with voice previews.
- Categorized Apple settings with models, voices and Quick setup; package downloads with pause, resume and scoped Cancel all.
- Russian, English, Spanish and Turkish interface languages.

Offline is the default. In Auto, voice stays local. Text and selected images can use ChatGPT and fall back to an installed model. With separate permission, Online can share the final microphone transcript. An online image request includes the entire image. Imported recordings and speech output remain local. Switching to Offline preserves consent. You can revoke it separately from signing out.

Recognition, translation, speech output and camera support depend on the language, selected model and device. Models may require several gigabytes of storage. Translations can contain errors, including numbers, names and times. Check important information against the original.

## Project metadata

Current releases, platform differences and verification limits: [CURRENT_STATE](docs/CURRENT_STATE.md). This product description is not a claim of complete feature or language parity across platforms.

[Android 0.5.1 and device tests](docs/benchmarks/android-vox-after-2026-12-16/README.md) · [Android 0.5.0 and Apple 1.4.0 candidates](docs/publication/kat-2026-12-16.md) · [iOS · iPhone & iPad](https://apps.apple.com/app/kat-translator/id6822496243?platform=iphone) · [macOS · Apple Silicon](https://apps.apple.com/app/kat-translator/id6822496243?platform=mac) · [Android · APK 0.5.0](https://github.com/etcusr/kat-translator/releases/download/android-v0.5.0/kat-translator-0.5.0-arm64.apk)

- Display name: `Kat translator` (same in RU and EN).
- iOS project/scheme: `OfflineTranslator`; macOS: `KatTranslatorMac`; Android: Gradle `app`/`inference`.
- iOS bundle identifier: `app.kattranslator` (selected on 2026-10-14; extension `app.kattranslator.downloads`; ordinary updates retain the same identity and downloaded models). The Mac App Store build uses the same `app.kattranslator`; the direct Mac build uses `org.openoffline.translator.mac`. Android application ID: `org.openoffline.translator.android`.
- Visual direction and logo candidates: [Brand notes](docs/branding/README.md).
- Current implementation, download dependencies and verification: [current state](docs/CURRENT_STATE.md), [download notes](docs/IMPLEMENTATION-language-downloads.md).
