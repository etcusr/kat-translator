# Kat translator — 23 December 2026 release preparation

**English** | [Русский](kat-1.6.0-2026-12-23.ru.md)

Candidates: iPhone/iPad and Mac App Store 1.6.0 (132), Android 0.7.0 (30), direct Mac 1.6.0. Builds, signing, upload and availability are separate gates. **Android published:** [APK and SHA-256](https://github.com/etcusr/kat-translator/releases/tag/android-v0.7.0). Same signing certificate as 0.6.1; in-place upgrade and launch checked on an isolated emulator. Apple builds remain candidates.

## What's new
- Mac: translate a selection in a floating window, without replacing the main workspace. Use Option-1 in the direct build with permission; in the App Store build use the source app's Translate in Kat translator Service (Option-1 when the app honors that shortcut). Without a selection, Quick translation has an editable text field and an optional microphone for dictation. Translate or Enter copies the completed translation. The movable/resizable panel remembers position, manual size, languages and automatic playback; selected text sizing adapts to content.
- Mac: Option-2 translates a screen region in the image workspace, with system screen-recording permission. You can also import an image without capture permission. The selection and screen region shortcuts are configurable.
- Long translations: visible progressive text when supported by the selected online/local backend. Draft output is not copied, recorded, spoken or treated as complete. Fast online translation is the default for new preferences; existing choices are preserved.
- Text translations retain source paragraph breaks. Improved handling of certain numbers, time expressions, addresses and explicit quantities. Check important information against the original.
- Quality: switch to optional Index 9B on Mac or eligible mobile devices after download. The mobile device check estimates suitability; it is not an actual 9B workload benchmark. A disabled control does not initiate a download.
- iPhone, iPad and Android: advanced options grouped compactly; language selection/search, download recovery, history and image handling improved. Apple Shortcuts can open a text draft, swap languages and speak the last completed translation. Local English pronunciation and various interface/accessibility improvements.

## Scope and evidence
The latest development tree passed 547 OfflineCore tests (3 conditional skips), ordinary iOS/macOS builds and Android JVM/debug builds. Synthetic RU→EN count controls repaired 8 of 72 model output strings with the other 64 byte-identical; Android isolated text UI passed four count samples. Independent Mac speech controls found TinyASR 37/40 correct-word utterances and 0/22 fabricated-word noise calls versus Whisper 39/40 and 13/22; this is not a general WER or a reason to change default recognition. No real-account, physical microphone, or positive mobile Index 9B acceptance is claimed. Development installs on a physical Mac and iPhone do not establish App Store readiness.

Offline is the default. Online requires an eligible ChatGPT account and permission to send selected text or an entire selected image; voice recognition remains local and final transcripts require applicable consent. The product does not send original audio as part of online text translation. See [privacy](https://etcusr.github.io/kat-translator/privacy/) and [licenses](../LICENSING.md).
