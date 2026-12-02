# E09: самостоятельный пересчёт завершённых фаз

**RAW_ARITHMETIC_SUPPORTED; PROFILE_DECISION_PENDING.**

Числа confirmation раскрывать только после обеих blind freezes. Семантическое качество этим аудитом не оценивалось.

| Фаза / candidate | Ordinary pair deltas | Дрейф A | Pooled p50 / p95, baseline→candidate, ms | Paired n/variant | Strict all3≤−10% |
|---|---|---:|---|---:|---|
| screen / beam3 | -10.111%/-10.057%/-10.106% | -0.030% | 316.88 / 1078.45 → 292.83 / 940.02 | 111 | True |
| screen / beam1 | -34.738%/-35.520%/-35.444% | +0.234% | 314.94 / 1079.16 → 220.07 / 665.03 | 111 | True |
| working / beam3 | -8.960%/-9.713%/-8.982% | +0.475% | 236.64 / 819.39 → 212.83 / 740.31 | 240 | False |
| confirmation / beam3 | -10.238%/-7.638%/-11.770% | -0.516% | 223.23 / 818.92 → 204.52 / 641.12 | 300 | False |

## Полнота и границы

Всего: 28 процессов, 1792 measured + 1792 conditioning + 56 warmups + 112 lifecycle requests = 3752 запросов; 84 lifecycle validation records. Это число вызовов harness request API, а не число отдельных tokenizer/count/generate операций.
Во всех трёх фазах дополнительные corpus output values вне paired measured reference отсутствуют: 0 новых строк и 0 coupled text/token variants. Warmup/lifecycle synthetic inputs вне corpus сохранены отдельно.
Полные source SHA, cohort arithmetic, first-completed-batch и process-memory maxima находятся в `audit-summary-r1.json`; исходные строки/IDs остаются в закреплённых JSONL.

- Strict all-three-deltas<=-10 flag is retained as arithmetic; the plan around-10-percent wording and quality decision belong to root.
- First completed batch/request is not first token, app/Voice/TTS latency.
- All pooled p50/p95 use nearest rank and exclude the final control; repeated observations are not additional unique quality examples.
- Known/fresh/stress/working/heldout cohorts remain distinct; ordinary scope is complete, not only exact-output subset.
- Memory values are process-level sampled maxima, overlapping footprint/RSS/Metal and lifetime process RSS peak; not whole-app RAM.
- Recorded lifecycle is pre-prepare cancellation and unload/reload; active scalar decode/wire/app acceptance is not established by E09 discovery/confirmation.
- Arithmetic author also helped build research harnesses; this is a separate raw recomputation, not external or blind semantic review.
