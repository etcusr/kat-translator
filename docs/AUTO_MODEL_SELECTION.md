# Adaptive Auto model selection — accepted 2026-12-25

**English** | [Русский](AUTO_MODEL_SELECTION.ru.md)

**Scope:** Android, iOS/iPadOS, macOS Direct/Store, Windows ARM64/x64. Common product requirement, not a claim of implementation on every platform. Start with offline ASR on Android; extend to translation, OCR and TTS with task-specific references and metrics.

## Policy and UX

- Auto is the normal choice; users need not understand models or manually benchmark them. Show effective model/reason, and recommend missing packages with size and explicit download consent in Quick Setup and the relevant settings. Existing Auto users get the recommendation after updates. No silent large downloads, removal of installed models or overriding explicit manual selections. After verified installation Auto selects the best eligible route itself.
- Hardware admission: platform/ABI, compatible acceleration/runtime, total/free memory/storage, thermal and memory-saving state, verified package hashes and language/task support. Hardware specifications alone do not prove accuracy or speed. Measure actual production backends on identical inputs.
- Small licensed real speech with known references per language, plus critical controls (numbers, negation, names/time, silence/noise, short/long/streaming). Record corpus version, license and hashes. ASR measures normalized WER/CER, exact semantic controls, hallucinations/unknown or wrong-script results, load time/warm latency/RTF/tail latency, memory and reliability. Translation uses real article/dialogue examples plus meaning, names, numbers, negation, structure and completeness; OCR and TTS use their own validated references.
- First exclude incompatible, unsafe, semantically unreliable or insufficiently verified routes. Choose best measured quality/speed tradeoff among eligible models; quality and speed matter more than memory savings within safe resource/thermal limits. Prefer faster model for comparable quality. A single clip or synthetic-only sample cannot promote a model. Retain safe verified priors for untested languages/tasks/durations. A doubtful recognition result must not silently proceed to translation/speech; use a visible verified fallback or actionable warning.
- Automatic bounded cancellable local calibration in appropriate idle/setup periods after relevant changes, not while interactive work, thermal/resource pressure or other heavy inference is underway. An incomplete/failed run retains the previous valid profile. No personal recordings, microphone, history, private text, network or telemetry in calibration. Optional manual rerun in diagnostics, not required for normal Auto.
- Cache complete local results keyed by platform/ABI/device class, app/engine/catalog and model identity, corpus/policy version, language and task; invalidate relevant results when changed or manually rerun, account for current memory pressure. Don't repeat an expensive test on every launch. Diagnostics show candidates, scores, route/fallback and reason without private content.

## Rollout and acceptance

1. Android: extend existing Quick Setup/DeviceCheck and recognition policy, first validate actual EN/RU/UK fixtures and verified installed models, migration, cancellation and fallback. Published 0.7.3 is not assumed to implement this decision.
2. iOS/iPadOS and macOS: common policy/corpus/result schema; measure real CoreML/Metal/CPU routes on representative hardware. Preserve manual choices and Offline/Auto/Online consent.
3. Windows: native ARM64 and x64 with equivalent setup/diagnostics; guest/Prism timing is not physical x64 evidence.
4. Expand language/task/hardware coverage incrementally. Verify actual live/recorded/imported and two-way routing when supported; show untested cases distinctly and retain safe priors. Test low memory, thermal deferral, missing/corrupt models, cancellation/cache invalidation, preserved history/settings, first-run/update UX and unchanged manual mode. Each platform requires its own acceptance evidence.

Previous baseline: [24 December Auto route review](benchmarks/auto-route-review-2026-12-24.md). That historical decision retained verified defaults; this new decision applies after validation, not untested replacement.
