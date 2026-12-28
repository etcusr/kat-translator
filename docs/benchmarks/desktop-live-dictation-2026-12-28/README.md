# Live microphone translation on Mac and Windows

**English** · [Русский](README.ru.md)

Source changes dated 28 December 2026. macOS Direct 1.6.4 (139) and Windows Preview 0.1.1 (48) predate this change.

## How to use it

Click the microphone in the main or quick window. To open quick input with no text selected, the default shortcuts are ⌥1 on Mac and Alt+1 on Windows. Local mode adds to the transcript and translation as phrases become available. Click Stop to finish the last phrase and get the complete text. Short utterances may appear in one piece after Stop.

On Mac, enable “Translate during recording” and turn off memory saving. Optional verification runs recognition over the entire recording again. New Mac profiles leave this second pass off. Kat keeps your explicit preference. Thermal pressure may postpone processing until Stop.

Automatic copying in the quick window and playback wait for the final translation. Cancelling leaves drafts out of history. Online translation still sends the recognized text only after Stop, with user consent. Audio stays on the device.

## Phrase boundaries

- **macOS.** Kat processes one section at a time. It looks for a pause after 6 seconds for TinyASR or 12 seconds for Whisper. For uninterrupted speech it looks for a quiet spot around 12–18 seconds into a 20-second window. Stop resumes from the end of the last completed section. In two-way mode the first recognized phrase sets the direction for the recording.
- **Windows.** Kat reuses the recorder’s Silero frames. It prefers about half a second of quiet after 3 seconds and accepts a shorter pause after 12 seconds. Continuous speech is split at 16 seconds with a 512 ms overlap. Matching words are removed before translation. If two sections are already queued, Kat remembers the remaining offsets and reads them from the original recording after Stop.

Words can repeat or be misheard at a boundary. Duration and silence settings still apply. Imported audio keeps its separate processing path.

## Checks

Tests used synthetic Russian speech and local models. They did not use physical microphones or private recordings.

| Check | Result |
| --- | --- |
| M1 Max, quick mode, Whisper F16 and VoxNexus, 77 s in real time | First translation at 16.64 s. Five of six sections ready before Stop, 0.53 s to finish. All 15 markers in order in both texts. |
| Mac, 600 s of accelerated input through Silero and VoxNexus | TinyASR in quick mode produced 87 updates before Stop and 89 sections overall. Whisper in the main mode produced 40 updates and 46 sections. All 205 markers were present in both runs. |
| Mac automated tests | 581 core tests passed, 3 skipped for optional voice packages and private audio. All 7 selected app-hosted tests passed. Coverage included cancellation, a single final copy, tail handling and window isolation. |
| Windows 11 ARM64, Silero and VoxNexus | TinyASR processed 64 s in 16 sections. Whisper processed 6 s in 2 sections. The first translation arrived before the final phrase. Checked both WPF windows, restoring the prior text on cancel and draining the queue. |

Separate Mac checks covered automatic direction and restarting after cancellation. Forcing the speech end to include trailing silence could make Whisper add an extra phrase. Using the actual Silero speech end avoided this in the replay.

Windows builds succeeded for ARM64 and x64. Runtime checks ran on ARM64. They included Kat.Smoke `--live-voice-test` and `--live-voice-native` with isolated model storage. Native x64 execution and live tests with real Index 9B and NeMo models were outside this run.
