# Windows model transfers, recognition and quick setup · 2026-12-29

**English** | [Русский](README.ru.md)

Windows Direct Preview 0.1.3 (50). Source revision `429de820` compared with `d51c8bcb`. Both were built in Release configuration in the same Windows 11 ARM64 virtual machine.

## What changed

- VoxNexus and Index reuse successful translations of identical independent paragraphs within one request. Ordinal comparison keeps case, numbers and punctuation distinct. Paragraph separators are restored from the input. The table covers at most 256 source strings of up to 4,096 UTF-16 units each and retains at most 65,536 units of translated text. It never survives a request.
- A standard model import reads the source while hashing and writing, then independently verifies the staged file. That takes two full reads instead of three. A fresh NeMo import drops from five reads per file to two and verifies the staged directory before the swap. Unexpected or read-only files in the old directory prevent replacement.
- For interrupted response bodies after partial progress, downloads allow two recovery requests during a session. A strong ETag enables If-Range. A 200 response restarts the temporary file. Incorrect ranges, changed validators, excess data or a digest mismatch fail the operation. Pausing after the final byte still delays replacement. Cancellation deletes the temporary file.
- The WAV parser validates chunk boundaries, frame alignment, declared rate and duration. Mono PCM16 at 16 kHz, including matching extensible PCM, converts in 8 KiB blocks. Nonfinite IEEE samples fail before conversion. Other supported formats keep the Windows decoder.
- Optional Russian date repair skips ambiguous identifiers, additional digits and invalid dates. In a failed optional pass the initial transcript remains available. Cancellation takes precedence. The option remains off by default.
- In editable setup, the two selectors show the first pair. Adding another target has its own picker. Returning from a model page restores edits and scroll position, then invalidates stale verification. Two-way voice setup checks support for both outputs.

## Verification

The ARM64 suite completed 30 of 30 commands. The x64 suite completed 29 of 29 under emulation. Both passed the separate WPF suite. It exercised the first target, add, promote, swap, remove, six scroll offsets at 380 × 310, a consent label at 22 device-independent units and recovery of the draft after navigation. The wide case used 740 units.

| ARM64 workload | Previous | Current |
| --- | ---: | ---: |
| Six identical paragraphs translated EN to RU with VoxNexus | 782.75 ms | 128.74 ms |
| Import and verify 32 MiB | 85.27 ms | 64.15 ms |

The translation measurement uses three warm runs of one synthetic sentence repeated six times. The import measurement uses five runs after a warm-up, with identical pseudo-random bytes and a warm filesystem cache. Both rows report medians. These timings do not predict performance on unique text, large cold files or other hardware. Six related phrases were compared with separate translations, including different amounts and punctuation. The reverse translation and final drafts matched.

Both architectures passed 24 language-detection and nine literal-data checks. The two-minute PCM conversion allocated 7,680,024 managed bytes in the inner reader including 7,680,000 bytes for the result. The tests covered 12 damaged inputs, six exact conversions and cancellation. The optional date repair suite covers 15 exclusions, ten evidence cases, three optional failures and two late cancellations.

On ARM64 the synthetic English WAV returned the expected transcript through Whisper Q8 and the same Russian translation as the reference text through VoxNexus. The Windows decoder also passed stereo WAV, M4A and MP3. HTTP failure cases used a test handler. No microphone, physical x64 PC, live publisher interruption, Index9B inference or corpus-wide accuracy comparison was part of this run.

## Release checks for 0.1.3 (50)

The Direct tool passed 36 assertions. For each architecture an isolated profile was used to install public 0.1.2 (49), launch Kat, update via the Inno Setup wizard and open Settings again. All 453 files in each installation matched the corresponding inventory. Test preferences, history and the model marker file survived. The original profile was restored. Only four application files changed per architecture relative to build 49. The installers have no Authenticode signature.

## Reproduction

Use the [Windows build instructions](../../../apps/windows/README.md) with the matching native libraries. Run the following focused tests from the respective publish directories. Supply the verified model paths and the exact synthetic audio fixture alongside its conversion samples. Build the UI harness with `KatIsolatedPackageFixture=true`.

```powershell
.\Kat.Smoke.exe --setup-policy
.\Kat.Smoke.exe --model-import
.\Kat.Smoke.exe --model-import-timing
.\Kat.Smoke.exe --download-self-test
.\Kat.Smoke.exe --model-management
.\Kat.Smoke.exe --audio-import
.\Kat.Smoke.exe --recording-policy-test
.\Kat.Smoke.exe --lid-quality
.\Kat.Smoke.exe --repeated-paragraphs $vox
.\Kat.Smoke.exe $vox $whisper $voiceWav
.\Kat.UiSmoke.exe
```

## Publication on 29 December 2026

The [GitHub release](https://github.com/etcusr/kat-translator/releases/tag/windows-preview-v0.1.3-50) points to the [source and documentation revision](https://github.com/etcusr/kat-translator/commit/152079c9b9505dc6c75921ece858333f198f0b1c). The [update feeds](https://github.com/etcusr/kat-translator/commit/20554dab921697147dd207598d46d44ebfae24d8) were deployed by [GitHub Pages](https://github.com/etcusr/kat-translator/actions/runs/52510202876). Both 0.1.3 (50) links were verified on the [Kat website](https://etcusr.github.io/kat-translator/?language=en#download).

All six public assets were downloaded and checked against their SHA-256 digests. Windows verified both signatures and accepted the update from 49 while excluding the current build. Both deployed JSON files matched the locally tested bytes and their signatures were independently verified with the public key from build 49. The in-app download was not repeated against the live channel after publication.

| Installer | Bytes | Installer SHA-256 | Update feed |
| --- | ---: | --- | --- |
| [ARM64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.3-50/kat-translator-0.1.3-50-arm64-setup.exe) | 74988720 | `38c9f81c8adaea880065c9fd65e7b7020ebdcd951ead54896be931fcd2132764` | [windows-preview-arm64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-arm64.json) |
| [x64](https://github.com/etcusr/kat-translator/releases/download/windows-preview-v0.1.3-50/kat-translator-0.1.3-50-x64-setup.exe) | 79212885 | `62620101036608e481dd2baba85e81d97aefa1481bf8c5a19c07ec51d1b652ca` | [windows-preview-x64.json](https://etcusr.github.io/kat-translator/updates/windows-preview-x64.json) |
