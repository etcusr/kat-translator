# Index held-out review and guarded regression — 8 December 2026

This is a synthetic quality evaluation of the actual Swift Llama/Index 2B GGUF and MLX/Index 9B backends on macOS. It does not establish physical-device, product-UI or whole-app performance acceptance.

1. `corpus.json` and `oracle.md` were frozen before inference. Each backend translated all 20 inputs with preparation OFF and ON, producing 80 complete outputs in the two result files.
2. `review-blinded.json` randomized OFF/ON as A/B separately per pair. All 80 outputs were read against the oracle. `review-frozen.json` and its SHA-256 were fixed before `review-mapping.json` was disclosed. This was an independent model-assisted reviewer, not a human panel; the reviewer also authored the corpus and oracle.
3. Unrestricted 2B preparation introduced a negation reversal and a separate deadline wording issue in RU→EN. The release guard disables preparation for all Index 2B RU→EN requests; it does not target individual words. Other eligible model/direction combinations retain preparation.
4. `r2/` records a fresh native host rebuilt with that production guard and the same corpus. It is a regression rerun, not a new held-out set. Every final output is byte-identical to a previously reviewed output: all OFF answers match initial OFF; 10 guarded 2B RU→EN ON answers match OFF; 10 retained 2B EN→RU and all 20 MLX ON answers match initial ON. There are no unexpected text changes.

The final guarded comparison has major errors in **2B: OFF 8/20 → ON 5/20**, **9B: OFF 3/20 → ON 0/20**, with no new major-error cases in this limited corpus. Existing 2B RU→EN table and clock errors remain. Both final backend runs completed rollback, pre-cancellation, cancellation after a partial answer and reuse checks. Timings are recorded for provenance and are not a speed claim.

`gguf9b/` adds the missing Index 9B GGUF + Llama coverage using the same corpus and verified existing catalog weights. A fresh host completed 40 outputs and four lifecycle checks. All 40 outputs were assessed in a separately frozen blinded review: major-error cases **5/20 → 1/20**, no new regressions, all eight baseline pairs identical. The reviewer already knew the other backend results; the current profile key remained hidden until freeze. This is additional backend coverage on macOS, not a new held-out set or a physical-iOS result.

The frozen review is intentionally unedited, including its limitations and judgments. Semantic labels are carried into r2 only where the complete output bytes match. See the [release report](../../publication/apple-quality-update-2026-12-08.md) for source binding, artifacts and release status.
