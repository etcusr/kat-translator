# Windows · Model choice, long recordings and Alt+1 · 29 December 2026

**English** · [Русский](README.ru.md)

Baseline `d160f4a3` includes the [previous fixes](../windows-quality-2026-12-29/README.md). These changes apply to the development build after 0.1.2 (49).

## Text and windows

With automatic source selection, both windows identify the language before recommending a local package. Finnish to English requires Index. Auto access routes that pair locally after confident detection. Matching languages return the validated input without loading a model. An uncertain source remains eligible for approved online translation. Explicit Online keeps server-side identification. Server refusals and invalid responses retain the existing checks.

Detection still requires a top probability of at least 0.6 and a margin of at least 0.15 over the second candidate. The sample covers up to 4,000 characters. Mixed-language text may be misidentified.

On an 8 GiB machine, setup omits Index. The minimum of 11.5 GiB applies to total usable RAM reported by Windows. Free memory, available commit and benchmark qualification are still checked before loading. Each check reads each backend profile once.

Alt+1 keeps the expanded original above the bottom of the work area. Esc cancels an active translation and keeps the draft. A separate press while idle closes the window. Holding a key in either window should not resubmit a translation or close a recovered draft.

## Audio and memory

| Check | Measurement |
| --- | --- |
| Capture | 180,000 packets of 160 samples each through the warmed queue, 115,200,000 bytes of input in total |
| Recognition | 21 input lengths and formats for NeMo and TinyASR, including both sides of the 30-second compact English threshold |
| History | Optional WAV storage in blocks of up to 64 KiB. Check playback equivalence, checksum, failure in the last block and disabled retention |
| Calibration | Edit distance for 1,000 vs 5,000 words, with two rows of 1,001 integers |

Allocation counters apply to one thread and a specific operation. The accelerated queue check does not measure peak process memory. The original recording stays in memory and native capture still copies it on Stop. Physical microphone and speaker paths were not tested.

## Whisper thread choice

The baseline ran on Windows 11 ARM64 in UTM. Four processes in the order 1, 2, 2, 1 threads each decoded twice after loading. The `06-ru-standard.wav` fixture contains 41,759 samples at 16 kHz. Process-local `DOTNET_PROCESSOR_COUNT` values of 3 and 4 selected the thread count without limiting the physical cores.

| Threads | First pass, ms | Second pass, ms |
| --- | ---: | ---: |
| 1 | 52,452 | 78,421 |
| 2 | 102,098 | 100,060 |
| 2 | 52,231 | 35,925 |
| 1 | 49,455 | 47,059 |

All eight transcripts were byte-identical. Concurrent jobs caused substantial variation in host load. There was no consistent speedup, so the thread policy is unchanged. Kat now releases a newly opened native context if the load was cancelled during the open call.

## Results after the changes

SHA-256 matched for all 23 changed C# and XAML files. ARM64 and x64 Release builds ran sequentially on Windows 11 ARM64 with matching native libraries. x64 ran under emulation. Each architecture passed the same 22 `Kat.Smoke` checks and the isolated `Kat.UiSmoke` run. CS0162 warnings remain in branches disabled by build constants. The initial WPF test with real detection exposed a missing dispatcher context in the harness without `App.Run`. Both runs passed after restoring that context.

- Language detection passed 24/24. VoxNexus preserved the sample links, numbers and addresses in 8/8 cases. The Alt+1 test used real language detection, a simulated online response and a captured setup request. Finnish selected Index, English passed through unchanged, and Russian used the simulated service once. No live account was used.
- Both architectures recorded 0 allocated bytes on the warmed test thread for 180,000 packet transfers and separately for preparing and writing 7,699,200 bytes of TinyASR input to a null stream. The latter used to allocate two arrays of 7,699,200 bytes each before object headers. The measurement excludes real pipe internals. Calibration used 8,064 bytes. Encoding and hashing a 60-second WAV to a null stream allocated 65,944 bytes for 1,920,044 bytes of output.
- ARM64 also passed `--worker-pcm-native` and `--auto-asr-route`. TinyASR and the corresponding specialists produced zero word errors on the English and Russian fixtures. Results repeated after cancellation. The isolated `--live-voice-native` test produced a translated preview before Stop with Silero → TinyASR → VoxNexus (64 seconds, 16 parts) and Silero → Whisper → VoxNexus (6 seconds, 2 parts). Input came from WAV fixtures.
- Ten speech boundary checks cover Chinese and Japanese spacing, repetition after a pause, groups of numbers, Latin text, Russian and Korean.

## Recognition comparison on ARM64

The same 13 recordings from `parakeet-ab-full.json` were checked against their PCM hashes. This small regression subset includes negative sentences. We compared the baseline against the changes and repeated in reverse order. Both comparisons matched all 26 transcript pairs, two per recording. The table shows summed recognition time for 13 clips per run, including initial loading. The faster build changed with run order, so the results do not establish an inference speedup.

| Models | Baseline, ms | Updated, ms | Updated, ms | Baseline, ms |
| --- | ---: | ---: | ---: | ---: |
| Parakeet EN and GigaAM RU | 10,539 | 9,974 | 10,045 | 9,952 |
| TinyASR | 3,521 | 3,366 | 3,475 | 3,377 |

On 7 English clips, Parakeet had 4 word edits out of 143 words and TinyASR had 10. On 6 Russian clips, GigaAM had 8 edits out of 163 and TinyASR had 3. Default priorities are unchanged given the [broader test and noisy speech results](../windows-quality-2026-12-29/README.md).

## Reproduction

Use matching native libraries, verified installed models, the WAV fixture directory and the directory containing the manifest and PCM files. Build `Kat.UiSmoke` with `-p:KatIsolatedPackageFixture=true` and check for `QUICK_ROUTE_PASS remote=1 setup=1`, `QUICK_KEYS_PASS`, `CLOSE_PASS`, `HISTORY_WAV_PASS` and `UI_PASS`.

```powershell
.\Kat.Smoke.exe --translation-model-routing
.\Kat.Smoke.exe --recording-policy-test
.\Kat.Smoke.exe --adaptive-asr-policy
.\Kat.Smoke.exe --speech-overlap
.\Kat.Smoke.exe --worker-pcm
.\Kat.Smoke.exe --worker-pcm-native $fixtures
.\Kat.Smoke.exe --recording-vad-test "$fixtures\06-ru-standard.wav"
.\Kat.Smoke.exe --whisper-timing $whisper "$fixtures\06-ru-standard.wav"
.\Kat.Smoke.exe --auto-asr-specialists $corpus
.\Kat.Smoke.exe --auto-asr-tiny-qualification $corpus
```
