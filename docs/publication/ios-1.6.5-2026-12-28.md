# Kat translator for iPhone and iPad 1.6.5 (154)

**English** · [Русский](ios-1.6.5-2026-12-28.ru.md)

[App Store](https://apps.apple.com/app/kat-translator/id6822496243?platform=iphone) · [Release notes in four languages](ios-1.6.5-release-notes.json) · [Source](https://github.com/etcusr/kat-translator/tree/93407ca973a49ff6154c2b4bf787e8779e9c93dd)

## Dictating a reply on iPhone

1. Choose a speech model in Kat and download it. In **Settings → Shortcuts**, add **Kat-chat** or **Kat-RU**. If your copy of Kat-chat predates voice recording, add the current template and check the Action button assignment.
2. Open the keyboard in a chat. Start Kat-chat and speak Russian for up to ten minutes. When Kat records, a timer and a draft of your latest words appear. Tap **Stop** to recognize the full recording. On iOS 26 or later, the Russian text and translation appear in separate rows. Choose which one to copy. If translation fails, you can still copy the original.
3. Paste the result into the chat. The preview can shorten long replies. The clipboard receives the full selection for two minutes on this device. Cancel leaves the clipboard unchanged.

With the keyboard hidden, Kat-chat translates the screen. Kat-RU skips translation. When Shortcuts records the audio, tap to stop within ten minutes. Kat processes the finished file with the selected model. The live preview is available only when Kat records.

## Quick Setup

The automatic Wi-Fi download switch scrolls with the languages and models. Its label wraps. The action bar stays below the list with an opaque background. At accessibility text sizes the actions move into the form.

## Verification

- Checked scrolling and the switch in English and Russian on a simulated iPhone 17 Pro. Checked the reply and recording views in a test host on narrow screens, in both appearances and at larger text sizes. In an isolated test app, Shortcuts displayed the draft and both reply rows on iOS 27.2. Seven UI checks passed. Stop opened the choices. Each copy button returned its complete string, even when the preview was truncated (6,333 Russian characters and 6,778 English characters). Cancelling either step returned no value. These tests checked the action result without writing to a chat or reading the clipboard.
- Passed synthetic audio through `RussianDictation` on iOS 27.2 Simulator. TinyASR recognized the last phrase in both 77-second and ten-minute clips. In a ten-minute test with 205 sentences, it preserved the final words but made a grammatical error in the last sentence. Whisper Q8 completed both lengths. In a separate run, Whisper Q8 took 450 seconds for the 600-second clip. Kat-chat translated the transcripts from both models, including the opening and closing sentences (13,006 and 12,983 UTF-8 bytes of input). These timings are from the M1 Max simulator host.
- At 16 kHz, the importer accepted 9,600,000 samples and rejected one additional sample. The live buffer emitted one stop at the boundary. These tests do not measure uninterrupted background microphone capture on a physical iPhone.
- Checked the distribution signature, both extensions, five signed templates, the on-demand VoxNexus model and 1,002 localization entries. Apple reported missing debug symbols for 70 bundled frameworks. The app and extension symbols match their binaries.
