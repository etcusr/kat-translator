# Windows interaction and voice checks · 29 December 2026

**English** · [Русский](README.ru.md)

Development work after Windows Direct Preview 0.1.2 (49). The reference source is `ff440e71`. The public installer and update feeds are unchanged.

## What changed

- Alt+1 can show the full language popup even when the owner is only 235 device-independent units tall. Type a code such as `ru` or narrow the list to one match and press Enter. The editor shows the configured submit shortcut. An unavailable voice has a disabled speaker with a tooltip.
- A setup request from Quick Input keeps its own language pair, including Auto → English. It omits controls that Done could not apply. If Index needs a benchmark, setup stays open. The language and model preferences for the main workspace remain separate from this request.
- While typing or streaming, the main window updates counts immediately. It recalculates layout and voice availability when the content changes between empty, blank and usable states. Switching modes stops the old audio.
- VoxNexus and Index keep digit groups together, preserve paragraph separators and add spacing when joining translated CJK sentences in English or Russian. Index counts the fixed prompt once per request and prepares text outside the UI thread.
- Online drafts follow the input line spacing. The client counts the new UTF-8 bytes once per delta and decodes each complete event line from a buffer. The final validated response remains authoritative.
- Speech Auto can compare the remaining measured candidates when the calibrated winner no longer fits. Manual choices and the existing minimum requirements are unchanged. Without a saved calibration the client skips the model metadata scan. Short recordings honor cancellation after decoding. The live recognizer skips complete 16-second spans without a speech detection.
- Local playback can prepare one more phrase while the current one plays. Stopping or losing the playback device also cancels pending synthesis. PCM reads now use at most 64 KiB of transfer space in addition to the output samples.

## Evidence and limits

Windows 11 ARM64 in UTM, .NET SDK 10.0.405, Release builds. The host had substantial competing work. Timings are observations from this guest. Use allocation counts and functional outcomes for comparisons. x64 ran under emulation.

Both ARM64 and x64 passed all 15 checks below and the separate WPF checks for the main and Alt+1 windows. On both architectures we also verified offline English to Russian streaming with VoxNexus, cancellation, reuse, and language detection on seven articles and five ambiguous or nonlinguistic samples. The allocation counts refer to cumulative managed allocations on the measured thread. They do not measure peak RAM or network latency.

| Check | Reference | Updated |
| --- | --- | --- |
| 440 × 235 language picker, 151 entries | 151 rows created, 0 visible | 9 created, 7 visible |
| UI thread allocations, open and seven filter edits, five warm cycles | 57–93 MB per cycle | 6–7 MB per cycle |
| 2,048 online text fragments, ARM64 | 36,104,912 bytes, 118.1 ms, line mismatch | 2,218,648 bytes, 24.4 ms, correct lines |
| Supertonic, delay between phrase callbacks, ARM64 | 1,038.7 and 768.1 ms sequential | 0.0 and 0.2 ms with overlap |
| Same playback probe under x64 emulation | 2,828.7 and 4,026.2 ms sequential | 636.0 and 2,245.5 ms with overlap |

The speech probe uses a warm model and an in-memory sink that waits for the duration of the first phrase. It alternates sequential and overlapping preparation in ABBA order. No microphone or speakers were used. The picker search timings varied with host contention. There is no consistent wall-clock speedup claim for search.

The original recording tests reproduced a phantom recognition request and an accepted result after cancellation. Both cases passed after the fixes. Synthetic Russian WAV replay through Silero → TinyASR → VoxNexus yielded 16 segments in 64 seconds of input. Whisper yielded two in six seconds. Both produced a preview before Stop and kept the tail. The first replay attempt used a legacy test worker missing the VAD command. The rerun used the existing VAD-capable worker. Supertonic produced all 12 parts of three English samples, verified by local transcription.

The ARM64 VoxNexus run checked English to Russian streaming, cancellation, reuse and local decoding of WAV, M4A and MP3. Index 9B produced byte-identical results to the three saved article outputs (two Chinese to Russian and one Spanish to English). Cancellation and subsequent reuse passed. Index measured 0.81 tokens/s under load, below the existing 6 tokens/s admission threshold. The test loaded the model directly and did not update the performance profile. These checks do not establish an overall translation-quality gain.

## Reproduction

Use the [Windows build instructions](../../../apps/windows/README.md) with the matching native libraries. In the published Kat.Smoke directory run each option separately on ARM64 and x64. The online tests use synthetic responses and a loopback callback. They require no account or external requests.

```powershell
$checks = @(
    'translation-model-routing', 'setup-policy', 'index-route-self-test',
    'live-voice-test', 'recording-policy-test', 'adaptive-asr-policy',
    'auto-asr-policy', 'voice-translation-access', 'plan-self-test',
    'image-online-policy', 'image-overlay-policy', 'overlay-palette',
    'ocr-reading-order', 'speech-pipeline', 'stream-fragments'
)
foreach ($check in $checks) {
    & .\Kat.Smoke.exe "--$check"
    if ($LASTEXITCODE) { throw $check }
}
```

For both windows, run the following from the repository root in an interactive Windows session.

```powershell
dotnet run --project apps/windows/Kat.UiSmoke -c Release -p:KatIsolatedPackageFixture=true
```
