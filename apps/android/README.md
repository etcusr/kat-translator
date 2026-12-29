# Kat translator for Android

**English** | [Русский](README.ru.md)

[Download 0.8.2 (42) for Android 12+ ARM64](https://github.com/etcusr/kat-translator/releases/tag/android-v0.8.2) · [Installation](../../docs/android/INSTALL.md) · [Android documentation](../../docs/android/README.md)

Wayu remains the default Thai voice. Kat tries to pronounce names like Suski as words and retains letter readings for codes. The optional MakHam female voice is a separate 82.72 MB download. On Android, open Settings → Voices and samples → Thai. [Thai voices on iPhone and Pixel](../../docs/benchmarks/thai-voices-2026-12-20/integration.md).

TinyASR receives 300 ms of silence before speech without delaying recording. Supertonic can speak long translations sentence by sentence at 1× and 1.25×.

Spoken translations start sooner. Kat suggests Irina for Russian and Lessac for English and remembers your manual choices. The bars around the microphone follow your voice. ChatGPT text translation now covers 151 languages and variants, including Balinese.

Install the APK over the previous official app to keep your models, voices and history. Auto uses the bundled VoxNexus for supported pairs. Other supported offline pairs require Index 9B. Upgrading from 0.5.1 removes obsolete OPUS packages and changes OPUS selections to Auto.

[Version 0.5.1 on Pixel 9 Pro](../../docs/benchmarks/android-vox-after-2026-12-16/README.md)

Kotlin and Jetpack Compose provide Voice, Text and Camera. History and Settings are in the toolbar. Settings → Models holds the language setup, downloads and translation model picker. The signed release bundles VoxNexus MT 0.6B Q4_0. Speech packs and voices are separate downloads.

## Changes in the next Android version

In Text, choose Detect language to translate with VoxNexus when it supports both languages. For other supported offline pairs, Kat uses an installed Index 9B or offers its download. A manual Index choice stays active. Editing a draft cancels the pending translation. Clear a language search with × to get back to the full list.

Automatic speech recognition can use another installed TinyASR pack for English. For short English clips with speech before the first recognized word, the EN–RU–UK pack can run one extra pass to recover a missing opening. A missing transcript on a calibration clip counts against that model, so comparison can continue. If the usual fallback for Fluid fails calibration, Auto can use another installed model that passed the test. Kat also handles Russian ordinals with nonbreaking hyphens and checks negative amounts more carefully.

Voices lists the current language pair first. Search by language name or code to find a voice. The bulk download action is hidden during search. If an old voice disappears from the catalog, Kat picks a compatible alternative. A valid manual choice keeps priority even if the voice needs downloading again.

The keyboard preserves paragraphs and indentation in translated selections. If the editor changes the draft while finishing composition, Kat cancels the replacement. When Fluid Speech returns uncertain text, the keyboard displays the transcript for review.

The keyboard can use the script of pasted text to choose the translation direction. For example, with Russian and Chinese selected, Chinese text translates into Russian even on the Russian layout. A warning appears above the translation if VoxNexus detects conflicting amounts or times. Only the selected text goes into your message.

In two-way mode, Kat checks the writing system if Android cannot identify the language. When either language could match, you can choose the direction manually. Exact codes now come first in language search. Regional tags such as `en_US` and `pt-BR` work too. Clearing a result cancels its pending translation.

On devices with enough free memory, the keyboard keeps TinyASR and VoxNexus loaded between phrases in one dictation. It releases them under memory pressure or when memory saving is enabled. When reading the original aloud with audio history off, Kat skips a separate copy of the complete recording.

[Pixel 9 Pro results and build checks (Russian)](../../docs/benchmarks/android-quality-2026-12-29/README.ru.md)

## Translation during dictation in the next version

Open the Kat keyboard and tap the microphone. The original and translation appear as you speak. Kat splits the recording at pauses or works in short sections when speech is continuous. Tap **Stop** to finish processing the remaining audio. Tap either result to insert the complete text. Cancel keeps the field unchanged.

Android’s on-device recognizer shows each section once it is complete. Fluid Speech Pro receives sections shorter than 30 seconds. The keyboard still accepts up to ten minutes overall. The published 0.8.2 release translates after you stop.

## 0.8.2 · Kat keyboard

Open **Kat → Settings → Kat keyboard**. Enable Kat in Android settings and select it for typing.

Letters are larger. The toolbar above the keys has microphone and translation icons and a gear for keyboard settings.

- In **Keyboard languages**, choose your layouts. Available languages are Russian, English, Ukrainian, German, French, Spanish, Turkish, Italian, Portuguese and Polish. Swipe left or right on the space bar to cycle through enabled layouts in the order you chose them. Hold the space bar to open the picker.
- Set **Dictation language** independently. By default, the keyboard uses Kat’s translation pair. Turn on **Separate translation pair** to choose a different pair. Changing layouts leaves these settings unchanged.
- **Vibrate on keypress** is on by default and respects Android settings. Use the switch in keyboard settings to turn it off just for the Kat keyboard.
- Tap the microphone to dictate. Kat shows a draft when available. **Android — on device** shows only the final transcript. Tap **Stop**, then tap the original or the translation to insert it. Recording stops automatically after 10 minutes. Manually selected Fluid Speech Pro accepts up to 30 seconds.
- The **Translate all** icon translates the entire draft. If you select a passage, a second icon appears for **Translate selection**. Compare the original with the translation, then tap **Replace** or the translated text. Kat checks that the field has not changed. The translation limit is 4096 UTF-16 code units.

Install the appropriate speech and translation models in Kat. Only dictation requires microphone access. The keyboard processes data on the device, inserts text without using the clipboard and never sends messages. Password fields and fields marked private by the app allow ordinary keys only.

## 0.7.9 · Install a downloaded update later

If you download an update and decide to install it later, Kat keeps the verified file. After a restart or a cancelled installation, open Settings → About → App updates and tap Install update. This applies to downloads made in version 0.7.9 or later. [Details](../../docs/publication/android-0.7.9-2026-12-27.md).

## 0.7.8: Measured recognition routing and audio import

Voice keeps the measured Auto speech-recognition choice after switching from Text. Interrupted model tests no longer replace a valid comparison, and a failed or cancelled audio-file import preserves the previous recording, translation and timing. Installed models prepare automatically; speech tests remain in Quick Setup. No new model downloads or changes to manual preferences are required. [Details](../../docs/publication/android-0.7.8-2026-12-26.md).

## 0.7.7: Model tests only in Quick Setup

Device performance and speech-model tests now run only when you start them in Quick Setup. Switching two-way translation or returning to the app no longer starts a test. Auto uses the saved compatible result or a verified default; manual choices remain unchanged. Installed models still prepare automatically. [Details](../../docs/publication/android-0.7.7-2026-12-25.md).

## 0.7.6: Automatic model readiness

Installed models are prepared automatically when returning to the app or starting a translation, without tapping Prepare. Memory-saving mode loads models on demand; installed packages, preferences and history are retained. Previously approved interrupted downloads may resume on an eligible unmetered connection. [Details](../../docs/publication/android-0.7.6-2026-12-25.md).

## 0.7.5: Quality-first speech Auto

Auto speech recognition now prioritizes measured accuracy, taking speed into account when the quality is comparable. It avoids excessive delays and keeps critical recognition errors out of automatic selection. The local model test uses verified real speech samples; your models, manual choices and history remain unchanged. The installed Fluid Speech Pro model is shown separately from the result recommended by the device test. [Details](../../docs/publication/android-0.7.5-2026-12-25.md).

## 0.7.4: Automatic local speech-model calibration

Auto uses verified installed models, locally comparing real reference speech for EN/RU/UK when eligible, while retaining validated prior routes. Fluid download is optional and appears in Voice, Speech settings and Quick Setup. [Details](../../docs/publication/android-0.7.4-2026-12-25.md).

## New in 0.7.3: Fluid Speech Pro

An optional fast offline recognizer, separately downloaded (~726 MB) in model settings. Manual 25 languages up to 30 seconds; Auto limited to validated Russian/Ukrainian conditions. Prior manual selection retained. [Details and tests](../../docs/publication/android-0.7.3-2026-12-25.md).

## More accurate optional speech recognition in 0.7.2

The new optional Parakeet TDT v3 export (2026-12-14) improves speech recognition in the existing 25 languages. Open Settings → Models → Speech recognition and download the new Parakeet TDT v3. Your installed previous export and chosen recognition model remain unchanged until you explicitly select the newly verified package. On an ARM64 Android emulator, public-speech WER improved from 7.51% to 4.93% and processing was about 16% faster; sampled peak process PSS increased by about 195 MiB. Physical Android memory and timing have not been verified. Auto routing is unchanged. [A/B evidence](../../docs/android/benchmarks/2026-12-24-parakeet-v3-ab.md).

## Memory-saving mode in the development build

For on-demand loading, open Settings → Memory and diagnostics and turn on Memory-saving mode. The text translator loads when you tap Translate and unloads after the result. You can leave Load model at launch on for later. Your choice under Settings → Models is preserved. Prepare model appears in Text only when the model has yet to load and the app can keep it in memory.

## Quick setup in the development build

In a short window or with large text, scroll to the end of the form for download information and actions. With enough space, they stay at the bottom of the screen.

Tap Settings → Quick setup to review languages, recommended packages and the download size. Back or Later returns to Settings. Opening this screen starts no download. The same wizard is available under Models. For language search, the download panel makes room for the keyboard. Select a language or dismiss the keyboard to see the updated size.

If a speed check is incomplete, tap Check again. Both language searches, your selections and the recognition switch stay in place. Later keeps your saved plan. If the current pair already has an offline model, choose Text to translate without a speech download.

## Starting offline in the development build

In Quick setup or a package card, check the models and size and tap Download once on unmetered Wi-Fi or Ethernet. For a shortcut without a size or list, check these details in the dialog and tap Download. A changed network or estimate requires another review. If space is low, free the amount shown and tap Download again. Failed transfers keep partial data. Cancelling an active transfer discards it.

On Android 13 or newer, tap Notify me when models are ready in Quick setup or Models to request notifications. Downloads and retries work even if you decline.

If a download needs a connection, tap Network settings to open the Android Internet panel. Return to Kat and tap Download. A metered connection needs your approval. Cancel keeps the current setup open. If the installed model covers the pair, choose Later → Text to translate without downloading speech packs.

## Share or select text in the development build

Select text in another app and look for Kat translator under More in the selection menu. You can also choose Share → Kat translator. Review or edit the text and check the languages and translation mode before tapping Translate. Back returns to the original app. If the selected language pair has no offline model in Offline mode, Kat opens language setup.

In an editor that allows replacement, tap **Replace selection** below the finished translation to send it back. The button applies to the exact original selection and preserves surrounding whitespace. After editing the source, for very long results or in read-only apps, use Copy. Back sends no replacement. A single shared image opens a separate preview.

Kat keeps recent outgoing audio and image copies in its private cache so another window can open while the receiving app reads them. It removes copies at least an hour old on a later launch or export. Android can reclaim cache storage earlier.

## Returning to Text in the development build

When you switch apps, your draft stays available while Android keeps Kat running. If Android ends the process, return through Recents. Text shows the completed result again if it is still in history and Save translation text is enabled. Editing the original prevents an old result from returning. You can share an unsaved sample again from the source app. Tap Translate to start a new translation.

## History limits in the development build

Use the search field in History to find words in the original and translation together. For example, “метро subway” finds a saved Russian sentence containing “метро” whose English translation contains “subway”. Long entries show the matching passage. Tap Show full text to expand both sides. The copy buttons always use the complete text.

In Camera, repeated text is translated once per offline photo, with each label kept in place. A steady viewfinder rechecks even a visually similar frame after a short pause. With two-way translation enabled, an empty image prompts you to adjust the shot.

In Settings → Translation history, enter a limit and tap Done on the numeric keyboard. The keyboard closes and the history settings stay open. Text and image limits are independent. Keeping two texts and one picture leaves the older entry with text only. New limits take effect when you exit Settings.

Save translated images works independently of text history. Turning it off keeps older copies and stops saving new ones. Delete entry removes the copy in Kat. The original stays in Photos.

Tap a switch or its label to change the setting. On a keyboard, use Tab to focus the row and Enter to toggle it.

## Gallery photos in the development build

Tap Camera → Photos to choose a picture without camera access. The image fits clear of the controls. Double-tap to zoom, drag to inspect a detail and double-tap again to fit the whole image.

Tap Original to check the photo, then Translation to restore labels at the same zoom. Save and Share are available when the translation is visible. With large text on a narrow screen, scroll the lower panel to choose a mode. Tap ≡ to read the full translation of a dense page in larger type. In a regular two-column grid, short labels read across each row in the direction of the source. Copy uses the same order. Complex pages keep the recognition order.

For a page with a heading above two clearly separated columns of prose, open ≡ and turn on Two columns. The heading appears first, followed by each column from top to bottom. Copy follows the selected order. The switch starts off for each new photo.

If the chosen file cannot open, your previous photo and translation stay on screen. Tap Photos to choose another image.

## Recording controls in the development build

On the Voice tab, buttons wrap onto another row when space is tight. Translate and Cancel stay in place when you tap Pause. If animations are off in Android, the bars around the microphone change brightness with the sound level.

## Audio import in the development build

In Voice, tap Clear original to remove a recording even if the speech model is missing and there is no transcript. The original file and saved history stay intact.

## Permissions in the development build

The reason and the action are separate. Tab focuses the button and Enter activates it. Camera asks only when you tap Start or Allow access. System pickers work without camera or microphone access. After repeated denial, the notice opens Android settings. Granting access from the microphone notice or settings leaves recording stopped until you press Record.

On a fresh Android 36 AOSP ARM64 emulator with a virtual camera, set ANDROID_SERIAL to its emulator ID and run `bash apps/android/check-permissions.sh` from the repository root after preparing build dependencies. The script installs Kat Acceptance, checks text sharing before the permission flows and leaves the test build in place.

## Build and verify

For cold starts and memory use, use a dedicated offline AOSP 36 ARM64 emulator with bundled VoxNexus. Run `bash apps/android/check-low-memory.sh` with ANDROID_SERIAL set after dismissing initial setup. It restarts the acceptance app, adds synthetic history and leaves VoxNexus selected with automatic loading on and memory saving off.

For the debug upgrade check from 28 to 29, prepare both source trees with a shared debug key and a fresh offline AOSP 36 ARM64 emulator. Run `bash apps/android/check-debug-upgrade.sh /path/to/prepared-0.6.0-checkout` from the newer repository root.

For local package recovery checks, install the debug acceptance and test APKs on a dedicated disconnected AOSP 36 ARM64 emulator, set ANDROID_SERIAL and run `bash apps/android/check-local-packages.sh` from the repository root. With bundled VoxNexus, add `--with-vox` to test the service with notifications denied. That check declines the Android prompt if needed.

Use the pinned Android SDK, NDK, JDK and native dependencies expected by [the build scripts](../../scripts/android/). Prepare the standard media libraries first. The following example is for a configured build host with the licensed VoxNexus files and pinned runtime available locally. Android requires VoxNexus engine v0.1.3 (commit `356d5e133bf24fa831c792bbe7996dfb415f37af`) at `Dependencies/vendor/voxnexus-mt-android` or an explicit `KAT_VOX_SOURCE`. Preserve the Apple runtime checkout at its separate pin. Android A/B evidence.

```sh
source scripts/android/env.sh
python3 scripts/generate-model-catalog.py --check
python3 scripts/generate-android-ui-strings.py --check
python3 scripts/build-tinyasr.py --android
bash scripts/android/setup-vox.sh
cd apps/android
./gradlew -PkatVox=true testDebugUnitTest :app:lintRelease :app:assembleRelease :app:assembleDebugAndroidTest
```

For a build without VoxNexus, omit its setup command and Gradle property. The release task produces an unsigned APK. Sign it outside the repository. Keep the same signing identity for updates. Check the signed file using `python3 scripts/validation/android_readiness.py --apk PATH`.

The [catalog](../../assets/catalogs) defines downloadable packages. Unsupported saved model choices return to Auto. Keep independent tests for upgrades, switching directions and using the app without network access. [Remaining device checks](../../docs/android/DEFERRED_PARITY.md).

**Powered by VoxNexus.** Settings → About → Model terms of use includes the license, NOTICE, Gemma terms and runtime license. Gemma section 3.2 use restrictions apply to use and distribution of the model. [Gemma terms](https://gemma.ai/resources/terms/).
