# Kat translator for Mac

**English** | [Русский](README.ru.md)

**Screen translation in Direct 1.6.7.** Press ⌥2 and select an area. Kat shows the translation on the image first. Choose Compare to see the original alongside it or Text to read the translation separately. The Copy button and ⇧⌘C copy the translated image at its original resolution in both image views and the translated text in Text view. Each new capture starts with the translated image.

**Selecting text in Telegram.** Select part of a message and press ⌥1 while Telegram is active. If macOS cannot provide the selection directly, Direct can use Telegram’s own Copy command. Kat restores the previous clipboard when it can be saved and no newer copy has replaced it. If no selection is available, Quick Input opens. Use Index 9B or online translation for Ukrainian. Select the pair again if an older version cleared it.

**Main language in Direct 1.6.7.** Open Settings → Quick setup, select a language and click “Save main language”. In Online mode, expand “Your main language” to search. You can save the choice without downloading models or changing the active pair. The next picture in “To primary language” uses the saved choice. To translate a Spanish caption offline, select Auto → Russian or Spanish ↔ Russian in Image.

**Quick Setup in 1.6.6.** Scroll through languages and models below the title. In a short window, scroll to the end of the form to reach the Wi-Fi and download controls. The close button stays at the top.

**Shortcuts and sharing.** Open a changed or disabled shortcut and click Restore to return just that action to its default, including Esc. If the combination is taken, Kat identifies the conflicting action. Selected text keeps its original line endings and indentation. A fresh copy of an old recording remains available when you share another one.

**Search History.** Type a word in History to search both the original and the translation. A preview shows the matching passage even when it occurs near the end. Expand a row to read it in full. Copy still uses the entire field. If a filter hides the playing row, pause and stop stay next to the search field. Recognition packages show when a paused download can resume and when verification is in progress. In Quick Setup, scroll the languages and models between the mode selector and the download controls. In short windows, scroll to the end of the form to reach the Wi-Fi setting and buttons.

**Editing.** Press ⌥1 again with no selection to return to an unfinished Quick Input draft while the window is still open. Closing the window discards the draft. In language search, press Return to select a language code, an exact name or the only matching entry. In the main window, editing the original clears the previous result. Clear Translation keeps your original text.

**Clipboard and keyboard.** If you copy something while Kat is translating or taking dictation, the new clipboard content stays in place. Use Copy in the quick window to copy the translation manually. Escape and Enter go to the input method first while you are composing text. Holding Escape after leaving the language picker keeps the quick window open.

**Quick Input.** After editing the source, press Enter again to translate it. Editing hides the previous result and checkmark and leaves the clipboard unchanged. Holding Enter submits only once. The window grows to show a longer result unless you saved a size by resizing it yourself. When translating selected text, Kat uses the main window’s two-way pair unless you saved separate quick-window languages. An empty editor still defaults to automatic source detection.

**macOS Direct 1.6.6 (141)** · [Download ZIP](https://github.com/etcusr/kat-translator/releases/download/macos-v1.6.6/Kat-translator-1.6.6-build141-mac-arm64.zip) · [Checksum and installation](https://github.com/etcusr/kat-translator/releases/tag/macos-v1.6.6) · Apple Silicon, macOS 27+

**Translate while recording.** Click the microphone in the main window or open quick input with ⌥1. Kat adds phrases to the transcript and translation as you speak. Click Stop to finish the last phrase. A short utterance may appear in one piece after Stop.

For local translation, enable “Translate during recording” and turn off memory saving in Settings. Optional verification runs recognition over the entire recording again. [How it works](../benchmarks/desktop-live-dictation-2026-12-28/README.md)

To update manually, replace only Kat translator.app in Applications. Your models and settings stay in place. The app is signed with Developer ID and notarized by Apple. [Release checks](../publication/macos-direct-1.6.6-2026-12-29.md)

**Current 1.6.0 features:** [new features and scope](../publication/kat-1.6.0-2026-12-23.md). Option-1 selected text in Direct or via system Services in Store, or quick entry/dictation where selection is unavailable. Option-2 opens the screen region image workflow. Final quick translations are copied automatically; the panel can be moved/resized and remembers position, size, languages and playback preference. Escape, close or clicking outside dismisses it. Older shortcut guidance below is historical; Option-3 is removed.

**When Kat is busy.** In the local source candidate, wait for the current operation to finish, then select the text and run Translate in Kat translator again from Services. Kat keeps the first request and returns an error to the sending app. The sender controls how that message appears.

**Keyboard shortcuts.** In Settings the accessible name of each shortcut button includes the action and current key or Disabled. The Services button names the selected-text action. Checks and remaining VoiceOver test.

**Screen region from source.** If ⌥2 cannot access the screen, use **Image → Open Image** to choose a file without screen access. The notice lists the configured shortcut. To allow capture, use the notice to open macOS Settings. Back in Kat, press ⌥2 or your configured shortcut to start a new selection.

[Mac working checklist](ROADMAP.md)

**Direct quick entry.** If the text is already copied, open ⌥1 with no selection, paste with ⌘V, and press Enter or Translate. A separate clipboard translation shortcut is no longer needed. You can also use Text in the main window.

**Manual check on macOS 27.3 (1.6.0).** Use an isolated direct build with a local model. Select the synthetic phrase in an editor, press ⌥1, and grant the requested source-app permission if necessary. Check that the completed translation is copied. Then clear the selection, press ⌥1, enter another phrase, and translate. Do not reset permissions.

**20 December 2026 · [Mac App Store 1.5.0 (97)](../publication/kat-apple-1.5.0-90-97-2026-12-20.md) · Waiting for Review.** Build 97 replaced 96 in App Review. It includes the optional MakHam voice, better handling of hotel names and check-in times for Russian to Thai, sentence-by-sentence playback of long translations and a larger menu bar icon.

The original [1.5.0 (96)](../publication/kat-1.5.0-2026-12-20.md) submission was withdrawn while it was waiting for review. The live version at that point was 1.4.1 (93).

[Android 0.5.0 and Apple 1.4.0 candidates](../publication/kat-2026-12-16.md)

[Build 1.4.1 (93)](../publication/kat-mac-1.4.1-2026-12-16.md) was submitted for review. App Store Connect showed Waiting for Review at submission. Version 1.4.0 (90) was available on the [Mac App Store](https://apps.apple.com/app/kat-translator/id6822496243?platform=mac).

**17 December 2026 · Selection translation.** In direct build 1.4.0 (92), leave Kat running, select text in another app and press **⌥1**. Change the key in Kat’s shortcut settings. With access to the source app, Kat reads only the selection. It retries twice if a browser reports it late. The clipboard stays unchanged. If direct reading fails and the source app exposes an enabled Kat service, the same shortcut can invoke it. Protected fields and apps providing neither interface are unsupported.

**First approval on macOS 27.3.** Keep the text selected. If macOS shows no prompt, Kat opens access settings and shows a short guide during initial setup. Click **+**, select **Kat translator → Choose Apps** and choose the apps you use. Kat tries to bring the source app back. If Settings stays in front, return to that app within 90 seconds. Translation starts without another keypress. Switching to an unrelated app or closing the guide cancels the wait. If you need access later, click **Open permission settings…** in Kat.

**Brave check.** With access revoked on macOS 27.3, ⌥1 opened Settings. After approval, Kat translated the selected text automatically. Pressing ⌥1 again during setup keeps the original request. Other apps may expose selections differently.

The Mac App Store build receives selections through [macOS Services](../KAT_DEVELOPMENT.md#permissions-on-mac). Some browsers display a service without handling ⌥1. In that case, use the service menu command, or copy text and paste it into the Text workspace. The 1.6.0 Kat menu can also open quick input. Earlier ⌥3 guidance applied to older releases.

**17 December 2026 · Image and Voice.** Mac App Store package 1.4.1 (93) includes the updates to both screens.

**Mac package format (25 October):** direct builds now produce only a DMG and SHA-256 checksum file; ZIP packages are no longer generated. Four existing ZIPs were removed; their DMGs are retained and verified. Keep up to three latest releases per line; direct-download packages currently remain modern 68/69 and compatible macOS 15–26 builds 61/69. Mac App Store archives: 77/78/79; iOS: 73/74/75. Older binaries were removed; build logs were retained separately. The Mac App Store package and review are unchanged. ZIP mentions below describe historical checks.

**24–25 October:** iOS **1.1.0 (74)** uploaded, processed and submitted; App Store Connect confirms **Waiting for Review**. EN/RU/ES/TR descriptions, promotional text, release notes and seven iPhone screenshots per locale are synchronized; existing keywords, titles and subtitles retained. Mac **1.1.0 (79)** processed, selected and submitted on **25 October at 00:23 Europe/Moscow**; App Store Connect confirms **Waiting for Review**. Four localized descriptions, prepared AI keywords, promotional text and 12 screenshots are retained. Manual release remains selected. Compatible **0.7.0 (69), macOS 15–26** DMG/ZIP built and audited; not installed or tested on macOS 15. Additional history-content comparison was explicitly waived, not passed. [Report](../publication/apple-store-submission-2026-10-24.md).

**Local development update, 22 October:** Mac **0.6.9 (66)** and iPhone **1.0.1 (71)** add grouped Settings categories. Quick setup sits beside Models and voices; translation, recognition, OCR, voice search and downloads share one hierarchy. Model storage and saved choices are preserved. [Design](../design/apple-settings-2026-10-22.md). DMG/ZIP, compatibility and Store releases below are unchanged.

**Experimental Apple update (22 October):** phrase translation during recording remains in Settings → Experimental on iOS and macOS. The shared RU/EN/ES/TR description now explicitly describes partial text and possible recognition errors; the algorithm and saved preferences are unchanged. WhisperKit is not integrated. Mac **0.6.9 (62)** / `mac-2e41108d45ec2d69` is installed and launches normally, preserving its signing identity, all 1,647 model/package entries, 22 history entries and 105 preferences. iPhone **1.0.1 (67)** is retained without reinstalling. The iOS background-progress/scoped-cancellation fix is included in the source history; its system task is iOS 26+ only, with a limited URLSession/ActivityKit fallback. Mac project generation now excludes that iOS-only task. Store and compatibility builds remain unchanged; no Store upload/review. [Checks and remaining limits](../publication/apple-experimental-2026-10-22.md).

**Installed Mac update (20 October):** `/Applications/Kat translator.app` now contains the verified glossary build **0.6.8 (61)**, source ID **mac-207575e16807ad2b**. Ordinary launch succeeded from that path. All 1,647 model files retain their SHA-256 values, settings are unchanged, and all 20 history files retain their contents. The glossary remains off by default: Settings → Experimental → Automatic terminology glossary, Index 9B RU→EN only. The previous app and data snapshot are retained locally for rollback. No Store upload or push. [Installation checks](../benchmarks/mac-production-glossary-2026-10-20/README.md#installed-update).

**Mac experimental glossary (20 October):** Settings → Experimental → Automatic terminology glossary is now available in the main Mac source, **off by default**. It uses the tested fast expanded selector only for Index 9B Russian → English: one dictionary per text/voice request or complete OCR image, shared across its blocks. Selection and generation are cancellable; invalid preparation shows an explicit error, with no silent plain fallback. No candidates means ordinary translation without an extra generation pass. The glossary can add startup latency and choose incorrect terms. Local Release validation only; the installed app and Store builds are not replaced. [Implementation and checks](../benchmarks/mac-production-glossary-2026-10-20/README.md).

Before building this option, run `python3 scripts/prepare-mac-glossary.py`: preparation verifies SHA-256 for three pinned pure-Python packages. The normal Mac bundler includes them in the app; no runtime dependency installation is needed.

**Mac image progress (20 October):** one progress bar now covers the entire image, with a fixed source-character total and OCR blocks as parts. It stays visible between blocks and does not rewind on retries. Real OCR/Index checks on a five-block image and a synthetic control passed; translation algorithms are unchanged. Installed Mac **0.6.8 (61)**, source ID **mac-17491f3ca1f33c1e**, with settings and all model/data hashes preserved; ordinary launch and signature checks passed. No Store upload. [Validation](../benchmarks/mac-production-residency-2026-10-20/image-progress.md).

**Partial-translation interface, 20 October:** optional Index 9B chunks show progress and cancellation above the workspace, without the blocking overlay or GIF. The translation stays visible while it is generated. [Checks](../benchmarks/mac-production-residency-2026-10-20/inline-progress.md).

**Earlier installed update, 20 October:** `/Applications/Kat translator.app` is **0.6.8 (61)**, source ID **mac-0fa4ff4d3e7d64e8**. Index 9B chunks default to on for text, voice and images; the regular Settings toggle can disable them. Waiting clips are no longer included. Settings/models are preserved; signature, builds and runtime/UI checks passed. Previous app retained for rollback; no Store upload. [Details](../benchmarks/mac-production-residency-2026-10-20/default-chunks.md).

**Source update before installation, 20 October:** Settings → Memory now includes a translation idle-unload timer (default 5 minutes, 1–60 minutes). Weights are reused while resident and reload automatically after expiry. Settings → Experimental has an off-by-default Index 9B chunk option: earlier partial text, with possible context errors and longer total time. Manual unload and memory-saving behavior remain. Release test-build and real MLX checks passed; no new Store/direct package or Applications installation. [Results and limits](../benchmarks/mac-production-residency-2026-10-20/README.md).

Local DMG/ZIP packages are updated to **0.6.8 (61)** for macOS 27+ and separately macOS 15–26. Both include the current recognition/speech and Image fixes, including paragraphs and diagnostic timings. Extracted contents, signatures, checksums and library deployment limits passed verification. Keep at most three releases per line: modern 59/60/61, compatible 53/61 (only two exist). At the time of that package check, the installed copy was 0.6.7 (60). [Package checks](../publication/mac-direct-2026-10-18.md).

**iOS 1.0 (54) and Mac App Store 1.0 (76)** were verified and uploaded to App Store Connect. They include recognition preparation before the microphone, recognition release on Text/Camera, and the off-by-default date/time correction setting. iPhone AudioQueue capture reduces first-buffer latency from about 1.40 to 0.28 seconds in development-device measurements. During-recording processing and prior streamed-speech fixes are preserved. Mac also reconstructs OCR paragraphs and shows recognition/translation timings when diagnostics is enabled. Signatures, entitlements, resources and all 143 project checks passed. Apple processing and TestFlight installation are not yet confirmed; the owner selects builds for App Review. [Verification and upload](../publication/apple-capture-store-2026-10-18.md).

The installed `/Applications/Kat translator.app` was refreshed with the Image fixes: version remains **0.6.7 (60)**, new source identity **mac-8378c215e7c13deb**. Signature verification, matching 25,206 file/link entries and normal launch passed; preferences were preserved. Direct DMG/ZIP were subsequently refreshed to 61 as described above. [Installation checks](../benchmarks/mac-image-paragraphs-2026-10-18/installed.md).

**Previous upload, 17 October:** **iOS 1.0 (53) and Mac App Store 1.0 (71)** were built from the corrected sources, verified and uploaded to App Store Connect. They include complete streamed speech, exact whitespace handling to avoid replay, contextual Russian ordinals and Mac MLX partial output. Both packages contain the current 13 loading clips. Project validation: 143 PASS. Apple processing, TestFlight installation and build selection for review are not yet confirmed. [Checks and upload result](../publication/apple-speech-store-2026-10-17.md).

The 17 October development build was installed at `/Applications/Kat translator.app` as **0.6.7 (60)**, source fingerprint `mac-c075be03543c17ac`. Complete streamed sentences, whitespace handling, contextual Russian ordinals and default MLX partial output are included. Four fresh runtime checks and signature/dependency/normal-launch checks passed. Modern DMG/ZIP now contain the corrected app: [verified packages and hashes](../benchmarks/mac-speech-install-2026-10-17/packages.md). App Store 76 now contains these fixes; the separate macOS 15–26 packages remain unchanged. [Installation and verification](../benchmarks/mac-speech-install-2026-10-17/README.md).

Native SwiftUI/AppKit application for Apple Silicon. There are two distribution channels built from the same sources:

| Channel | Version | Bundle ID | Signing | Status |
|---|---|---|---|---|
| **Mac App Store** | **1.5.0 (97)** | `app.kattranslator` | Apple Distribution, App Sandbox | Submitted to Apple. Status at submission was Waiting for Review. Automatic release with ratings retained. |
| Direct download (DMG) | **0.7.0 / build69** modern + **macos15-26** | `org.openoffline.translator.mac` | Apple Development | Prepared locally; not notarized |

The modern direct build targets macOS 27 and later. The compatibility download declares macOS 15. Current offline routing prefers VoxNexus for supported pairs. Other supported offline pairs use Index 9B. Manual selections remain in effect. [Current model policy](../CURRENT_STATE.md).

In Image, open a file, paste a picture or capture a screen region. Offline recognition and translation run on the Mac. In Online and Auto, Kat sends the image itself to ChatGPT after permission to share images. Select “To primary language” to translate multilingual blocks into the language from Quick setup. Kat remembers that choice independently of the Voice and Text pair. An image opened offline needs an explicit submission after a switch to an online mode.

“On image” aligns both pictures at the divider. Click a translated block on the right for larger, selectable text. Use − and + to zoom up to 600%, or click the percentage to fit. In Text, copy and the expanded reader use your edits. The overlay and PNG exports also use them if the paragraph count stays the same. If the paragraph layout no longer matches, both views show a warning. Saving or sharing the picture requires confirmation to use the translation from before the edit. Cancel to keep editing, restore one nonempty paragraph per block or copy the edited text. The PNG keeps the imported resolution, up to 3072 pixels on its longest side.

In Voice, enable “Two-way translation” beside “Speak automatically”. Whisper detects the direction within supported pairs with one microphone. TinyASR uses two buttons to choose the spoken language. Before recording, click “Detect language automatically · Whisper” below the microphones. If Whisper is missing, Kat offers to download it. Missing voices are available next to the language selection. The override applies to the current pair and leaves the saved recognition preference intact. Auto in the source language menu remains a separate mode.

**Wrong direction in Voice.** After a recorded turn, choose “Reverse direction” to reuse the current recording. If Kat asks which language was spoken, choose the source language. For an imported file that already has a result in the wrong direction, turn off Two-way translation, choose the source explicitly and open the file again. Whisper reports no speech if every audio sample is zero. Isolated test and limits.

## Mac App Store build

Prepare the Store-only interpreter once with `python3 scripts/prepare-macos-store-python.py`. It verifies the official CPython 3.11.17 source SHA-256 and builds with SSL/hashlib extensions disabled; ordinary direct builds keep their separate pinned runtime. The archive/export does not download Python. Use `KAT_MAC_STORE_VERSION=1.1.0 KAT_MAC_STORE_BUILD=<fresh-number> bash scripts/archive-macos-appstore.sh export` for local preparation only. Do not change `export` to `upload` without publication authorization. A failed crypto guard must be fixed, never bypassed.

The store variant is produced by `scripts/archive-macos-appstore.sh` (`KAT_MAC_STORE_BUILD=<n> scripts/archive-macos-appstore.sh export|upload`). It generates a separate, ignored Xcode project in `.build/macos-store-project/` in which only the app target gets the store bundle ID, the store `Info.plist` (version 1.0, `ITSAppUsesNonExemptEncryption = NO`), `apps/macos/KatMacStore.entitlements` (App Sandbox, microphone, user-selected files, outgoing network) and automatic signing. SwiftPM resource bundles keep their own identifiers. The regular project and the direct build are unchanged.

Store-only packaging rules (in `scripts/bundle-macos-runtimes.py`, active when `ENABLE_APP_SANDBOX=YES`):

- the OPUS GPU helper `Contents/MacOS/OpusPython` and `torch/bin/torch_shm_manager` are signed with sandbox + inherit; `protoc` is omitted;
- no TLS/crypto implementation is shipped: Python `_ssl`/`_hashlib`, `libssl`/`libcrypto` and `hf_xet` (rustls) are omitted; `index_mlx.py` installs an inert `ssl` module so that `mlx_lm` can be imported offline;
- codeless SwiftPM resource bundles lose their separate development signature; the app signature seals them.

The script stops if the archive contains XCTest bundles, unsandboxed executables, development-signed resource bundles, a resource bundle reusing the app ID or OpenSSL/rustls/BoringSSL markers. Details, test results inside the sandbox and the history of builds 61–66: [store build report](../publication/macos-appstore-build-2026-10-14.md).

## Verified Index runtime inputs

The `modern` build input now pins MLX/MLX-metal **0.32.5**, including the two extensions rebuilt with nanobind 3.1.0 / ABI v22. The `macos15` profile retains **0.32.2 / nanobind 2.15.0 / ABI v21** and is derived from the separate immutable `compatible_base`; it is never copied from the active modern runtime.

| Profile | Prepared directory | Role |
|---|---|---|
| `modern` | `Dependencies/build/index-mlx` | Modern Mac packaging |
| `compatible_base` | `Dependencies/build/index-mlx-base-0.32.2` | Immutable 0.32.2 input |
| `macos15` | `Dependencies/build/index-mlx-macos15` | macOS 15–26 packaging |

From the repository root, prepare these inputs explicitly when creating or replacing a frozen runtime:

```bash
python3 -B scripts/prepare-index-mlx.py \
  --profile compatible_base \
  --source .build/translation-experiments-2026-12-01/baseline/IndexPython \
  --source-manifest .build/translation-experiments-2026-12-01/baseline/runtime-files.json

python3 -B scripts/prepare-index-mlx.py \
  --profile modern \
  --source .build/translation-experiments-2026-12-01/candidate/IndexPython \
  --source-manifest .build/translation-experiments-2026-12-01/candidate/candidate-files.json

python3 -B scripts/prepare-macos15-runtime.py
```

These commands require the already verified frozen inputs and their manifests. They do not bootstrap all dependencies in an empty `Dependencies` directory. Compatibility preparation may fetch pinned runtime archives if absent from cache; it does not download model weights. Both profiles reuse the existing pinned Index model package.

B0 is also archived at `.build/translation-experiments-2026-12-01/baseline`. Promotion stages a complete tree and retains the previous destination for rollback; the exact paths are in `.build/apple-mlx-integration-2026-12-02/runtime-promotion/promotion-state.json`. Bundling rejects missing, mixed or unverified profile inputs before changing the build product. For the compatibility download, prepare `compatible_base` first, then use `bash scripts/build-macos15-26.sh`.

**2 December acceptance:** M1 Max 64 GiB passed six hosted checks, including real AppModel translation/cancellation/reuse/reload, and strict source/model/runtime verification. Compatibility 0.32.2 passed ten native checks on the same macOS 27.2.1 host. The fixture uses a unique sandbox container and ad-hoc signing; it is not a Store or installed release. The current CLI session has not completed production signing. iOS remains on llama.cpp/Metal/MTP2; its arm64 simulator Release build and ordinary startup passed. See the [integration evidence and limits](../benchmarks/apple-mlx-integration-2026-12-02/README.md).

## E09 OPUS decoding profile

The current shared worker uses scalar beam3 for RU↔EN, scalar beam5 for EN↔UK/BE and ready beam5 for prepared Text/OCR. E09 needs no additional native rebuild; packaging must use the current shared/native/OpusGPU/opus_gpu.py. The Swift readiness log no longer declares one beam: actual generation options were checked in a separate observation pass of the same packaged worker. A fresh host passed4/4 checks without skips; before/after preserved25,511 packaged Python/OPUS files,28 model files and source/settings. Direct, Store/no-TLS and Compatible share the source worker but retain separate E11 package/runtime gates. [E09 measurements and app acceptance](../benchmarks/translation-e09-decoding-2026-12-01/README.md).

## E06 native direction residency

The Mac catalog-direction backend now retains two prepared CT2 contexts with bounded LRU, explicit unload and safe pressure trimming. It reuses the already tested E05 native dependency; no further native ABI rebuild is required for E06. The Swift owner and lifecycle tests changed, including pending cancellation. The fresh Release host passed18 test executions with unchanged project, scheme, signing settings and entitlements. In the first launch, a build-product symlink into Downloads blocked dyld on a TCC prompt before tests; the retry used the existing embedded frameworks first and verified their actual loaded path. No access permissions were changed. Capacity-one iOS, OS-event delivery, full Voice and production installation remain separately scoped. [E06 results](../benchmarks/translation-e06-residency-2026-12-01/README.md).


## E05 OPUS inputs and native rebuild

Text and image OCR use ready segments with bounded batches: up to eight for modern Mac PyTorch Big, up to two for native CT2 catalog directions. Both enforce a combined input budget of 960 tokens, at most 480 input tokens per segment, beam five and a 512-token output limit per segment. EOS and individual retry are preserved. Voice, Quick and audio import keep scalar translation; batches never wait for a later request. iOS retains the serial fallback. [E05 implementation](../IMPLEMENTATION-opus-big.md).

A build with these Swift adapters needs the matching `shared/native/OpusGPU/opus_gpu.py` worker and an OpusRuntime framework exporting `ot_opus_run_batch_direction`, with the corresponding header. `scripts/build-macos-runtimes.sh` does **not** rebuild OpusRuntime. On a fresh checkout, prepare that dependency with `bash scripts/build-opus-runtime.sh` before building the app. This script builds Mac, iOS and simulator slices from the pinned CT2 4.6.0/SentencePiece 0.2.1 sources and retains the previous generated XCFramework. If the matching framework is already prepared, reuse it. Rebuilding or relinking the Swift target alone cannot update an older native ABI.

E05 verified the packed worker and native binary, passed all seven selected hosted Mac tests with unchanged signing settings, and installed the tested bridge only into the normal local **Mac dependency slice**, retaining the exact previous framework for rollback. The iOS slices were preserved. These are functional Mac results on the tested fixtures, separate from quality review and physical-iPhone acceptance. They do not record a production app installation or Store publication. [E05 report](../benchmarks/translation-e05-batch-2026-12-01/README.md) · [Retained inputs and reproduction](../benchmarks/translation-e05-batch-2026-12-01/REPRODUCE.md).

## Building the direct release

Prerequisites on the build Mac: Xcode, CMake, the pinned project dependencies, Homebrew Python 3.11 for packaging, the prepared Wayu Python frontend and ONNX Runtime 1.30.0 in `.build/wayu-env`. The **destination Mac needs none of these**.

1. `bash scripts/build-macos-runtimes.sh`
2. `python3 scripts/generate-macos-project.py` After regenerating the Mac project, run `python3 apps/macos/tests/test_project_sources.py` to compare the app sources with a clean generation.
3. `xcodebuild -project apps/macos/KatTranslatorMac.xcodeproj -scheme KatTranslatorMac -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/MacDerivedData ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build`
4. `bash scripts/package-macos.sh`

Artifacts: `dist/macos/Kat-translator-<version>-build<build>-mac-arm64.dmg` and SHA256SUMS. The build bundles and relinks non-system libraries, Python and the Thai frontend. XCTest bundles and Python build configuration archives are excluded. The packaging audit rejects dependencies on absolute Homebrew/project library paths.

For the compatibility download, prepare the independent `compatible_base` using the explicit commands above, then run `bash scripts/build-macos15-26.sh`. It obtains SHA-verified macOS 15 MLX 0.32.2 wheels and standalone Python 3.11.17, builds in `.build/MacOS15DerivedData`, adds `-macos15-26` to package names and restores the default modern Xcode project on exit. It does not install the app or download model weights. The final bundle audit rejects components requiring an OS newer than the declared minimum.

Direct builds use the existing Apple Development certificate, **not Developer ID signed or notarized**. Both project generation and packaging use `scripts/mac-signing.py`: retain the installed Kat certificate when its key is available; otherwise, on a machine without a certificate-signed Kat, select a unique Developer ID Application identity, then a unique Apple Development identity. An unavailable installed key or ambiguous selection stops the operation. `KAT_MAC_SIGNING_IDENTITY` explicitly selects a certificate by fingerprint or exact name. The generated project reads the resolved fingerprint from ignored `.build/macos-signing.xcconfig`; run the generator before opening/building a fresh checkout. No personal certificate information belongs in the tracked project. `KAT_MAC_SIGNING_IDENTITY=-` is only for disposable builds: never install these over the main app. Hardened runtime remains disabled for the direct build. Public distribution outside the App Store without warnings still needs Developer ID signing and notarization.

Before replacing `/Applications/Kat translator.app`, verify both the signature and its designated requirement against the previous certificate-signed release. A successful `codesign --verify` alone also accepts ad-hoc builds and does not prove continuity. Strip hosted XCTest bundles and use `KatMac.entitlements` when signing a direct install. Preserve models, preferences and history. [21 October diagnosis and repair](signing-repair-2026-10-21.md).

**If access is already enabled.** Check that the permission belongs to the running copy of Kat. After a signing change, an old entry may refer to another build. If so, add the current copy in selection access settings. For ⌥1, allow just the apps you need. Screen Recording is a separate permission for ⌥2.

## Testing notes

UI tests drive the app through XCTest and need the owner to approve UI automation once per session (or a pre-authorized automation mode). Run test builds from a DerivedData directory outside `~/Downloads`: otherwise macOS asks for access to the Downloads folder at launch and the test runner reports "hung before establishing connection". Sandboxed store-configuration tests use separate test entitlements with a read-only exception for already downloaded models; opt-in helpers `testSandboxSeedModels` and `testSandboxResetContainerData` prepare and clean the sandbox container.

## Local model installation (direct build)

Runtime data of the direct build: `~/Library/Application Support/OfflineTranslator`; the sandboxed store build keeps its data inside its own container, outside the replaceable .app. The Models screen supports importing existing downloaded files through the normal checksum/install pipeline.

On this Mac, Index9B, full Whisper large-v3-turbo F16, Russian Denis and English LJ Speech voices, and RU/EN OCR were installed from cached files. Whisper was copied from the connected phone. The package sources total 7,603,355,229 bytes; installed voices additionally occupy their expanded size. No model downloads were made for this transfer.

`Tools/LocalModelImport` is an explicit developer utility accepting a JSON array with `source` (file URL), `model` (ModelDescriptor) and optional `package` (ModelPackage), followed by the app-support destination. It validates using the same ModelStore/PackageStore implementation; it does not fabricate verification receipts or alter preferences. Execution evidence and exact plan: `.build/macos/local-import-plan.json` and `local-import.log`.


## Historical build notes

The sections below describe historical builds and tests in chronological order. They are kept as evidence and are not the current specification.

### Window and language picker, build 31

Double-click the free title-bar area to fill the current screen while respecting the menu bar and Dock; repeat to restore the previous size and position. Voice/Text automatic-language and automatic-speech controls share one row. The language picker uses a compact560×640pt panel with full-width search,18pt names and20pt icons. Its expandable legend explains ready, downloadable, verifying and unavailable voices; the same legend is present on iPhone19. Native UI evidence and deployment details are recorded at the top of `docs/CURRENT_STATE.md`.

### Verification, 8 October

- 190 shared core tests, 2 skipped, 0 failures; 492 RU/EN catalog entries checked.
- iOS Release regression build succeeds (no phone installation). Unsigned builds require `EXPANDED_CODE_SIGN_IDENTITY_NAME='Ad Hoc'` for the existing Python packaging script.
- Mac hosted runtime tests: Index date/time translation, full Whisper on a synthetic Russian recording, English TTS PCM, embedded Thai Python tokens. Installed RU/EN setup reports ready. Latest runtime report: `.build/macos/runtime-report.json`.
- Image OCR reads synthetic `23:30` and `October 15`; invalid image data rejected.
- Native UI test opens Models/settings, types, copies and clears text; screenshot attachments in `.build/macos/ui-tests.xcresult`.
- Tests exercise generated speech samples, not a manual live microphone conversation. Microphone permission, actual speaker/headset switching and image export interaction still deserve manual device checks. Optional model families were bundled but not all were benchmarked on Mac.

Final packaging: 207 MiB installed.app, about 88 MiB DMG and 66 MiB ZIP (models stored separately). 86 bundled Mach-O files pass dependency audit, nested signatures verify, DMG checksum passes. Installed at `/Applications/Kat translator.app`; ordinary Launch Services launch remained running beyond 37 seconds with the copied model set. Evidence: `.build/macos/dependency-audit.json`, `package.log`, `dmg-verify.log`.

### Desktop layout follow-up, 8 October

Text panes now have equal content height, track window height, and scroll long output. Mac uses larger translation text (22 pt), language labels, icons, mode tabs and primary buttons. Image is inline in the main window with an explicit close button/Escape, instead of a clipped sheet. iOS uses its existing presentation and typography.

Checks: `layout-v6.xcresult` verifies equal panel geometry, mouse-resizes the actual window to 820 pt width, checks image controls remain inside the window, confirms no image sheet and returns via Close image. `testImageImportAndTranslation` in `layout-v5.xcresult` passes the complete image import/OCR/Index workflow including 23:30 and October15; that run's separate UI resize test failed because it used touch rather than mouse drag, corrected in v6. iOS regression build passed; RU/EN catalog now493 entries.

### Desktop interaction update, build 5

Empty Image opens without loading another Index context. The conversation runtime stays warm until an image actually needs translation. The original voice transcript starts expanded. The image divider works before/after import and retains minimum pane widths. Settings numeric inputs use a single label; every app-owned sheet has X/Escape, retained on nested navigation pages. Native file dialogs and system sharing popovers retain their standard Cancel/Escape behavior. Toolbar icons are larger; the Unload action uses a stable custom style.

Text, audio and translated images can be shared through macOS sharing services. Installed Telegram/WhatsApp appear when their extension or registered app handler is available. Telegram Desktop file handoff is supported; Whatsshared/apple/other Telegram file fallback copies a temporary file and prompts Cmd-V in the chosen chat. These handoffs do not select a recipient or send automatically. WhatsApp is not installed on the development Mac, so real WhatsApp delivery remains unverified. A prepared messenger draft is not a confirmed sent message.

Verified: UI close/navigation/empty divider/menu test (`polish-v3.xcresult`); three hosted tests for lazy preparation, real image translation (23:30, October 15), and special-character-safe messenger links (`polish-v2.xcresult`); iOS Release regression build; 504 RU/EN localization entries. The first UI attempt exposed local-coordinate drag under-travel; the next typing-event timeout was in XCTest, resolved in the final test by clipboard fixture input. Installed Telegram's share menu was checked without sending a message.

References for messenger integration: [Telegram deep links](https://core.telegram.org/api/links#share-links), [Telegram Desktop handler](https://github.com/telegramdesktop/tdesktop/blob/dev/Telegram/SourceFiles/core/local_url_handlers.cpp), [Apple sharing services](https://developer.apple.com/documentation/appkit/nssharingservice).

Follow-up video reproduced the old empty-Image unload. A real warm Index survives three tab cycles in `polish-warm-tabs.xcresult`. Full mode-button hit regions are explicit: nine clicks away from the label (left/right/bottom) all select the intended mode in `polish-hitareas.xcresult`.

Build 6 also leaves the Mac mode picker enabled during common model preparation, while recording/translation/model changes remain guarded. The installed `/Applications/Kat translator.app` was tested via `XCUIApplication(url:)`: explicit Prepare click, immediate navigation, completed Index preparation, then center and edge clicks through three cycles. Test passed (`polish-installed-build6.xcresult`, 29.6 seconds). Existing app replaced in place with rollback copies under `.build/macos/`; models and history were not moved or deleted. DMG/ZIP now contain build 6.


### Adaptive desktop panels, build 7

Mac-only: Settings, Models, History and nested sheets size to the presenting window (bounded width/height). Close/Escape uses a consistent native borderless X aligned to the existing navigation header; no second header/footer row. Regular and primary buttons use native bordered styles, and clearing text/Image uses the same close styling. Models headings/metadata and history text are larger. Settings retains its grouped form typography.

History previews show up to 240 Unicode characters; multiline previews collapse whitespace, and Show full text/Collapse stays above the text. This changes presentation only: stored entries and copy actions keep full original/translation text. Desktop history Share audio exclusively exports the saved translated M4A. Entries without saved audio disable that action with an explanation; no text substitution and no automatic synthesis. iPhone history presentation is unchanged.

Verification: `panels-v4.xcresult` mouse-resizes the app to 1180×900 and 820×740, checks sheet bounds and header height, opens nested model details/language setup/voices, tests X/Escape and history expansion/collapse. Three hosted checks in `panels-v2.xcresult` pass Unicode/threshold preview boundaries, panel bounds and real M4A export (including no text fallback when audio is absent). That run's UI failure caught the collapse button moving off-screen; fixed by placing it above the text. The intermediate primary-toolbar placement hid the close action on macOS; final v4 verifies the header overlay placement. iOS Release regression build and 506-entry RU/EN localization audit pass.

Style rollback snapshot: `.build/macos/panels-backup/`. Packaging audit and image verification are in `panels-package.log`, `panels-dmg-verify.log`, and `dependency-audit.json`. No model packages changed or downloaded.

Build 7 replaced `/Applications/Kat translator.app`; prior build retained in `.build/macos/previous-installed-before-build7.app`. Deep signature verification and ordinary launch (alive after 14 seconds) passed; report: `.build/macos/panels-installed-report.json`. DMG/ZIP contain the same build.

Build 8: desktop history now creates Share audio only for entries with saved audio, rather than showing a disabled button. The missing-audio explanation and delete action remain.


### Normal Quit cleanup and compact history, build 9

Removed the desktop missing-audio explanation and the empty audio row. Delete is aligned at the right of the copy actions (final placement in build 10); playback/share/divider are created only when an audio recording exists. iPhone history is unchanged.

The user's Dock Quit crashes in builds 6–8 were SIGABRT from `ggml_metal_rsets_free` during C++ static destruction: the Metal device still had live model allocations. AppKit now returns terminateLater, cancels recording/playback/inference, drains the Image and conversation backends, pauses downloads, and replies to the quit request only after unloading completes. Repeated Quit requests coalesce. A terminal AppModel state prevents pending startup/UI work from loading models again. Native libraries/assertions were not patched or bypassed.

Evidence: two hosted lifecycle tests pass (`quit-lifecycle.xcresult`); `scripts/validation/mac-quit-probe.py` launches the final packaged app as a child and sends ordinary Quit via NSRunningApplication (the Dock-style path). Cold, loaded Index, and quit-during-Index-load all exited with code 0 in 0.286/0.236/0.755 s respectively; both model scenarios record unload.complete before process exit. Metadata-only traces and child exit statuses: `.build/macos/quit-process-v1/report.json`. No force-kill is counted as a successful test. iOS Release regression build and 507-entry localization audit pass.

Build 10 follows the annotated screenshot: no lower row for entries without audio; Delete sits to the right of Copy translation / Copy original. Audio-only entries retain Delete beside Share audio. Includes the verified normal Quit fix from build 9.

Build 10 also applies KatTheme.accent to every shared desktop close/clear control and the main toolbar icons. Native button shapes and disabled states remain; iPhone controls are unchanged.

Build 10 is installed at `/Applications/Kat translator.app`; prior build saved under `.build/macos/previous-installed-before-build10.app`. Build 9 was already closed at replacement time; build 10 passed signature/dependency checks and remained alive after a fresh Launch Services launch. Evidence: `.build/macos/history-actions-installed.json`.


### In-app language and saved audio replay, build 11

Settings includes an immediately applied Russian/English/System default UI language selector on Mac and iPhone. A tap anywhere on the version/build block copies both fields and the app name; checkmark confirms it. iOS microphone mode picker is now a collapsed menu.

Shared speaker replay uses the existing complete M4A instead of synthesizing the translation again. Text, target and selected voice identity must match; missing audio or another voice falls back to synthesis. First manual translated speech is archived under its existing entry, original reading does not replace it. Copy used for playback is temporary and removed after completion/cancellation. Full details, regression results and intermediate test-harness failures: `docs/benchmarks/replay-audio-and-language/README.md`.


### Long translation context, build 18 — withdrawn

Settings now includes 2K/4K default/8K context limits and temporary document context for Index/Qwen. All models preserve paragraph structure and retry smaller pieces when generation reaches its limit. Mac18 is installed and the ad-hoc DMG/ZIP refreshed; iOS11 has the same shared behavior. Verification and known limits: [long-context report](../benchmarks/long-context/README.md).


### Context references removed, build 19 — withdrawn

The user article exposed duplication and altered meaning when injecting neighboring references. That experiment is fully removed from text/voice/recording previews; the toggle and cache are gone. Independent paragraph translation and 2K/4K/8K model windows remain. Mac19 installed and DMG/ZIP refreshed. [Comparison and removal evidence](../benchmarks/long-context/context-removal/README.md).

### Rollback to build 17 — 9 October 2026

The two sections above are historical and superseded. At the user's request, the original Mac build17 and the matching pre-experiment iPhone build10 are installed again. Sources restore whole-input translation when it fits, fixed 2048 context / 1536 input / 512 output limits, and splitting only on exceeded limits. The window-size setting and paragraph-first processor are removed. Mac18/19 DMG/ZIP/checksums and the local app copies are deleted. Existing models and history are retained. Use `dist/macos/Kat-translator-0.1.0-build17-mac-arm64.dmg` for sharing; it is the original ad-hoc distribution and was not repackaged.

### Mac21 — output budget, 9 October 2026

Mac21 succeeds Mac20's diagnostics-only result timers and is installed over the existing app. It keeps the fixed2048-token context and1536-token input limit, but allows the response to use all free context positions rather than stopping at512 tokens. Actual overflow still uses the existing split/retry path. The removed context and window-setting experiments remain removed. On the user's news article, two warm Index RU→EN runs averaged26.779s versus53.766s before; the wasted first attempt is gone. The previous Yandex article still matches original17 byte-for-byte. Three hosted tests and one native UI test pass; signature/dependency checks and DMG checksum pass. iPhone13 remains untouched. [Test evidence and limits](../benchmarks/translation-output-limit/README.md).

That build's sharing package: `dist/macos/Kat-translator-0.1.0-build21-mac-arm64.dmg` (ZIP and SHA-256 alongside it). Signing remains ad-hoc, without Developer ID/notarization. The original17 distribution is retained as rollback evidence.

### Mac22 — preflight response reservation, 9 October 2026

Before generation, count the full prompt and source separately with the selected model's tokenizer. Reserve `ceil(sourceTokens × 1.5) + 64` response positions; split using the existing sentence/word boundaries until every request fits. Progress receives the resulting part count before inference. The actual runtime limit and split/retry fallback remain for unexpectedly long responses. Fixed2048 context,1536 input cap, prompts and decoding stay unchanged. After successful Mac testing, the user authorized iPhone14 with the same policy and rebuilt runtime; its short native translation UI check passed and installation/normal launch are confirmed.

On the two user articles combined (4966 characters), Index RU→EN takes49.662s versus90.295s in Mac21, with identical final output. The discarded40.624s call is eliminated and progress starts with two parts. Both single articles stay one part and retain their prior output. Four native tests and220 core tests (2 optional voice skips) pass. [Evidence and limits](../benchmarks/translation-preflight/README.md). Mac22 DMG/ZIP is the new sharing package; signing remains ad-hoc. Previous distributions are retained.

Mac22 is installed and normally launched; installed executable/runtime match the staged package. Deep signature, dependency audit and DMG verification pass (`.build/translation-preflight/mac-installed.json`).


[Release51/70 package checks and upload evidence](../publication/signed-sdks-release-2026-10-14.md).


### In-app updates (Direct 1.6.1 and later)

The public modern Direct build 1.6.1 (136) includes Sparkle 2.11.1. In the Kat app menu,
**Check for Updates…** opens the standard update UI. Automatic *checks* are
enabled by default in new updater-enabled installations, approximately once
a day while Kat is running; the app menu toggle preserves an explicit opt-out.
After the update alert receives user attention (or **Remind Me Later**),
background offers for the exact same build are deferred for seven days, even
if the user exits after seeing the alert without installing; a different available build can be offered on the
normal daily check. A manual check bypasses this reminder cooldown, and Sparkle's
**Skip This Version** still skips that version until a manual check or newer
release. Downloads/installation always require explicit user confirmation.
Existing installations without the updater need a one-time manual installation
of a notarized bootstrap release. No change to iOS, Mac App Store, local
development builds or the macOS 15–26 compatibility profile.

Maintainers: run `scripts/prepare-sparkle.sh` (official artifact, pinned SHA-256).
Use an isolated `.build/macos-direct-updater` generated project, with
`KAT_MAC_DIRECT_UPDATES=1`, `KAT_MAC_PROJECT_DIR=.build/macos-direct-updater`,
`KAT_MAC_DIRECT_UPDATE_PUBLIC_KEY` (public key only), and the numeric
`KAT_MAC_DIRECT_UPDATE_BUILD` and `KAT_MAC_DIRECT_UPDATE_VERSION`.
Obtain the public key from the dedicated Sparkle Keychain account
`kat-direct-modern` using its official `generate_keys --account kat-direct-modern -p`.
Never export or commit its private key. Create the account once, if absent,
using the official tool on the designated signing Mac.
Use Developer ID, hardened runtime, notarization and stapling for the public
release. Never substitute an ad-hoc/local or Mac App Store app.

For a public Direct release, first set `KAT_MAC_PUBLIC_NATIVE_ROOT` to a
fresh directory below `.build/` and `KAT_VOX_SOURCE` to the verified
Apple Vox 0.1.2 source checkout at commit
`4b240b7379474e3a508ff7e4bd8b8014ec736705`; run
`scripts/build-macos-public-runtimes.sh`. This offline Mac-only build uses the
pinned llama, Whisper (including the existing Apple first-window patch), Vox,
and OmniVoice sources with compiler prefix remapping. Keep
`KAT_MAC_PUBLIC_NATIVE_ROOT` set when generating the isolated public project:
the linker and packaging phase use those exact artifacts without changing
other platforms or local build caches. Python checked-hash bytecode in that
profile has reproducible source paths. Before notarization, run
`scripts/validation/check-macos-public-bundle.py APP` to reject builder-home
paths in files and symlink targets; repeat after export/stapling.
`python3 scripts/validation/test-macos-public-bundle.py` exercises the gate
and Python bytecode remapping. Release staging repeats the path check.


After notarization and signature validation, run
`scripts/macos-direct-update.py --app PATH --output NEW_DIRECTORY --team TEAM_ID --previous-build N --published-at ISO8601_WITH_ZONE --notes NOTES_FILE`.
It stages a full ZIP, signed appcast and release manifest; it does not publish.
Publish the exact ZIP under the versioned GitHub release URL, verify its bytes
and SHA-256, then publish the unchanged signed feed to
`updates/macos-direct-modern.xml` on GitHub Pages. Do not edit the signed XML.
Never publish an update feed before a compatible notarized bootstrap exists.
Run `python3 scripts/validation/test-macos-direct-update.py` for offline
configuration tests and `scripts/validation/test-macos-direct-update-reminder-policy.sh`
for deterministic seven-day, per-build, persisted preference and manual-bypass
checks. On M1 Max, the signed loopback
`scripts/validation/test-macos-direct-update-fixture.sh` verified fresh automatic
daily checks, native user-attention and Later callbacks, suppression of the
same build and the unchanged next check delay (86400 seconds), a newer build's
offer, persistent opt-out, manual override and update installation only after
native confirmation. The inactive test desktop could not independently exercise
focus-only quit; the same documented attention callback records that first
focus, and the persisted seven-day boundary is covered by the policy test. Synthetic build 1 updated to 2 and its test
preference and explicit opt-out survived relaunch. The feed and archive passed signature
checks with a separate ephemeral test key. Modified files failed verification.

In builds 137 and 138 the About sheet can block relaunch. Close Settings
and click Install and Relaunch if the update has not already started. The downloaded update remains available.

Starting with build 139, Kat dismisses Settings when you confirm installation
and waits for the sheet to finish closing. Choosing Later leaves Settings open.
Other dialogs wait for the user. The signed fixture updated successfully with
Settings open on M3 Pro and M1 Max. Setting `KAT_TEST_UPDATE_MENU=1` runs the
separate menu path, also verified on M3 Pro.

[Build 139 release checks](../publication/macos-direct-1.6.4-2026-12-27.md).
For release acceptance, also check the native menu, update a notarized Direct
copy and verify history and model preservation in a dedicated test profile.
