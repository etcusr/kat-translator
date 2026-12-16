# Android 0.5.1 · Travelling in Vietnam with VoxNexus

**English** | [Русский](README.ru.md)

16 December 2026 · Pixel 9 Pro · Offline · [Installation](../../android/INSTALL.md)

43 of 50 typed messages were usable, up from 28. Of those, 25 were accurate and 18 preserved the core meaning with a caveat. Both turns were usable in 18 of 25 exchanges, up from 10. These changes apply specifically to Russian and Vietnamese on VoxNexus MT 0.6B Q4_0.

Kat restores likely question boundaries after speech recognition, formats supported times and weights, applies a travel glossary and checks amounts and currencies. On a mismatch Kat asks the user to double-check the original and skips automatic playback. The play button remains available. History keeps the original wording. This applies to typed text, speech, and recognized blocks in a still image.

## Comparison with 0.5.0 (24)

Each row covers 25 messages. Each arrow runs from the previous result to the updated result. Times are medians in seconds. Voice totals include recognition and translation.

| Input | Pair | Usable | Accurate subset | Major error | ASR | To translation |
|---|---|---:|---:|---:|---:|---:|
| Text | RU → VI | 15 → 22 | 11 → 15 | 10 → 3 | — | 1.94 → 1.66 |
| Text | VI → RU | 13 → 21 | 4 → 10 | 12 → 4 | — | 2.07 → 2.75 |
| TinyASR | RU → VI | 12 → 18 | 6 → 11 | 13 → 7 | 0.36 → 0.38 | 1.58 → 2.00 |
| TinyASR | VI → RU | 9 → 21 | 2 → 9 | 16 → 4 | 0.82 → 0.82 | 1.98 → 3.71 |
| Whisper Turbo Q8 | RU → VI | 16 → 21 | 10 → 14 | 9 → 4 | 25.29 → 25.08 | 28.48 → 28.49 |
| Whisper Turbo Q8 | VI → RU | 10 → 20 | 3 → 9 | 15 → 5 | 16.53 → 26.24 | 18.02 → 30.01 |
| GigaAM v3 | RU → VI | 9 → 18 | 6 → 15 | 16 → 7 | 0.51 → 0.50 | 2.01 → 1.98 |

For each of 50 typed messages the two variants ran on a warm engine in alternating order. All 50 control answers matched the previous translations. Automatic direction returned the same results as a fixed direction on all 50 inputs. The rules took a median of 1.29 ms. The combined median went from 2.00 to 1.77 s, with less than 1% change in the mean. These data do not establish a sustained speedup.

In separate app runs with automatic direction, median times increased from 1.16 to 2.82 s for RU → VI and from 1.19 to 3.13 s for VI → RU. Each speech run used the same synthetic inputs from a set of 50 recordings lasting 4.44–7.86 seconds, with a fixed source language. Files went directly into recognition. Times exclude recognizer loading, microphone capture and spoken playback. Separate runs are sensitive to heat and device load.

Whisper ran at thermal status 0 before the update and at [status 1](https://developer.android.com/reference/android/os/PowerManager#THERMAL_STATUS_LIGHT) with light throttling afterwards. All 125 transcripts matched. TinyASR ran at status 0 in both series. These changes in wall time cannot be attributed solely to the new rules.

An alternating replay of both variants on the same 50 TinyASR transcripts, without running recognition again, measured 1.87 → 1.67 s median translation time. RU → VI moved from 1.68 to 1.53 s and VI → RU from 2.18 to 2.42 s. The overall mean rose from 2.31 to 2.44 s. The rules took a median of 1.75 ms.

## Interpretation and limits

The original 25 exchanges informed rule development. This is a regression test on familiar examples. Grading was semantic, with no independent blind review. Accurate translations preserve meaning, roles and conditions. Usable results also include translations with minor issues. A wrong destination, amount, time or lost condition is a major error. Identical control answers kept their earlier grades.

On 12 additional exchanges held out from tuning, the 24 text inputs yielded 12 → 17 usable, 8 → 12 accurate and 12 → 7 with major errors. This is a small second set covering similar topics.

The hotel pickup is now 04:45 instead of 05:15. Six lạng of mango became 600 grams instead of six pounds. Return tickets, bills and change can still be mistranslated. The check flagged two of the original 50 typed messages. It cannot catch every mistake. Confirm important details with the other speaker.

Whisper transcribed two times in a flight schedule with periods, 7.20 and 4.45. The translated times were correct but the colons triggered an unnecessary warning. Automatic reading remains off on such mismatches. In the signed APK emulator test the missing currency in the late checkout fee triggered a warning. A subsequent 04:45 pickup cleared it.

## Whisper large-v3-turbo Q8_0

On the Pixel, Kat runs on the CPU with four threads and i8mm. On one 6.34 s clip the encoder took 15.34 of 16.42 s. The default [window spans 30 s](https://github.com/openai/whisper/blob/main/whisper/audio.py#L12-L17). With Flash Attention, [whisper.cpp 1.9.4](https://github.com/ggml-org/whisper.cpp/blob/v1.9.4/src/whisper.cpp) rounds the buffer length up to a multiple of 256. A 448-position trial produced repetitions and omissions. Release 0.5.1 keeps the existing Whisper settings.

On 14 short clips the 512-position trial took a median of 9.65 s. Words matched full-window output in 6 of 14 cases after case and punctuation normalization. This was an isolated experiment. Longer speech, noise and real speakers still need testing.

On those 14 clips, normalized omissions, insertions and substitutions rose from 11 to 121 over 240 reference words. Seven transcripts repeated all or part of a phrase present only once in the audio.

With timestamps off and the same 512-position window, median time was 8.86 s. Repetitions affected three recordings, including two long loops. Insertions contributed to a total of 181 errors across 240 reference words. Re-enabling timestamps reproduced the earlier repetitions on two controls. The short window remains unreliable.

Two instrumented runs of one Vietnamese phrase with the standard window and four threads took 17.11 and 19.62 s. Encoding took 15.91 and 18.47 s. Its 32 attention operations took 6.74 and 8.34 s. Large Q8 matrix operations across the model took 5.30 and 7.29 s. All 200 such operations used CPU_REPACK weights. Restricting every graph to cores 4–7 increased latency to 57.15 s. Work samples in that trial landed on cores 4–6. Times include affinity and synchronization overhead.

A separate full-window test compared the standard four threads, three encoder threads on cores 4–6, and three unrestricted encoder threads, in that order below. Decoding always used four threads. Vietnamese took 29.50 / 15.96 / 29.46 s and Russian took 26.33 / 21.53 / 22.00 s. Transcripts matched the original full-window result in 6 of 6 runs. One measurement per setting and language is insufficient to change release defaults.
