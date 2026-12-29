# How the Kat demos on the site and GitHub were made

29 December 2026 · [Русский](readme-media-2026-12-29.ru.md) · [README](../../README.md) · [Media](../../site/assets/readme)

Each README includes 13 interface screenshots and nine short silent demos. Open any screenshot to view it at full size. The demos use sample phrases. Scene timings do not measure model performance.

| Demo | English | Русский | Format |
|---|---|---|---|
| Mac Direct selection, screen region and dictation | [18s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-en.mp4?v=2) | [18 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-ru.mp4?v=2) | 1920 × 1080, 60 fps |
| Dictating a chat reply on Mac | [11s](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-en.mp4) | [11 с](https://etcusr.github.io/kat-translator/assets/readme/kat-mac-chat-ru.mp4) | 1920 × 1080, 60 fps |
| Dictating a chat reply on Android | [9s](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-en.mp4) | [9 с](https://etcusr.github.io/kat-translator/assets/readme/kat-android-dictation-ru.mp4) | 1080 × 1728, 60 fps |
| Buying a ticket, finding the platform and replying in a chat | [16s](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-en.mp4?v=2) | [16 с](https://etcusr.github.io/kat-translator/assets/readme/kat-tour-ru.mp4?v=2) | 1600 × 900, 30 fps |
| Translating a draft with the keyboard | [8s](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/readme/kat-keyboard-ru.mp4) | 1080 × 2400, 30 fps |
| Windows selection | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-windows-en.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-windows-ru.mp4) | 1280 × 1080, 60 fps |
| iPhone voice | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-en.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-ru.mp4) | 960 × 1840, 30 fps |
| iPhone Duo voice | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-duo-en.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-iphone-duo-ru.mp4) | 1440 × 1080, 30 fps |
| iPad message | [8s](https://etcusr.github.io/kat-translator/assets/demos/kat-ipad-en.mp4) | [8 с](https://etcusr.github.io/kat-translator/assets/demos/kat-ipad-ru.mp4) | 1200 × 1600, 30 fps |

## How we made the demos

- **Windows.** In a sample note, the pointer selects a question about a ticket. Alt+1 reveals a capture of Quick Input with the translation. The selection, keystroke and copy action are animated.
- **iPhone and iPhone Duo.** Animated taps and a waveform illustrate recording. The finished transcript and translation come from Kat’s gallery. The Duo demo shows the inner screen.
- **iPad.** The animation uses a text translation screenshot to show pasting a message about a meeting and tapping Translate.
- **Mac Direct.** A cursor selects a question about a ticket in a note. Pressing ⌥1 brings up the translation. Then ⌥2 turns on the crosshair. Dragging over the library sign opens the image next to its translation in Kat. In the last scene ⌥1 with no selection opens Quick Input with a microphone button.
- **Mac chat.** A separate clip starts with a question about the train’s arrival. Quick Input shows the dictation and translation. The copy button and ⌘V transfer the answer to a draft. Kat also copies the result automatically if the clipboard stays unchanged during recording.
- **Android chat.** The demo combines a sample conversation and Kat 0.8.3 keyboard captures with an animated recording sequence. After stopping, the user can choose the transcript or translation. Tapping the translation inserts it in an empty message field. The Replace button belongs to the separate typed draft workflow.
- **Mac source material.** Quick Input was captured in a test copy of Kat 1.6.6 (141). The selection handler received a sample question. Kat’s audio test input replayed synthesized speech. Whisper transcribed it and VoxNexus translated it. The library sign comes from an earlier image translation in Kat. Pointer gestures, shortcuts, taps, interim words and the waveform are simulated. No desktop or room audio was recorded. The videos do not test system permissions, global shortcuts or microphone access.

## Interface screenshots

- **Windows Direct 0.1.3 (50).** Both WPF windows were captured on Windows 11 ARM64 with a separate profile. The test used [build 50 source](https://github.com/etcusr/kat-translator/commit/152079c9b9505dc6c75921ece858333f198f0b1c) and native libraries from the installed release. Both the main window and Quick Input translated offline into English and Russian.
- **Android 0.8.3 (43).** The recording shows the Kat keyboard typing, previewing and replacing a reply in a demo editor on an offline AOSP API 36 ARM64 emulator. No messages were sent. Camera screenshots show a train sign before and after translation with PP-OCR and VoxNexus.
- **Mac.** The main window shows the sign alongside its translation. Quick Input shows the dictation result.
- **iPhone, iPhone Duo and iPad.** Voice and text screens come from the [site gallery](../../site/assets/tour) published on 26 December. The build number for these captures is unknown.

## Site and checks

On the home page, the second iPhone and Android example shows both the original and the translated text. The [iPhone gallery](https://etcusr.github.io/kat-translator/screenshots/index.html?language=en&platform=iphone#screen) and guide show the text view of the translated library notice. We captured the dark airport train sign in [Kat for Android](https://etcusr.github.io/kat-translator/screenshots/index.html?language=en&platform=android#camera) in English and Russian. The app draws a white label behind each translation. The train video repeats the translation in large type beside the phone.

The lime bars behind the device form a sound wave. Each rises and falls in time with simulated speech. The animation uses no sound or microphone. It pauses off screen and while a video or enlarged screenshot is open. It stays still when reduced motion is enabled.

The [home page](https://etcusr.github.io/kat-translator/?language=en#demo) and [gallery](https://etcusr.github.io/kat-translator/screenshots/index.html?language=en&platform=windows) share a [media list](../../site/media.js). Changing the language keeps the selected platform. The iPhone, iPhone Duo and iPad videos come in all four languages. For Mac, Windows and Android the Spanish and Turkish pages label English videos with EN. The [guide](https://etcusr.github.io/kat-translator/guide/index.html) retains the 44-second walkthrough.

The README keeps videos and screenshots in separate collapsed sections. Expand Videos and press play beneath a title. Each MP4 is a GitHub attachment whose permanent URL sits in its own paragraph inside `<details>`. When replacing a clip, update both the site file and the attachment in the corresponding README.

On the home page, the player takes the place of the examples. Close it to bring the screenshots back. In the gallery it opens above the screenshots. Choosing another device stops playback. In the guide, press the cover to watch the walkthrough in place.

All 24 MP4 files were decoded, including localized variants. On the site videos load only on request. Run `python3 scripts/validation/check_site_media.py` with Playwright and Chromium to check both READMEs, device switching, image dimensions and playback.
