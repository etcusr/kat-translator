# Kat translator

**English** | [Русский](README.ru.md)

**[Android 0.7.9 (39)](docs/publication/android-0.7.9-2026-12-27.md)** · A verified download stays ready to install after you close Kat or cancel the Android installer.

[Install](docs/android/INSTALL.md) · [Release and checksum](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.9) · [Screenshots](https://etcusr.github.io/kat-translator/screenshots/?language=en&platform=android)

**26 December macOS release.** [macOS Direct 1.6.3 (138)](docs/publication/macos-direct-1.6.3-2026-12-26.md) is available. The latest App Store check showed iOS/iPadOS 1.6.0 and macOS 1.5.0. Signed Store builds of 1.6.3 (138) await publication.

**macOS Direct 1.6.3 (138)** · [Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.3/Kat-translator-1.6.3-build138-mac-arm64.zip) · [Installation and SHA-256](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.3) · Apple Silicon, macOS 27+. Developer ID signed and Apple notarized.

**Windows Direct Preview 0.1.0 (47)** · [Installation and updates](apps/windows/README.md) · [x64 and ARM64 downloads and SHA-256](https://github.com/etcusr/kat-translator/releases/tag/windows-preview-v0.1.0-47). The preview installers have no Windows code signature. Translation models are separate downloads.

Wayu remains the default Thai voice. Kat tries to pronounce names like Suski as words and retains letter readings for codes. The optional MakHam female voice is a separate 82.72 MB download. On Android, open Settings → Voices and samples → Thai. [Thai voices on iPhone and Pixel](docs/benchmarks/thai-voices-2026-12-20/integration.md).

**20 December 2026 · [Apple 1.5.0](docs/publication/kat-apple-1.5.0-90-97-2026-12-20.md).** iOS and iPadOS (90) · Waiting for Review. macOS (97) · Waiting for Review. Both builds include the Thai voice update and are set to release automatically after approval.

Choose a language pair on first launch. A short device check recommends speech recognition and translation separately. Tap a stage to see what Kat is testing. Use Settings → Models to change the recommendation or download more languages. The release includes VoxNexus MT 0.6B for 31 languages. Index 9B is an optional download for devices with enough memory.

Kat recommends Irina for Russian and Lessac for English. Kat keeps your manual choice. If the recommended voice is missing, Kat uses an installed voice for that language.

**Development builds · 14 December 2026.** [Selecting a mode and installing models](docs/KAT_DEVELOPMENT.md) · Changes and evidence in Russian ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) · [Open work](docs/BACKLOG.md)

**20 December 2026 · Model selection.** Kat offers VoxNexus (31 languages, when bundled) and Index 9B (149 languages on Apple and 150 on Android). Auto recommends VoxNexus on every device when both languages are covered and the build includes it. Other offline pairs use Index 9B. Auto can keep using an installed Index when VoxNexus is missing. Manually selecting Index keeps it in use. ChatGPT text translation offers 150 languages and variants on Apple and 151 on Android. Balinese is online only. Ukrainian remains available on Android. Choose online mode explicitly and sign in to use it without downloading a translation model. Speech recognition, OCR and playback have separate coverage.

On Android, rounded bars behind the record button follow microphone loudness as on iOS. Pausing dims the bars. With animations disabled, only brightness changes.

Offline AI translation for **iPhone, Apple Silicon Mac, ARM64 Android and Windows (preview)**. Translate speech, text and words in images using models on your device. Download the required models and voices before going offline.

**The cat during model loading.** On iPhone and Mac, seven silent winter scenes play in random order while models load. Translation is available as soon as the models are ready. Reduce Motion shows a still image. Design and iPhone checks ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

**Russian and Vietnamese for travel.** Speech and translation comparison ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian) on iPhone 17 Pro and M1 Max covers 80 human recordings and 40 travel phrases. Online voice mode on iPhone still recognizes speech locally. Check addresses and times in the transcript.

**Optional ChatGPT translation in development builds.** On iPhone choose **Offline**, **Auto** or **Online** during setup, on the main screen or in the camera. On Mac select **Auto** in **Translation and ChatGPT**. Offline is the default. For text and images, Auto tries ChatGPT first and can switch to a compatible downloaded model on a connection or account limit. Online requires ChatGPT. Sign in with an eligible account and explicitly allow sending text and entire selected photos or screenshots to OpenAI. Camera previews, audio imports and playback stay on the device. Kat uses your plan limits, has no paid API fallback and keeps the existing local history settings. On Apple devices Kat remembers your approval when you switch to Offline. To revoke it without signing out, open **Translation and ChatGPT** and select **Forget permission and switch to Offline**. Signing out there also clears permission. Test results ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

At accessibility text sizes on iOS, tap the current translation mode to open a menu with **Offline**, **Auto** and **Online**. Cancelling the request to send content keeps the previous mode. A checkmark closes sheets that normally show Done.

On iPhone and iPad, the voice and text screens stack the two languages at accessibility text sizes. Tap a language and start typing to see the matches. Close the search and dismiss the picker to keep the current pair. In Voices, clear the search to see the bulk download control again. In Text mode, the screen scrolls to the translation when the first part or the complete result appears. At accessibility text sizes, copy, share and clear appear in their own row below the speed and playback controls.

If you tap a package download while offline, Kat shows its size. At accessibility text sizes, Cancel stays at the bottom while you scroll the explanation. You can cancel, reconnect and tap the same download again.

**Quick start on iPhone.** For online translation tap **Allow and sign in** and complete the system sign-in. If the account is already connected, allow the new mode without signing in again. For text and photos you can skip downloads. To speak, select the language pair and tap **Download for conversations**. Turn off speech output to download recognition alone. Missing packages can also be downloaded directly on the translation screen. Kat shows their size, progress and retry action. Metered connections still require confirmation. Quick-start tests ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

**Returning to ChatGPT on iPhone and Mac.** Kat keeps the verified ID token in the device Keychain. When a session expires, Kat may send it to OpenAI during sign-in to skip the account picker. Signing out clears it. An existing account can use this feature once OpenAI issues a new ID token.

**Safari sign-in warning.** The current development build uses a local HTTP return to complete ChatGPT sign-in. If Safari warns about an insecure connection, close the sign-in window and use Offline. The HTTPS callback ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian) is pending a registered iOS client with plan permission and an associated domain.

**Voice on iPhone.** In **Online**, select the spoken language and allow sending transcripts. Kat uses your chosen local recognizer, including Whisper. When recognition is set to Auto, it prefers TinyASR for supported fixed languages. After recording stops, Kat sends the final text to ChatGPT. The audio stays on your phone. You can download the recognition pack from the Voice tab and add a local voice for playback. No local translation model is needed for this microphone mode. Automatic source detection and languages outside tinyasr use other local recognizers where available. Voice translation in **Auto** and **Offline** stays on the device, as does voice translation on Mac. For Russian ↔ English microphone turns up to 160 characters, Kat uses GPT-6 Luna when it is available with low reasoning effort. Other requests keep the standard selection. During recording, Kat can fetch the model list and prepare the local playback voice. iPhone timing and comparison of 48 phrases ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

iOS 1.2.0 introduced native iPad and adaptive iPhone Duo layouts. The [device support checks](docs/publication/ios-device-support-2026-10-25.md) and [25 October review materials](docs/publication/ios-1.2.0-2026-10-25/README.md) describe that release. The separate Kat Acceptance 1.2.0 (75) development app has been updated independently.

[App Store](https://apps.apple.com/app/kat-translator/id6822496243) · [Website](https://etcusr.github.io/kat-translator/) · [Current versions](docs/CURRENT_STATE.md) · [Documentation](docs/README.md)

Apple settings bring models, voices and **Quick setup** together. Choose languages, install the packages you need and manage downloads in one place. Voice recording shows microphone activity behind the record button; original recordings and translated speech can be played and shared separately.

The experimental phrase-by-phrase voice mode is optional and may miss or change words. The interface audit ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian) covers preparation limits and tested workflows.

**Privacy.** History is stored locally. Offline translation works on your device after model downloads. Online features send the selected content to OpenAI. Check important numbers, names and conditions against the original.

**GPL-3.0-or-later.** [License](LICENSE) · [Third-party licenses](docs/LICENSING.md) · [Repository privacy](docs/REPOSITORY_PRIVACY.md).

## Interface preview

Upcoming Apple update; iPhone simulator captures. [All languages and capture details](docs/publication/2026-10-22/README.md).

<p>
<a href="site/assets/screenshots/2026-10-22/ios/en/01-text.png"><img src="site/assets/screenshots/2026-10-22/ios/en/01-text.png" width="240" alt="Text translation"></a>
<a href="site/assets/screenshots/2026-10-22/ios/en/07-voice.png"><img src="site/assets/screenshots/2026-10-22/ios/en/07-voice.png" width="240" alt="Voice translation"></a>
</p>

Voice previews use prepared example text; they show interface layout, not an inference test.

[![Watch Kat in action](site/assets/video/kat-ios-demo-poster.jpg)](site/assets/video/kat-ios-demo.mp4)

[33-second demonstration](site/assets/video/kat-ios-demo.mp4): actual translation and Settings in iPhone Simulator, with animated titles. Edited at 1.15× speed, with background music; not a physical-iPhone speed test. [Capture details](docs/publication/ios-demo-2026-10-23.md).

## Features

**iPhone test build 1.5.0 (93)** · Screen and voice shortcuts ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)). In Kat, open Settings and tap Add next to Screen translation. Confirm Kat-preview in Shortcuts. On a supported iPhone, go to Settings → Action Button, swipe to Shortcut and choose Kat-preview. If you already use it, keep your current shortcut. Kat-preview translates a screenshot locally with VoxNexus and sends the image to Quick Look. Kat-screen opens the interactive result in Kat. Kat-voice takes a shared audio file. Translation styles are available in Online only. Tap Pronunciation on a result for a reading guide.

To translate a saved screenshot in the current iOS source build, open Settings → Choose a screenshot without a shortcut. Pick one image. Kat opens the result without asking to use the camera. Choose Offline for local translation.

- Voice input, audio import, text translation, phone cameras and images on Mac.
- Local ASR → MT → TTS, model and voice selection, package downloads and verification.
- Language lists, search and favorites, with separate state for each working mode.
- History of text, original recordings, synthesized speech and images, depending on settings. On iOS, tap Show full text to expand a long entry. Both copy buttons include the entire text even while collapsed.
- Original and translated audio playback, pause/speed controls, copying and system sharing.
- Russian, English, Spanish and Turkish interfaces.
- In the [direct Mac build](docs/macos/README.md), **⌥1** translates selected text or opens quick entry/dictation when nothing is selected; **⌥2** translates a screen region. The final quick translation is copied automatically. In the Mac App Store build, selection is passed through macOS Services; use the service menu if the source app does not honor its shortcut. Customize the available shortcuts in Kat.

The main voice workflow processes a recording after it stops. Recognition previews do not imply verified simultaneous conversation translation. Speed, quality and features are not guaranteed to be identical across all three platforms.

The experimental Apple phrase-preview path uses speech pauses, timestamped sentence boundaries and LocalAgreement with retained audio context. Published phrases are not replaced; only the unpublished tail is completed after stop when full verification is off. Early results can still differ from whole-recording recognition and translation. See the [algorithm, research and device quality checks](docs/publication/voice-streaming-quality-2026-10-22.md).

**Image translation on Mac.** Select **Text** or **On image** above the right pane. The original stays on the left. Kat remembers your choice and reuses the result. If you split or join paragraphs, Kat keeps your edits in the editor and shows the initial translation on the image.

**Voice timing.** When recognition is set to Auto, VoxNexus with a supported fixed source language uses tinyasr. An explicit Whisper choice is preserved for offline use. Dismiss the one-time tip when translation starts after recording. Diagnostics show the recognizer and time to text, excluding playback. iPhone and Mac checks ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

## Models and platform differences

**Economy speech recognition for iPhone and Mac.** Choose tinyasr in language setup or under Models → Speech recognition. Kat downloads only the packs ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) needed for those languages. Choose the spoken language explicitly with tinyasr. Automatic language detection needs Whisper. Speech recognition, translation and playback have separate settings.

Before generating the Apple project on Apple Silicon, run `rustup target add --toolchain stable aarch64-apple-ios aarch64-apple-ios-sim` and `python3 scripts/build-tinyasr.py`. The script verifies source hashes, compiles the library and prepares the shared speech detector. Builds without the prepared library retain the previous routes. [Terms](docs/LICENSING.md) · Checks ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md))

**Speech recognition on Android.** During first-run setup, Auto uses tinyasr on devices with the compact profile. Choose Settings → Speech recognition → Economy mode · tinyasr to select it explicitly. The same 33 language packs download separately. A single 33.4 MB pack covers RU/EN/UK. Existing setups retain their selection. Android builds and checks ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

**Offline voice on iPhone and Mac.** With automatic playback on, Kat starts loading the installed voice while you speak. This skips early loading when the device is hot or memory saving is on. The voice screen can prepare VoxNexus and tinyasr together. For iPhone builds run `bash scripts/build-vox-runtime.sh iphoneos` with the Metal toolchain and iOS 26 or newer SDK. The framework includes compiled Metal libraries for iOS 18 and an additional tensor library for compatible hardware on iOS 26 or newer. iPhone timing results ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)) (Russian).

**VoxNexus MT 0.6B Q4_0.** The 362.85 MB model ships as an on-demand resource for iOS and is included in prepared Mac builds and Android builds with `-PkatVox=true`. The license, NOTICE and Gemma terms including section 3.2 are available offline. Check names, numbers and dates. Build notes ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)).

| Stage | iPhone | Mac, modern release | Android |
|---|---|---|---|
| Index-Translate 9B | llama.cpp / Metal, Q4_K_M, MTP2 | MLX 4bit + MTP2 | llama.cpp / Vulkan, Q4_K_M, MTP; Mali-G715 profile |
| VoxNexus MT 0.6B | Q4_0 / Metal | Q4_0 / Metal | Q4_0 in APK |
| Auto ASR | Whisper Q8 / Metal; Meta for additional languages | Whisper F16 / Metal; Meta for additional languages | Device and language routing with TinyASR, Whisper Q8, GigaAM or Parakeet |
| OCR | Apple Vision + local OCR routing | Apple Vision + local OCR routing | bundled ML Kit for supported scripts; PP-OCR for Russian |
| Initial MT selection | Auto | Auto | Auto |

On iOS, setup offers large-v3-turbo Q8 (874.2 MB) when Whisper is selected. The compact profile may choose TinyASR for a supported fixed language. Updates retain downloaded models including older F16 files, settings and history. With technical information enabled, Voice can open an audio file for local checks using the current automatic playback setting. Whisper uses Metal without Core ML.

OPUS Tiny, Big and direction packages are retired. Saved OPUS selections return to Auto. On launch Kat removes installed OPUS packages and unfinished downloads. History, other models, audio and original import archives are preserved. An unsupported pair never enables network translation. Model comparison ([local evidence summary](docs/publication/kat-1.6.0-2026-12-23.md)).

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
