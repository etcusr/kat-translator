# Android device acceptance

**English** | [Русский](DEFERRED_PARITY.ru.md)

## Android acceptance at a glance

- [x] **AOSP 36 ARM64 emulator.** Development builds covered setup and retry, offline text, selection and sharing, local package transfer, audio and photo imports, PNG export and an update with a debug key. Build-specific evidence follows.
- [ ] **Phone.** Check live camera, microphone, playback, Bluetooth, heat and memory pressure. Verify return to the sender after selecting or sharing text.
- [ ] **Signing.** Verify an update with the same release certificate and retained packages, permissions and history.
- [ ] **Account.** Check sign-in, confirmation before sending and return to offline mode.

## Development build · 21 December 2026

- [x] AOSP 36 ARM64 emulators. Both the selection menu and Share opened the editor for a supported pair and language setup for a missing offline model. Cancellation kept the draft. Back returned to the sender. Screens and checks ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)).
- [x] AOSP 36 ARM64. Quick setup ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) opens directly from Settings in RU, EN, ES and TR. Closing it kept the pair, model, language plan and pending first-run setup.
- [x] Compact setup and keyboard ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Checked on emulators at 320 dp with 150% text and at normal width. The title and stage names fit in RU, EN, ES and TR. An English search showed French above the keyboard. Selecting it restored the package size. Later discarded the draft.
- [x] AOSP 36 ARM64. Offline first launch ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) without packages, Android Internet panel, Back, Cancel and retry. With bundled VoxNexus, cancelling a speech download still allowed offline text translation. An automated dialog test simulated reconnection. Live reconnection remains open.
- [x] AOSP 36 ARM64. Local HTTPS transfer ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) with an interrupted file, retries from the saved offset, one active task and a clean restart after cancellation. Storage limits and network types were simulated. Actual disk exhaustion and live reconnection remain open.
- [x] Offline translation in both directions ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) with VoxNexus on the same ARM64 emulator with about 2.4 GiB of guest RAM. Memory pressure on a real phone remains open.
- [x] Download consent and notifications ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). AOSP 36 ARM64. Verified a visible summary and an unsized shortcut, simulated network changes and real Android notification denial. The foreground service started twice for cached VoxNexus. A public transfer through the service remains untested.
- [x] Cold starts with 4 and 8 GiB RAM limits ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) on AOSP 36 ARM64. Checked the explicit VoxNexus selection, normal and memory-saving mode, and offline EN ↔ RU text. The emulator did not exercise an Android low-memory kill.
- [x] AOSP 36 ARM64, 4 GiB. Return through Recents after background process death ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Checked directed EN → RU, manual VoxNexus selection, both text history settings, repeated sharing from a test app and audio picker cancellation. Android reported KILL BACKGROUND. Actual low-memory eviction remains untested.
- [x] Labelled switches ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) on AOSP 36 ARM64. Verified label and thumb taps, Tab and Enter, a wrapping label, disabled state and metered consent. TalkBack speech was not tested.
- [x] Android debug update 28 → 29 ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) on AOSP 36 ARM64 with a shared debug key. Two fixture packages, VoxNexus, EN → RU, history, retention settings and three permission denials survived. Translation and picker cancellation passed. Release signing and API 31–32 remain unchecked.
- [x] Clear imported audio without a transcript on Android ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). A synthetic WAV opened through the system picker with microphone access denied. Clearing it preserved the file and history. Speech recognition remains untested.
- [x] Android checks without a microphone ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). AOSP 36 ARM64 covered silence, noise, quiet and normal synthetic speech, pause and resume, 320 dp at 200% text and animations off. Physical capture remains open.
- [x] Incomplete device check on Android ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). AOSP 36 ARM64 lacked a usable GPU for the speed estimate. Check again retained language searches and selections. Later allowed offline EN → RU with VoxNexus.
- [x] Android gallery with camera access denied ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). AOSP 36 covered the system picker, two PNGs with columns, a 5° tilt, six ML Kit and VoxNexus blocks per image, cancellation and zoom. Preview label tests ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) covered single-line words, opaque source coverage and a short Arabic label.
- [x] Dense pages and PNG export ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Two 16-word pages passed on an emulator. Checks covered source regions, translation, the final line, file edges and viewing the original.
- [x] Android photo text order ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Each dense page showed 16 translations in the expected order. JVM cases used supplied boxes for a heading over two columns, a single column and Arabic text with numbers.
- [x] Retry photo selection on Android ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). On AOSP 36 the previous translation survived a truncated PNG and picker cancellation. Retry on the same screen produced a new result. A separate test covered an unavailable file.
- [x] Android photo history ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). On AOSP 36 a photo saved without text reopened after restart. Disabling the switch prevented new saves. Checks covered cancellation, deleting one entry and preserving the source files.
- [x] Android text and image limits ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Verified both limit combinations, cleanup on closing Settings and restoration in fresh Activity instances. Age-based expiry was outside this check.
- [x] Manual two-column reading on Android ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)). Verified 17 lines under one heading, return to standard order, retention after a failed replacement and reset for a new image.
- [x] Numeric history limits ([local evidence summary](../publication/kat-1.6.0-2026-12-23.md)) on AOSP 36. Keyboard Done finishes editing and exposes audio controls. Five separate runs and the five settings and navigation checks passed after reproducing the issue.
- [ ] Pixel follow-up on an isolated test install. Select and share one sentence, check for a single Kat target, wait for an explicit Translate tap and return with Back. No camera or microphone request should appear.

## Android 0.5.1 (25)

On Android 16 ARM64 the emulator upgraded the signed APK from 0.5.0 (24) to 0.5.1 (25). All 12 files larger than 1 MiB retained their SHA-256 values. Of 181 unit tests, 177 passed and four were skipped. Lint reported no errors, 50 warnings and four hints. [Russian ↔ Vietnamese on Pixel 9 Pro](../benchmarks/android-vox-after-2026-12-16/README.md).

On a Pixel 9 Pro the main Kat installation updated from 0.5.0 (24) to 0.5.1 (25) with its previous local signing identity. The installed APK passed SHA-256 verification. Kat retained its original install timestamp and launched. The separate Kat Acceptance app was unchanged. All 5,351 application files, excluding signature metadata, had the same hashes as in the public APK.

## Android 0.5.0 (24)

16 December 2026 · [Android 0.5.0 and Apple 1.4.0 candidates](../publication/kat-2026-12-16.md)

Choose a language pair on first launch. A short device check recommends speech recognition and translation separately. Tap a stage to see what Kat is testing. Use Settings → Models to change the recommendation or download more languages. The release includes VoxNexus MT 0.6B for 31 languages. OPUS covers individual directions. Index 9B is an optional download for devices with enough memory.

The release checks covered the signing certificate, APK alignment, package contents and the model and license checksums. Of 172 JVM tests, 168 passed and four were skipped. Release lint reported 50 warnings, four hints and no errors. An Android 16 ARM64 emulator upgraded from a test version with Index 2B selected to Auto with VoxNexus. All 11 previously downloaded files larger than 1 MiB retained their SHA-256 values. Translating “Where is the train station?” in Offline produced “Где находится железнодорожный вокзал?”.

A Pixel 9 Pro updated the main app in place from 0.4.6 (21) to 0.5.0 (24). The test device required its previous local signing identity. All 5,351 application files matched the public APK by SHA-256. Checks covered the installed version, retained first-install timestamp and launch to the home screen. The separate test app was unchanged.

## Still to verify

- On physical hardware, check microphone input, playback, camera, online sign-in, offline cold starts and long sessions. The emulator test used a prepared phrase and no personal account.
- Run a second pass on lower-memory ARM64 phones. Check both language directions, memory pressure and repeated downloads.
- Validate a second release signed with the same certificate before shipping the next update. Keep signing material outside the repository.

[Install](INSTALL.md)
