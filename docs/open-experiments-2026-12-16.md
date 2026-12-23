# Pending Kat checks on 16 December 2026

**English** | [Русский](open-experiments-2026-12-16.ru.md)

## Android · TranslateGemma and Index

`IndexTranslateProbe.kt` can test an external GGUF with the Index and TranslateGemma templates. `IndexEngine.translatePrompt` runs the request. The test prints output and token counts. It does not evaluate translation accuracy. TranslateGemma is absent from the model picker.

Resume on Pixel with the same Russian and English phrases and pinned model versions. Measure cold start, repeat requests and peak memory in both directions. Blindly compare negations, times, amounts and addresses with the current translator. Keep model selection unchanged until a repeatable advantage is established.

## Mac · Reusing Index 9B on MLX

Start with `testE11ClosedAudioSelectedBackendsAndCombinedMemory` and `testE11ReadyTextOCRAndLifecycleAfterSpeech` in `MacMLXIntegrationTests.swift`. The [checkpoint](research/TRANSLATION_CHECKPOINT.md) and resume plan ([local evidence summary](publication/kat-1.6.0-2026-12-23.md)) describe the exact variants, measurements and limits.

Outputs matched across two series of 336 records each. Total time fell by about 5.4% versus the original B0 variant. Compared with the closer Bn variant, the spread is comparable to the effect. All variants shared a Spanish time error. The audio checks used four synthetic recordings.

Next, run a long session on Mac, monitor memory and return to text and images after recording. Check audible playback and an in-place upgrade. Repeat on iPhone separately. The current evidence is insufficient to enable another optimization by default.

## User-facing checks

- Invoke Kat on a Safari selection and replace text in an editable field. Safari handles full-page translation.
- Check first-time ChatGPT sign-in with iOS Lockdown Mode enabled. Preserve the existing test phone sign-in.
- Compare automatic model choices with real latency on phones with 4, 6 and 8 GB of memory. Check download cancellation, low storage and retrying on the same screen.
- See the [backlog](BACKLOG.md) for remaining product checks.
