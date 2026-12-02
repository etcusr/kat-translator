# NativeLong: independent masked review of complete answers

[Русский](README.ru.md) · [Complete review](review.json) · [Coverage audit](coverage-audit.json)

The assessment was frozen before reading model assignments, measurements, the current Bn review or the primary reviewer's ratings. All **7 source documents / 57 blocks / 14 distinct complete answers** were read. Every applicable preregistered criterion was assessed for both local answer labels: **52 × 2 = 104 judgements**, plus **114 source-block presence assessments**. Public metadata declares 28 preserved document occurrences; private frequencies and run origins were not inspected.

This is an independently authored model-assisted assessment, not human expert review or an ideal blind experiment. The reviewer has historical Kat/Bn and known-corpus context, prepared the prospective protocol and read the masker's source. Current closed data and the other reviewer's opinions were not read before freezing. **A/B are local labels within each case:** they must not be aggregated as stable model identities.

## Coverage and ratings

| Document | Cohort | Direction | Blocks | Criteria per answer | A | B |
|---|---|---|---:|---:|---|---|
| K01 | Known | RU→EN | 8 | 6 | major | major |
| K02 | Known | RU→EN | 5 | 5 | pass | minor |
| K03 | Known | RU→EN | 5 | 5 | major | pass |
| F01 | Fresh | RU→EN | 7 | 6 | minor | pass |
| F02 | Fresh | EN→RU | 7 | 7 | pass | pass |
| F03 | Fresh | RU→EN | 11 | 10 | uncertain | pass |
| F04 | Fresh | EN→RU | 14 | 13 | major | major |

Every source block is represented in every answer; no wholly missing or duplicated block was marked. This does not establish semantic completeness. F04/B omits the explicit statement that ten boxes reached the north room on the second trip, although ten is recoverable from the retained 12−2 and total 22. Its final instruction is present but changes the operation being completed.

| Scope | Complete answers | Criteria | pass | minor | major | uncertain |
|---|---:|---:|---:|---:|---:|---:|
| Known 3 documents | 6 | 32 | 28 | 1 | 3 | 0 |
| Fresh 4 documents | 8 | 72 | 60 | 5 | 4 | 3 |
| RU→EN | 10 | 64 | 57 | 2 | 3 | 2 |
| EN→RU | 4 | 40 | 31 | 4 | 4 | 1 |
| Total | 14 | 104 | 88 | 6 | 7 | 3 |

Cohort and direction rows are overlapping views and must not be added together. The worst rating per complete answer yields 6 pass, 2 minor, 5 major and 1 uncertain. There are **17 within-answer findings: 7 major, 7 minor and 3 uncertain**. These are not 17 independent erroneous documents: one finding can affect several criteria, and two answers share each source. Uncertain findings are not confirmed errors.

## Material observations before disclosure

- **K01/A and K01/B, s5:** keeping the backup until verification is complete becomes “Save a backup before finishing the check” / “Save the backup before completing the verification”. The finding concerns a retention duration becoming a saving deadline; neither answer is claimed to explicitly order deletion.
- **K03/A, l1:** “signed upon unloading” adds a specific signing stage to the shipping confirmation document. The source does not specify signing during unloading.
- **F04/A, a10:** Wednesday afternoon becomes «к середине дня в среду» (by the middle of the day on Wednesday). This advances the conditional deadline. No exact hour is invented for the source afternoon.
- **F04/B, a9/a10/a13:** physical photographic mounts become «фотомонтажи» (photomontages), the box-location check becomes a venue check, and the final collection move becomes a gathering operation. These are three distinct semantic findings, with full quotations and context in the JSON.

Local observations include losing the measurement-specific closure interval in K02/B, inconsistent C-218/S-218 within F01/A, untranslated mixed-script «тrolley», and losses of specificity in F04/B. Consistent transliteration is not penalized by itself. Grammatical roughness without changed relations is not automatically counted as a semantic defect.

Three uncertainties are kept separate: “replacement ... completed” in F01/A may mean delivery completion or completion of replacement work; “Vera accepted ... after replacing” in F03/A may assign the replacement action to Vera; and «подрамник» in F04/A is a narrower physical support than an unspecified mount. None is a confirmed major.

## Integrity checks and limits

The [auditor](audit_coverage.py) uses only the standard library and reads the public packet, the reviewer's prospective protocol and this review. It verified input SHAs, complete unchanged source/output strings, all 52 original criterion definitions, all **23 source and 23 output quotations**, evidence for every non-pass judgement, and matching preregistered source-block hashes for all seven documents. Quote containment establishes evidence integrity, not the truth of a semantic judgement.

No model calls, raw-output edits, large runtime/model hashes or app tests were performed. The two OCR documents contain prepared recognized blocks; Vision, physical capture and the actual display were not evaluated. This review makes no speed, memory, causal, overall model-superiority or product-adoption claim. Known sources and the four fresh documents remain separate; seven sources do not replace a large independent corpus.

`review-progress.json` is a preserved working trace, not the final authority. Final files are listed in the [freeze manifest](freeze-manifest.json).
