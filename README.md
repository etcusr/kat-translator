# Kat translator

**English** | [Русский](README.ru.md)

**Published Android release 0.6.1 (29)** · [Install](docs/android/INSTALL.md) · [Release and checksum](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.1) · [Screenshots](https://etcusr.github.io/kat-translator/screenshots/?language=en&platform=android)

Wayu remains the default Thai voice. Kat tries to pronounce names like Suski as words and retains letter readings for codes. The optional MakHam female voice is a separate 82.72 MB download. On Android, open Settings → Voices and samples → Thai. [Thai voices on iPhone and Pixel](docs/benchmarks/thai-voices-2026-12-20/integration.md).

**20 December 2026.** The iOS and iPadOS 1.5.0 (87) and macOS 1.5.0 (96) submissions predate the Thai voice update.

Choose a language pair on first launch. A short device check recommends speech recognition and translation separately. Tap a stage to see what Kat is testing. Use Settings → Models to change the recommendation or download more languages. The release includes VoxNexus MT 0.6B for 31 languages. Index 9B is an optional download for devices with enough memory.

Kat recommends Irina for Russian and Lessac for English. Kat keeps your manual choice. If the recommended voice is missing, Kat uses an installed voice for that language.

Translate speech, text and words in photos on **iPhone, iPad, Apple silicon Mac and ARM64 Android**. Download the models and voices you need before a trip. Offline translation works without an account.

**20 December 2026 · Model selection.** Kat offers VoxNexus (31 languages, when bundled) and Index 9B (149 languages on Apple and 150 on Android). Auto recommends VoxNexus on every device when both languages are covered and the build includes it. Other offline pairs use Index 9B. Auto can keep using an installed Index when VoxNexus is missing. Manually selecting Index keeps it in use. ChatGPT text translation offers 150 languages and variants on Apple and 151 on Android. Balinese is online only. Ukrainian remains available on Android. Choose online mode explicitly and sign in to use it without downloading a translation model. Speech recognition, OCR and playback have separate coverage.

On Android, rounded bars behind the record button follow microphone loudness as on iOS. Pausing dims the bars. With animations disabled, only brightness changes.

**Kat for iOS and macOS** supports optional ChatGPT translation. It requires internet access, an eligible account and permission to send content. Availability depends on your region and plan limits. [Build Kat 1.3.0](docs/publication/apple-1.3.0-build.md).

On iPhone and iPad, Online respects your choice of speech recognizer. Select Whisper to keep using it when you switch translation modes. With automatic recognition, Online prefers TinyASR for supported fixed languages. Voice translation on Mac stays local.

[iOS · iPhone & iPad](https://apps.apple.com/app/kat-translator/id6822496243?platform=iphone) · [macOS · Apple Silicon](https://apps.apple.com/app/kat-translator/id6822496243?platform=mac) · [Android · APK 0.6.0](https://github.com/etcusr/kat-translator/releases/download/android-v0.6.1/kat-translator-0.6.1-arm64.apk) · [Website](https://etcusr.github.io/kat-translator/) · [Current versions](docs/CURRENT_STATE.md) · [Documentation](docs/README.md)

Apple settings bring models, voices and **Quick setup** together. Choose languages, install the packages you need and manage downloads in one place. Voice recording shows microphone activity behind the record button; original recordings and translated speech can be played and shared separately.

Auto tries ChatGPT first for text and images and can fall back to an installed model. On iPhone, iPad and Android, Online mode can also send the final speech transcript with separate permission. On Mac, voice translation stays on the device in all modes.

**Privacy.** Kat starts in Offline mode. For online translation, OpenAI receives your language choices and either text or the entire selected image, including screenshots. Recordings, audio files, speech playback and history stay on the device. Revoke consent in Translation and ChatGPT settings. [Privacy policy](https://etcusr.github.io/kat-translator/privacy/#en). Check important details against the original.

**GPL-3.0-or-later.** [License](LICENSE) · [Third-party licenses](docs/LICENSING.md) · [Repository privacy](docs/REPOSITORY_PRIVACY.md).

## Interface preview

Kat 1.3.1 in the iPhone simulator. [Explore iPhone, iPhone Duo, iPad and Mac in four languages](https://etcusr.github.io/kat-translator/screenshots/?language=en&platform=iphone).

<p>
<a href="site/assets/screenshots/1.3.1/iphone/en/01-voice.png"><img src="site/assets/screenshots/1.3.1/iphone/en/01-voice.png" width="226" alt="Voice translation"></a>
<a href="site/assets/screenshots/1.3.1/iphone/en/02-text.png"><img src="site/assets/screenshots/1.3.1/iphone/en/02-text.png" width="226" alt="Text translation"></a>
<a href="site/assets/screenshots/1.3.1/iphone/en/03-online.png"><img src="site/assets/screenshots/1.3.1/iphone/en/03-online.png" width="226" alt="Sign in with ChatGPT"></a>
</p>

The examples use prepared text. The third screenshot shows the ChatGPT sign-in screen. The video below was recorded in October 2026 using Kat 1.1.0.

[![Watch Kat in action](site/assets/video/kat-ios-demo-poster.jpg)](site/assets/video/kat-ios-demo.mp4)

[33-second demonstration](site/assets/video/kat-ios-demo.mp4): actual translation and Settings in iPhone Simulator, with animated titles. Edited at 1.15× speed, with background music; not a physical-iPhone speed test. [Capture details](docs/publication/ios-demo-2026-10-23.md).

## Features

- Voice input, audio import, text translation, phone cameras and images on Mac.
- Local ASR → MT → TTS, model and voice selection, package downloads and verification.
- Language lists, search and favorites, with separate state for each working mode.
- History of text, original recordings, synthesized speech and images, depending on settings.
- Original and translated audio playback, pause/speed controls, copying and system sharing.
- Russian, English, Spanish and Turkish interfaces.
- In the [direct Mac build](docs/macos/README.md), press **⌥1** for selected text, **⌥2** for a screen region or **⌥3** for clipboard text. Customize these shortcuts in Kat. On first use, Kat helps you allow selection access for the apps you choose.
- In the [Mac 1.4.0 (92) test build](docs/macos/README.md), click a translated block on an image to read it at a larger size. In Voice, Whisper detects which language is being spoken within a supported pair.

The main voice workflow processes a recording after it stops. Recognition previews do not imply verified simultaneous conversation translation. Speed, quality and features are not guaranteed to be identical across all three platforms.

The experimental Apple phrase-preview path uses speech pauses, timestamped sentence boundaries and LocalAgreement with retained audio context. Published phrases are not replaced; only the unpublished tail is completed after stop when full verification is off. Early results can still differ from whole-recording recognition and translation. See the [algorithm, research and device quality checks](docs/publication/voice-streaming-quality-2026-10-22.md).

## Models and platform differences

**Economy speech recognition for iPhone and Mac.** Choose tinyasr in language setup or under Models → Speech recognition. Kat downloads only the packs needed for those languages. Choose the spoken language explicitly with tinyasr. Automatic language detection needs Whisper. Speech recognition, translation and playback have separate settings.

Before generating the Apple project on Apple Silicon, run `rustup target add --toolchain stable aarch64-apple-ios aarch64-apple-ios-sim` and `python3 scripts/build-tinyasr.py`. The script verifies source hashes, compiles the library and prepares the shared speech detector. Builds without the prepared library retain the previous routes. [Terms](docs/LICENSING.md)

**Speech recognition on Android.** During first-run setup, Auto uses tinyasr on devices with the compact profile. Choose Settings → Speech recognition → Economy mode · tinyasr to select it explicitly. The same 33 language packs download separately. A single 33.4 MB pack covers RU/EN/UK. Existing setups retain their selection. (Russian).

**Offline voice on iPhone and Mac.** With automatic playback on, Kat starts loading the installed voice while you speak. This skips early loading when the device is hot or memory saving is on. The voice screen can prepare VoxNexus and tinyasr together. For iPhone builds run `bash scripts/build-vox-runtime.sh iphoneos` with the Metal toolchain and iOS 26 or newer SDK. The framework includes compiled Metal libraries for iOS 18 and an additional tensor library for compatible hardware on iOS 26 or newer. (Russian).

**VoxNexus MT 0.6B Q4_0.** The 362.85 MB model ships as an on-demand resource for iOS and is included in prepared Mac builds and Android builds with `-PkatVox=true`. The license, NOTICE and Gemma terms including section 3.2 are available offline. Check names, numbers and dates.

| Stage | iPhone | Mac, modern release | Android |
|---|---|---|---|
| Index-Translate 9B | llama.cpp / Metal, Q4_K_M, MTP2 | MLX 4bit + MTP2 | llama.cpp / Vulkan, Q4_K_M, MTP; Mali-G715 profile |
| VoxNexus MT 0.6B | Q4_0 / Metal | Q4_0 / Metal | Q4_0 in APK |
| Auto ASR | Whisper Q8 / Metal; Meta for additional languages | Whisper F16 / Metal; Meta for additional languages | Device and language routing with TinyASR, Whisper Q8, GigaAM or Parakeet |
| OCR | Apple Vision + local OCR routing | Apple Vision + local OCR routing | bundled ML Kit for supported scripts; PP-OCR for Russian |
| Initial MT selection | Auto | Auto | Auto |

On iOS, initial language setup recommends Whisper large-v3-turbo Q8 (874.2 MB) for Whisper-supported languages. Existing installations download this new asset once; old F16 files, other models, settings and history are retained. With technical information enabled, Voice exposes **Open audio file** for diagnostic recognition/translation using the existing automatic-speech switch. The native Whisper runtime uses Metal without Core ML.

OPUS Tiny, Big and direction packages are retired. Saved OPUS selections return to Auto. On launch Kat removes installed OPUS packages and unfinished downloads. History, other models, audio and original import archives are preserved. An unsupported pair never enables network translation.

Index reserves space for the response inside its 2,048-token window. Input is split when necessary. [Preflight](docs/benchmarks/translation-preflight/README.md).

**E06 native directions on Mac:** the prepared CT2 cache now retains up to two catalog directions. In a separate hosted application comparison, full request time fell by 52.1–53.4% on the fixed alternating EN↔ES turns, with −1.79% control drift and byte-identical answers. The second direction increased sampled app footprint by about265 MiB. Explicit unload, bounded eviction and cancellation/recovery passed; injected pressure tests do not establish OS event delivery. iOS retains capacity one. Full Voice, device and update acceptance remains E11. [Evidence](docs/benchmarks/translation-e06-residency-2026-12-01/README.md).

## Repository layout

| Path | Purpose |
|---|---|
| `apps/ios`, `apps/macos`, `apps/android` | Platform apps, projects and tests |
| `shared/apple` | Shared SwiftUI screens, AppModel and Apple adapters |
| `shared/packages/OfflineCore` | Swift data models, pipeline, storage, policies and tests |
| `shared/native` | C/C++ runtimes and Python workers |
| `assets/catalogs`, `assets/bundled` | Package catalogs and small shared resources |
| `model-store` | Shared local model cache, excluded from Git |
| `Dependencies` | Pinned versions, vendor sources and build dependencies |
| `scripts`, `tests`, `Tools` | Builds, diagnostics, shared fixtures and local import |
| `docs`, `.build`, `dist` | Documentation; local outputs; installers |

[Detailed layout](docs/android/PLATFORM_LAYOUT.md). The old `App/`, `Packages/` and `Native/` paths in earlier documents predate the migration. Source code is in Git; model weights, installers and local data are stored separately. Check the working tree and current versions before making changes.

## Build and validation

The build host is an Apple Silicon Mac with Xcode, CMake/Python and prepared pinned dependencies. These are not end-user requirements. Model weights and the complete environment are not included in Git. Run the commands below from the repository root; building does not install the app.

```sh
# Shared Swift policies
swift test --package-path shared/packages/OfflineCore --scratch-path .build/core
# Catalog consistency
python3 scripts/generate-model-catalog.py --check
# iPhone: native dependencies must already be prepared
python3 scripts/generate-project.py
xcodebuild -project apps/ios/OfflineTranslator.xcodeproj -scheme OfflineTranslator \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

Apple dependency preparation: `scripts/build-whisper.sh`, `scripts/build-translation.sh`, `scripts/fetch-speech-runtime.py`, `scripts/prepare-speech-recognition.py`; additional runtimes depend on the selected configuration. Full platform instructions: [Mac](docs/macos/README.md), [Android](docs/android/INSTALL.md), [current status](docs/CURRENT_STATE.md).

Xcode generators define project membership. Local iOS signing settings live in `apps/ios/Config/Signing.local.xcconfig` (ignored). Since October 14, the iOS Bundle ID is `app.kattranslator`, with `app.kattranslator.downloads` for the extension. Build46 with the new ID is installed; models, history and settings have been migrated and verified. The old app is retained separately. [Results and limitations](docs/maintenance/ios-kat-migration-2026-10-14.md). Preserve bundle IDs, signing identity, models and data during ordinary updates. Build numbers increase independently; versions change during release preparation. After an iOS version change, the generator synchronizes the widget version.

Hardware tests are separate from unit tests and compilation. Do not run instrumentation alongside manual translation or another intensive experiment on the same device. [Current results and remaining checks](docs/CURRENT_STATE.md).

## Documentation

- [Documentation index](docs/README.md) — all living documents in English and Russian.
- [CURRENT_STATE](docs/CURRENT_STATE.md) — current versions, implemented changes, limitations and evidence.
- [Publication queue](docs/publication/OPEN_QUESTIONS.md) — what remains before App Store / Google Play publication.
- [Architecture](docs/ARCHITECTURE.md) — components, key files and builds.
- [Android](docs/android/README.md), [Mac](docs/macos/README.md), [iPhone testing](DEVICE_TESTING.md).
- [Publication preparation](docs/publication/2026-10-22/README.md) — dated preparation materials, not a published app.
- [Animations](docs/branding/loading-animations/README.md), [branding](docs/branding/README.md).
- [Previous README](docs/history/README-before-2026-10-12-sync.md) — archived details of earlier iterations.
