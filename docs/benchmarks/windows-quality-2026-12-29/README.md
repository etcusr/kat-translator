# Windows translation and recognition checks · 29 December 2026

**English** · [Русский](README.ru.md)

The reference revision `1318c649` includes the [first round of fixes](../windows-interaction-2026-12-29/README.md). These changes are for development builds after Windows Direct Preview 0.1.2 (49).

## Text and direction

Six test sentences cover Russian, English, German, French, Spanish and Chinese. Each was tested on its own and after 4,100 spaces, a long sequence of timestamps or repeated links. The reference identified 7 of 24 correctly, returned no language for 16 and classified one Chinese example as English. The update identified all 24 correctly. The existing seven articles and five short ambiguous samples also passed.

The detector skips leading fields without letters and standalone web links before applying the sample length limit. Translation still receives the full original. The fastText model, 0.60 confidence threshold and 0.15 minimum margin are unchanged. This tests cluttered inputs and does not establish accuracy on arbitrary text.

VoxNexus and Index preserve whitespace around paragraphs. Long chunk boundaries account for initials, titles, punctuation clusters and Chinese commas. Extremely long unbroken spans without a safe boundary can still require manual splitting. Index reuses two 64 KiB buffers within each request.

Online drafts and final translations restore indentation and blank lines. Checks cover ordinary and Unicode line breaks, a 257-line response, the start of a new block and rejection of incomplete results. The server responses were synthetic.

## Recognition

Only adjacent segments can share audio after a forced split. A repetition after a pause or an empty result survives. For instance, `−5` and `5`, `1.2` and `12`, `A-12` and `A12` are now distinct. When a recording exceeds two minutes, the last chunk retains at least three seconds of fresh audio. Live capture respects pauses after the 16-second boundary, including a stop within an audio frame.

The ARM64 comparison uses the same 73 clips for each model. Errors count word insertions, deletions and substitutions after NFKC normalization, lowercasing and splitting into alphanumeric runs. Different spoken and digit forms of the same number also affect the score.

| Condition | Clips | TinyASR | GigaAM v3 int8 |
| --- | ---: | ---: | ---: |
| Russian read speech, FLEURS | 40 | 58/838 (6.92%) | 64/838 (7.64%) |
| Long clips with and without added pauses | 2 | 6/176 | 8/176 |
| Standard, quiet, very quiet and +10 dB mixed speech | 16 | 0/40 | 0/40 |
| Mixed speech at 0 dB | 4 | 4/10 | 3/10 |
| Noise probes and silence without speech | 11 | 0 false positives | 0 false positives |

At 0 dB TinyASR returned one empty result and the count of “не” or “нет” differed on one example. GigaAM had neither issue in this test. Counting words does not establish semantic accuracy or negation placement. Without calibration the Russian prior still prefers GigaAM when installed and admitted by memory checks. One corpus cannot predict performance on every microphone.

## Application checks

Both windows clear stale results on input edits. Returning to text mode restores the translation, selected pair and actual direction. Alt+1 respects separate text and voice modes. A failed selection translation exposes the editor and retry action.

Local translation leaves standalone paragraphs of numbers and symbols, emoji, simple email addresses or ordinary HTTP(S) links out of generation. All eight VoxNexus examples matched character for character. Previously the model localized one decimal point to a comma. This tests formatting fidelity, as the numeric value had not changed. Inline expressions still go to the model in context.

A separate VoxNexus English-to-Russian check verified cancellation and reuse. Silero, TinyASR and VoxNexus processed 16 segments of a 64-second synthetic Russian recording, returned a translation before Stop and preserved the final phrase. In the first run, limiting the process to three logical processors made Whisper use one decoding thread and the preview exceeded the 60-second timeout. The normal thread configuration passed on a six-second, two-segment recording. Delays remain possible on slow or heavily loaded computers.

The same 13 control recordings emphasize negation. These small samples complement the broader check. The Russian examples are a subset of the 40 FLEURS clips.

| Language and clips | TinyASR | Whisper Q8 | Specialist |
| --- | ---: | ---: | --- |
| Russian, 6 | 3/163 | 2/163 | GigaAM v3 int8, 8/163 |
| English, 7 | 10/143 | 5/143 | Parakeet v2 int8, 4/143 |

On three article excerpts (two Chinese to Russian, one Spanish to English) Index 9B matched the reference outputs byte for byte. Additional checks covered indentation and a standalone number across paragraphs, cancellation and reuse. A sequential ARM64 probe measured 8.39 tokens/s excluding model load. Host contention affects this value. The 6 tokens/s threshold and user profile were unchanged. Three matching excerpts do not establish an overall semantic quality improvement.

## Environment and reproduction

Windows 11 ARM64 in UTM, .NET SDK 10.0.405. Release ARM64 and x64 passed the 20 checks below and separate WPF checks for the main and quick windows. x64 ran under emulation. Concurrent builds ran on the host. After a QEMU crash, checks were repeated sequentially with limited thread counts. SHA-256 hashes of the three restored x64 runtime packages matched the existing copies. No microphone, speakers, live translation account or physical x64 PC were used.

Build the [Windows projects](../../../apps/windows/README.md) with matching libraries. For mode switching place KatWhisperRuntime.dll, KatOCRRuntime.dll, KatLanguageRuntime.dll and lid.176.ftz next to the isolated Kat.UiSmoke build. In the Kat.Smoke publish directory set `$articles` and `$vox` to the test article directory and the verified VoxNexus model. For the speech comparison set `$corpus` to the directory containing parakeet-ab-full.json and the PCM files. The comparison uses installed, verified models. Run corpus commands separately on ARM64.

```powershell
$checks = @(
    'translation-model-routing', 'setup-policy', 'index-route-self-test',
    'live-voice-test', 'recording-policy-test', 'adaptive-asr-policy',
    'auto-asr-policy', 'voice-translation-access', 'plan-self-test',
    'image-online-policy', 'image-overlay-policy', 'overlay-palette',
    'ocr-reading-order', 'speech-pipeline', 'stream-fragments',
    'speech-overlap', 'lid-quality'
)
foreach ($check in $checks) {
    & .\Kat.Smoke.exe "--$check"
    if ($LASTEXITCODE) { throw $check }
}
.\Kat.Smoke.exe --detect-only $articles
.\Kat.Smoke.exe $vox
.\Kat.Smoke.exe --literal-text $vox
```

```powershell
.\Kat.Smoke.exe --asr-compare-ru $corpus
.\Kat.Smoke.exe --auto-asr-specialists $corpus
.\Kat.Smoke.exe --auto-asr-tiny-qualification $corpus
.\Kat.Smoke.exe --auto-asr-whisper $corpus
```
