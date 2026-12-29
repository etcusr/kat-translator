# How the Kat demos on GitHub were made

29 December 2026 · [Русский](readme-media-2026-12-29.ru.md) · [README](../../README.md) · [Media](../../site/assets/readme)

Each README includes 12 interface screenshots and five short silent demos. Open any screenshot to view it at full size. The demos use sample phrases. Scene timings do not measure model performance.

| Demo | English | Русский | Format |
|---|---|---|---|
| Mac Direct selection, screen region and dictation | [18s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-en.mp4?v=2) | [18 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-ru.mp4?v=2) | 1920 × 1080, 60 fps |
| Dictating a chat reply on Mac | [11s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-en.mp4) | [11 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-ru.mp4) | 1920 × 1080, 60 fps |
| Dictating a chat reply on Android | [9s](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-en.mp4) | [9 с](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-ru.mp4) | 1080 × 1728, 60 fps |
| Buying a ticket, finding the platform and replying in a chat | [16s](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-en.mp4) | [16 с](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-ru.mp4) | 1600 × 900, 30 fps |
| Translating a draft with the keyboard | [8s](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard-ru.mp4) | 1080 × 2400, 30 fps |

## How we made the demos

- **Mac Direct.** A cursor selects a question about a ticket in a note. Pressing ⌥1 brings up the translation. Then ⌥2 turns on the crosshair. Dragging over the library sign opens the image next to its translation in Kat. In the last scene ⌥1 with no selection opens Quick Input with a microphone button.
- **Mac chat.** A separate clip starts with a question about the train’s arrival. Quick Input shows the dictation and translation. The copy button and ⌘V transfer the answer to a draft. Kat also copies the result automatically if the clipboard stays unchanged during recording.
- **Android chat.** The demo combines a sample conversation and Kat 0.8.3 keyboard captures with an animated recording sequence. After stopping, the user can choose the transcript or translation. Tapping the translation inserts it in an empty message field. The Replace button belongs to the separate typed draft workflow.
- **Source material.** Quick Input was captured in a test copy of Kat 1.6.6 (141). The selection handler received a sample question. Kat’s audio test input replayed synthesized speech. Whisper transcribed it and VoxNexus translated it. The library sign comes from an earlier image translation in Kat. Pointer gestures, shortcuts, taps, interim words and the waveform are simulated. No desktop or room audio was recorded. The videos do not test system permissions, global shortcuts or microphone access.

## Interface screenshots

- **Windows Direct 0.1.3 (50).** Both WPF windows were captured on Windows 11 ARM64 with a separate profile. The test used [build 50 source](https://github.com/etcusr/kat-translator/commit/152079c9b9505dc6c75921ece858333f198f0b1c) and native libraries from the installed release. Both the main window and Quick Input translated offline into English and Russian.
- **Android 0.8.3 (43).** The recording shows the Kat keyboard typing, previewing and replacing a reply in a demo editor on an offline AOSP API 36 ARM64 emulator. No messages were sent. Camera screenshots show a train sign before and after translation with PP-OCR and VoxNexus.
- **Mac.** The main window shows the sign alongside its translation. Quick Input shows the dictation result.
- **iPhone and iPad.** Voice and text screens come from the [site gallery](../../site/assets/tour) published on 26 December. The build number for these captures is unknown.

## Checks

Both languages were checked for full-size image links and all ten MP4s were decoded. The videos use H.264, a constant frame rate and fast start. Each language includes three new animations and the two earlier demos of a train trip and a typed reply. The chat is a sample conversation. No messages were sent.
