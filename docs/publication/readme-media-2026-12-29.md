# How the Kat demos on GitHub were made

29 December 2026 · [Русский](readme-media-2026-12-29.ru.md) · [README](../../README.md) · [Media](../../site/assets/readme)

Each demo has an English and a Russian version. The videos are silent, use sample content and shorten pauses. The timing does not measure model performance.

| Demo | English | Русский | Format |
|---|---|---|---|
| Mac Quick Input, screen regions and dictation | [14s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-en.mp4) | [14 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-ru.mp4) | 1600 × 900, 420 frames |
| Buying a ticket, finding the platform and replying in a chat | [16s](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-en.mp4) | [16 с](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-ru.mp4) | 1600 × 900, 480 frames |
| Translating a draft with the keyboard | [8s](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard-ru.mp4) | 1080 × 2400, 240 frames |

## What the clips show

- **Mac Direct.** Quick Input was captured in an isolated test copy of Kat 1.6.6 (141). The selection handler received a question about buying a ticket. Kat’s audio test input replayed locally synthesized speech about a train arrival. Whisper transcribed it and VoxNexus translated it in both language directions. The clip shows recording, recognition and the final result. Keycaps illustrate ⌥1 and ⌥2. The ⌥2 scene pairs an animated selection with an earlier screenshot of Kat translating a sample sign from an image file. The shoot did not test system hotkeys, screen recording permissions or a physical microphone.
- **Windows Direct 0.1.3 (50).** Both WPF windows were captured on Windows 11 ARM64 with a separate profile. The test used [build 50 source](https://github.com/etcusr/kat-translator/commit/152079c9b9505dc6c75921ece858333f198f0b1c) and native libraries from the installed release. Both the main window and Quick Input translated offline into English and Russian.
- **Android 0.8.3 (43).** The recording shows the Kat keyboard typing, previewing and replacing a reply in a demo editor on an offline AOSP API 36 ARM64 emulator. No messages were sent. Camera screenshots show a train sign before and after translation with PP-OCR and VoxNexus.
- **iPhone.** The gallery uses a different screenshot of screen translation settings from the 28 December session. It was not recaptured on build 155.

## Checks

All six H.264 MP4s decoded fully at a constant 30 frames per second with fast start enabled. Each GIF has 200 frames at 40 ms per frame and loops every 8 seconds. The previous preview had 47 frames over 18 seconds. The README supplies a still for reduced motion. The animated preview and its two neighboring images total less than 1 MB per language, excluding the full-size gallery.
