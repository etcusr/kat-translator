**English** | [Русский](README.ru.md)

# Thai voices and foreign hotel names on iPhone, 2026-12-20

[Wayu and MakHam integration checks on iPhone and Pixel](integration.md)

A listening and synthesis experiment on iPhone 17 Pro, iOS 27.3, Kat Test 1.5.0 (89). No shipping voice, download, or routing changes.

## Listening results

- Wayu and both MakHam models with their usual text processing spelled the Latin hotel names in a three-name test. Changing the voice alone did not solve this.
- For Wayu, a small rule set converted preselected romanized names to sounds for speech only. This produced recognizable whole names in the sample and retained the check-in time. Thai spelling alone sometimes introduced an extra syllable.
- Full MakHam was a promising female alternative with manually specified pronunciation. Paradee was much faster and sounded clearer with Thai spellings than with the same phonetic hints. Some names still sounded distorted. The system voice Kanya read names together but mispronounced a Latin example.
- These are subjective observations from saved audio. No native-speaker panel or general accuracy score. The prototype assumes the names have already been located. It is not a general name detector.

## Time to generate the full clip

The same Thai sentence included a stay of 20 or 30 days, a hotel name in Thai script, and check-in at 18:35. All times in seconds. Sizes refer to model and voice data in decimal MB, excluding supporting software.

| Voice | MB | Synthesis runs | Audio length |
| --- | ---: | --- | ---: |
| Wayu | 331.72 | 2.803 | 9.50 |
| MakHam female INT8 | 82.72 | 2.366, 2.578, 2.587 | 7.78 |
| Paradee Thai INT8 | 8.46 | 0.109, 0.120, 0.113 | 7.90 |
| Kanya | iOS | 0.131, 0.132, 0.133 | 13.37 |

For the three independent models, the Mac prepared phonetic inputs and voice data. The iPhone ran synthesis with loaded models. For Kanya the clock includes iOS text processing through the final output buffer after warm-up. The first short Kanya request took 1.15 s. An incomplete early capture was excluded and the series was repeated with completion checks. No microphone, translation, model load, or speaker startup in these measurements.

Wayu with the experimental rule set took 2.773, 2.907 and 2.922 s for 9.28 s of audio. Next, check on-device text processing, unfamiliar names, room codes, abbreviations, and names mixed with numbers. Keep the written translation intact.

## Reference versions

[MakHam & Paradee](https://huggingface.co/pythainlp/MakHamTTS/tree/cd812941e8848bffe0dcc9182720ba7cc8ddd13e) · [FastThaiG2P](https://github.com/awslabs/FastThaiG2P/tree/c41fa9006869dd3f7b8fc861de16388e89d8ad0c) · [AVSpeechSynthesizer](https://developer.apple.com/documentation/avfaudio/avspeechsynthesizer)

The MakHamTTS folders were `fastthaig2p_single_model` and `paradee_thai`. No models or recordings are attached to this report.
