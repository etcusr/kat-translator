# Kat in development builds

**English** | [Русский](KAT_DEVELOPMENT.ru.md)

**Current release candidate:** [changes and limitations](publication/kat-1.6.0-2026-12-23.md). Mac Option-1 opens the quick panel; Store selections use the system Service, Direct reads permitted selections. Option-2 captures a region with permission. The separate clipboard shortcut was removed. Paste or dictate in the quick input panel if no selection is available.

[Android 0.5.0 and Apple 1.4.0 candidates](publication/kat-2026-12-16.md)

16 December 2026. Apple changes following Kat 1.3.1 are tested in the separate Kat Acceptance app on iPhone and in a Mac test build. A matching version number does not establish App Store availability.

16 December tests in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · 14 December measurements in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) · [Open work](BACKLOG.md) · [Model terms](LICENSING.md)

## Launch and model preparation

The new Kat mark follows the original outline. The system launch images on iOS and Android and the app icons for all three platforms come from one drawing. Rebuild them with `swift scripts/render-kat-mark.swift` on macOS, or add `--output <directory>` to preview them separately.

Kat opens the translator as soon as it is ready. During checks the current step appears under the logo. The moving bars indicate activity. Longer waits can show the existing cat scenes after 1.5 seconds. This never delays startup. Reduced motion keeps the activity indicator still.

## Getting started on iPhone

1. Choose languages and a translation mode. Offline is the default. The Offline / Auto / Online switch appears in setup, on the main screen and in the camera.
2. To use the network, review what Kat will send to OpenAI and tap **Allow and sign in**. If already connected, approve the required data types. Cancelling the consent prompt keeps the previous mode.
3. For Online text and photos you can skip model downloads. For the microphone, select the spoken language and tap **Download for conversations**. Turning speech output off limits this download to recognition.
4. To work offline, download the translator and language packs in advance. The translation screen shows size, progress and retry actions. Use the speaker icon next to a language to add a voice. Metered connections may require confirmation. Before travelling, try both directions without a connection.

## What leaves the device

| Action | Offline | Auto | Online |
|---|---|---|---|
| Text or a selected image | Local models | ChatGPT first. A compatible local model can take over for unavailable service, account limits or connection problems | Requires ChatGPT. Kat reports an error if it cannot complete the request |
| Microphone on iPhone, iPad, Mac and Android | Local | Local | Speech recognition runs on the device. After recording stops, Kat sends only the transcript to ChatGPT with permission |
| Audio import, speech synthesis and camera preview | Local | Local | Local |

Online image translation sends **the entire selected frame or screenshot** as a JPEG. Changing modes alone never sends an earlier image. Changing translation parameters can trigger another request for that image. If the connection drops, the data may already have reached OpenAI. Each request uses `store: false` and omits previous conversation turns. Connected plan limits apply. Kat has no automatic paid API fallback, separate chat folder or dependency on a running Mac. The app’s local history settings still apply.

Sign-in and consent are separate. One permission covers text and selected images. Microphone transcripts require additional consent. Switching to Offline preserves permissions. You can revoke permission while staying signed in. Signing out clears permissions.

## Permissions on Mac

The [Mac selection workflow](macos/README.md) was verified in Brave on macOS 27.3. In direct build 92, Kat handles ⌥1. After approval, the shortcut does not need to be pressed again.

- In direct build 1.4.0 (92), choose your shortcut in Kat’s shortcut settings. With Kat running and access to the source app granted, select text and press **⌥1** (default). Kat reads the selection from the active app. If the browser needs time, Kat waits 60 ms and then another 120 ms before retrying. An immediately available selection incurs no delay. If the permission appears enabled but Kat still asks, check that the copy you authorized matches the one running. After changing editions, reselect the installed copy in **Privacy & Security → System & App Protection Override → Choose Apps** on macOS 27.3. You can select multiple source apps.
- In the sandboxed Mac App Store release, selection is passed through [macOS Services](https://support.apple.com/guide/mac-help/mchlp1012/mac); the source app must support the service and its shortcut. For 1.6.0, ⌥2 captures a screen region, while ⌥1 in Direct opens quick entry when no selection is available. The final quick translation is copied automatically; ⌥3 has been removed.
- On macOS 27.3, the direct build requests access only to the source app, once per app per Kat session. If no system sheet appears within 1.25 seconds, Kat opens access settings and shows a guide during initial setup. Later silent requests offer **Open permission settings…**. Existing permissions remain in effect. Earlier macOS versions use only existing grants.
- In Settings, choose **+ → Kat translator → Choose Apps** and select the apps you use. Kat waits up to 90 seconds without reading text from Settings or confirmation panels. Pressing ⌥1 again during setup keeps the original request. After approval, Kat tries to bring the original app back. If needed, return to it yourself with the text still selected. Kat checks permission again and translates the current selection. Closing the guide, quitting the source app or switching to an unrelated app cancels the wait.
- Only a region capture (⌥2) needs screen access. Recording uses the microphone. Model completion notifications can be enabled separately in Downloads. Existing permissions persist. See [Apple’s instructions](https://support.apple.com/en-us/149699) for limiting previously granted system-wide access.

## Two-way translation

On iPhone, iPad, Mac and Android, select two languages during setup. **Two-way translation** starts enabled for a new pair. Kat remembers your choice. In the Russian ↔ English pair an English sentence produces Russian, then a Russian reply produces English. The picker order stays the same.

- Turn off the switch to fix the direction. The swap button reverses and fixes the direction. The existing **Auto** source language still keeps a fixed target.
- **Switching speech direction on Android.** Swapping languages or selecting them in the list keeps a prepared recognizer if both languages use the same installed package. A different package or a model released to free memory can require preparation again.
- **Text and images.** Mac selections, clipboard input, Services and screen regions follow the same pair. A single direction applies to the whole image. For online translation one request handles language selection and translation. If the language is unclear, choose the source in Kat. An explicit online retry can resend an image.
- **Conversation.** Whisper detects the language of each recording. Record one turn in one language at a time. When the detected language is outside the pair, choose a source to retry the recording. TinyASR has a record button for each supported language once both packs are available. Shared packs download once.
- **Wrong direction.** On iPhone and Mac, select Reverse direction once on a completed, automatically detected two-way turn. Kat recognizes the recording again in the other language and keeps one translation entry. A new recording, clearing or switching the pair discards the retry. Online mode sends the corrected transcript to ChatGPT under the current grant.
- **VoxNexus review on Apple.** When numbers, times, currency markers, common units, alphanumeric codes or signs of negation differ, compare the result with the original. Kat keeps the model's text, pauses automatic speech for the flagged result and leaves manual playback available. This heuristic can miss errors or flag valid translations.
- **Screen translation and the Action Button.** In Kat settings, open **Screen translation**. Tap **Add** beside Kat-preview and confirm in Shortcuts. If you already have Kat-preview, tap **Open Kat-preview in Shortcuts** to see it without running it. Choose **Edit** on its card to see the actions. On a supported iPhone, go to **Settings → Action Button**, swipe to **Shortcut**, then choose **Kat-preview**. Hold the button while viewing the screen to translate.
- **Shortcuts.** Open **Shortcuts** in Kat settings to see the built-in actions or add Kat-preview for a preview, Kat-screen to work with the translation in Kat, or Kat-voice for audio files. Confirm each import in Shortcuts.
- **Quick access to voice on iPhone.** In [Action button settings](https://support.apple.com/guide/iphone/use-and-customize-the-action-button-iphe89d61d66/ios), select Shortcut and then Conversation in Kat. The action opens Voice with the selected pair. Tap the microphone to record.
- **System selection translation.** On iOS and iPadOS 18.4 or later, tap **Open Settings** on the empty **Text** tab or **Default translation app** in Kat settings. In [Default Apps](https://support.apple.com/en-us/121430), choose **Translation → Kat translator**. **No thanks** dismisses the suggestion. Select text in another app and tap **Translate**. Kat shows the translation in the system sheet. Tap **Copy** or, in an editable field that permits it, **Replace selection**. The extension uses Apple’s on-device language packs. It has no access to Kat’s ChatGPT account. [iPhone checks in Russian](benchmarks/ios-system-selection-2026-12-27/README.ru.md).
- Measurements and limitations on iPhone 17 Pro and M1 Max, in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)).
- **Android selections.** Pick Kat in the system text selection menu. Review the text and tap Translate to start the selected mode. Editors that allow replacement can receive the completed translation with Replace selection.

## How Kat chooses models

**Translation mode**, **recognizer selection** and **language detection** are independent. For instance, choosing Online and Russian as the spoken language can give you local TinyASR recognition and ChatGPT translation.

During setup Kat checks memory, estimates offline translation capacity and measures a separate speech workload. Tap a stage to see its purpose. The check uses no microphone or model downloads. The result is cached on the device. You can rerun it in setup. The selected languages and preferences determine the models and download size.

Method, results and limitations in Russian ([local evidence summary](publication/kat-1.6.0-2026-12-23.md))

| Task | Behavior |
|---|---|
| Economy recognition | TinyASR on Apple and Android. 33 packs ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) cover 70 languages and 7 extra variants. Russian, English and Ukrainian share one 33.4 MB file. Vietnamese has a separate pack. Setup counts shared downloads once |
| Recognition in Auto | For supported languages, setup proposes Whisper with at least 5.5 billion bytes of RAM and a speech workload result of at least 630 GFLOP/s. Slower devices and memory-saving mode favor TinyASR. The threshold is provisional. Language compatibility and existing downloads also count. Manual choices apply across modes |
| Unknown language | Automatic language detection in this path requires Whisper. Outside TinyASR coverage Kat uses other supported local recognizers. Translation and speech output have separate language coverage |
| Offline translation | Kat offers VoxNexus (31 languages, when bundled) and Index 9B (149 languages on Apple and 150 on Android). Auto recommends VoxNexus on every device when both languages are covered and the build includes it. Other offline pairs use Index 9B. Auto can keep using an installed Index when VoxNexus is missing. Manually selecting Index keeps it in use. |
| ChatGPT translation | ChatGPT text translation offers 150 languages and variants on Apple and 151 on Android. Balinese is online only. Ukrainian remains available on Android. Choose online mode explicitly and sign in to use it without downloading a translation model. Speech recognition, OCR and playback have separate coverage. |
| Compact translation on Apple | VoxNexus MT 0.6B Q4_0, 31 languages, 362.85 MB. iPhone uses on-demand resources. Prepared Mac builds include the files. The license, NOTICE and Gemma restrictions are available offline. The separate checkbox for the integrated model was removed. End users need no Hugging Face account |
| Android 0.5.0 (24) | Choose a language pair on first launch. A short device check recommends speech recognition and translation separately. Tap a stage to see what Kat is testing. Use Settings → Models to change the recommendation or download more languages. The release includes VoxNexus MT 0.6B for 31 languages. Index 9B is an optional download for devices with enough memory. [APK](https://github.com/etcusr/kat-translator/releases/download/android-v0.5.0/kat-translator-0.5.0-arm64.apk) |

## Voice and latency

- **Timing labels.** Diagnostics identify the actual recognizer. Total time to text combines recognition and translation. Voice preparation, synthesis and hardware playback latency are excluded.
- **During recording.** With automatic playback enabled, Kat can preload the installed voice. High temperature and memory saving restrict this work. VoxNexus translates after recording stops. Dismissing that tip keeps actual thermal and error messages visible. With two-way recording Kat prepares one likely Piper voice, then verifies the target after recognition. Translation starts after recording stops.
- **Short online turns.** For RU ↔ EN iPhone microphone transcripts up to 160 characters, Kat prefers GPT-6 Luna with low reasoning effort when available. Model discovery and voice preparation can start during recording. Other requests use the regular account catalog selection.
- **Busy microphone.** If iOS prioritizes a call, wait until it ends and retry. Kat handles transient activation failures separately. Signing in to ChatGPT again is unnecessary.

## Images and loading

On Mac, Image mode keeps the original on the left. Choose **Text** or **On image** on the right. Kat remembers the choice and reuses the translation. If edits change the paragraph count, the image retains the initial translation and the editor keeps the changes.

On Apple devices seven silent winter scenes play in random order during model preparation, setup downloads and downloads from the inline prompt. Each appears once per cycle. The last scene is remembered across launches. Reduce Motion shows a still image. Compact download rows keep the small cat. The app continues immediately when ready.

## Sign-in and updating

Kat on Apple renews an active session without a browser when possible. A verified ID token in the device Keychain may let a returning user skip account selection. Existing sessions gain this hint when a fresh ID token is issued. No advance sign-out is needed.

**Safari’s first sign-in warning remains open.** The current configuration returns control over local HTTP on the device. If Safari warns about an insecure connection, close the sign-in window and use Offline. The prepared HTTPS alternative requires a registered client with an approved callback, confirmed translation access under the plan and an associated domain. Buying a domain alone is insufficient.

For Kat Acceptance updates preserve app identity, Keychain access and the app container. Install over the previous version. The signing dates and post-install checks ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) apply only to the tested installation.
