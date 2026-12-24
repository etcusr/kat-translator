# Whisper.cpp v1.9.6 — Apple evaluation (2026-12-24)

**Decision: retain v1.9.4 on Apple.** Candidate loses more repeated utterances in the long-file synthetic stress test. The valuable cancellation/timestamp fixes can be reviewed as isolated follow-up backports, not rolled into a dependency update now. No production pin, model, route, shared GGML, iOS build or installed app changed.

Baseline: v1.9.4 `927cfce34f31707e17f2bff35c349632fb9e2c3a`.
Candidate: v1.9.6 `96ec4d9823e9d0211944172da35f9f29134af990` ([release](https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.6)).
The existing first-window reuse patch applied with all exact anchors unchanged. Both engines have Flash Attention enabled by default and use the exact same F16 large-v3-turbo model (SHA-256 `1fc70f774d38eb169993ac391eea357ef47c88757ef72ee5943879b7e8e2bc69`, 1,624,555,275 bytes). This is **large-v3-turbo**, not large-v3. Isolated M1 Max arm64 private static runtime, Metal GPU, CPU via separate diagnostic-only toggle; actual Kat WhisperBackend, same greedy/temp0/no_context, language detection, cancellation and timestamp conversion, default Mac date/time repair off. No shared GGML changes. Existing 51 synthetic WAV fixtures (40 speech, 11 noise/empty) SHA-checked before/after; 62 fixed-language calls + eight automatic detection calls per GPU run. A/B/A network denied. No real user audio. Thermal state nominal; ordinary system background activity left untouched.

## GPU A/B/A

| Metric | Baseline A | Candidate B | Baseline A repeat |
|---|---:|---:|---:|
| Fixed speech normalized exact | 39/40 | 39/40 | 39/40 |
| Fixed speech word errors / gold words | 4/120 | 4/120 | 4/120 |
| Fixed speech exact text incl. punctuation | 35/40 | 35/40 | 35/40 |
| Automatic-language normalized exact | 8/8 | 8/8 | 8/8 |
| Noise/empty calls yielding words | 13/22 | 12/22 | 13/22 |
| Median fixed speech wall time (s) | 0.474 | 0.495 | 0.494 |
| 108.551 s repeated-utterance stress: 45 expected | 39 | 33 | 39 |
| That stress wall time (s) | 3.133 | 2.769 | 3.130 |
| Short-clip native end timestamps beyond recording | 8 | 0 | 8 |
| Maximum overshoot (16 kHz samples) | 1,708 | 0 | 1,708 |
| Fixed-language cancel to return (s) | 0.476 | 0.423 | 0.477 |
| Automatic-language cancel to return (s) | 0.928 | 0.477 | 0.931 |
| Diagnostic native auto-detection entry to abort return (s) | 0.719 | 0.370 | 0.719 |

Baseline and candidate short-call text/error identical in 64/70 calls; short speech punctuation changed “Можно завтра?” to “Можно завтра.” for one quiet clip and removed a stray dash before another noisy clip. Four noise outputs changed; one hallucinated phrase became punctuation only. Digital zero still rejected by the product precheck in both languages. These are small synthetic controls, not general WER or noise benchmarks. Candidate 33/45 vs A/A 39/45 in the same repeated utterance stress is a regression, not acceptable as a speed optimization. Both lose content in this pathological repetition stress; not an estimate of ordinary long-dictation failure rate. The distinct final phrase with 8 s trailing silence was retained once on all runs (“Not today Meet me by the blue door”), identical final segment end 62,080 samples against recording 199,707 samples.

Diagnostic-only encoder_begin callback signaled entry to automatic detection and set the native abort flag immediately. The callback was not installed during ordinary timed product calls (first-window reuse unchanged). Baseline entered second callback/native code -6; candidate stopped in first callback/native code -3. Both zero native result segments. The actual wrapper automatic cancel/reuse test returned cancellation in both versions and opposite-language auto RU result correctly. Potential isolated fixes [#4077](https://github.com/ggml-org/whisper.cpp/pull/4077) cancellation forwarding and [#4137](https://github.com/ggml-org/whisper.cpp/pull/4137) timing clamp — no backport performed in this phase.

## CPU diagnostic A/B/A

Only the test copy's GPU setting is changed, with identical F16 model and four threads; 15 matched calls per run (6 fixed speech, three auto speech, six fixed noise/empty). Not an iPhone or Android Q8 benchmark. Fixed normalized/exact speech 5/6 and 5/6, WER 4/10, auto exact 3/3 in all three runs. Candidate 14/15 outputs/errors identical to baseline, one noise phrase became punctuation only (3→2→3 noise calls producing words). Median fixed speech wall time 2.865→2.866→2.864 s. In CPU 28.95-second stress with 12 identical utterances all three runs returned only one, so no meaningful long-quality improvement. Cancel and reuse all passed, 2.832→2.830→2.829 s from cancel to return. Retain baseline; the Metal quality blocker remains.

All six measured runs completed; no physical iOS execution or performance claimed. Raw synthetic JSONL and reproducing harness are retained in the private ignored experiment directory, not shipped. Android Q8 is a separate platform result.
