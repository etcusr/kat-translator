**English** | [Русский](integration.ru.md)

# Thai voices in Kat · 20 December 2026

[Android 0.6.1 (29)](https://github.com/etcusr/kat-translator/releases/tag/android-v0.6.1) and Kat Test 1.5.0 (89) on iPhone use the same pronunciation rules. The Mac source includes them too. The Apple builds previously submitted for review predate these changes.

## What changed

- Wayu remains the default with 12 speaker choices. The optional [MakHam female INT8 voice](https://huggingface.co/pythainlp/MakHamTTS/tree/cd812941e8848bffe0dcc9182720ba7cc8ddd13e/fastthaig2p_single_model) requires one independent 82.72 MB download. On Android, open Settings → Voices and samples → Thai. On Apple devices, open Voices → Thai. An explicit selection takes priority.
- Both voices look up Latin words in the dictionary first. For unknown names with one uppercase letter and 3–24 lowercase letters, Kat tries to generate sounds. Test cases include Suski, Zokski, Zhasmin and Soosky. Codes such as BKK and B12 and uncertain combinations retain letter and digit readings. The displayed and saved translation stays intact.
- Kat remaps three Thai tone labels once before MakHam synthesis. Apple and Android use the same model file. Both voices work offline after download.
- Following the [initial experiment](README.md), Kat now prepares phonemes on the phone. The following tests used no manual name annotations.

## iPhone 17 Pro

iOS 27.3, Kat Test 89. The same two synthetic Russian recordings went through TinyASR, VoxNexus 0.6B Q4_0 and each voice. Timing starts when Kat receives the completed recording and stops at the first audio buffer. It excludes pipeline preparation and speaker playback.

| Name and time in the translation | Wayu | MakHam |
| --- | ---: | ---: |
| Suski · 18:35 | 4.46 s | 3.05 s |
| Zhasmin · 18:05 | 2.10 s | 1.96 s |

Each recording ran once per voice. All four translations retained the expected name and time and produced non-silent 24 kHz audio without a speech error. This sample is too small to estimate typical latency. A regular Kat Test build without the test module was installed afterwards.

## Pixel 9 Pro

A separate test build synthesized “เช็คอินที่โรงแรม Suski เวลา 18:35 น.” with both real voice packages. Wayu generated 102,000 samples (4.25 s of audio) and MakHam generated 94,800 (3.95 s of audio) at 24 kHz. These durations measure speech length. In both recordings Suski sounded like a single word and the time was read as 18:35. This check started from Thai text and covered speech synthesis only.

The main app was updated in place from 0.6.0 (28). The test phone kept its development signature. The public APK kept the previous release signature. All 5,345 application files matched. After launch the app UID, first install time and checksums of all 1,140 package files were unchanged.

## Limits

Native Thai speakers did not rate pronunciation. Unfamiliar names can sound approximate, and recognition or translation errors can change a name before speech starts. MakHam weights are downloaded separately. The catalog pins the revision, size of 82,719,650 bytes and SHA-256 `b9faf2d859e4320e636ca369fb8f764bcc87e7bbec1270e132e405781ecf80b4`.
