English | [Русский](README.ru.md)

# E10 Hy30: independent masked semantic review

Status: **assessments frozen before disclosure of current models, profiles or timing**. [review.json](review.json) contains every complete source/answer and assessment; [coverage-audit.json](coverage-audit.json) checks exact coverage and quoted evidence. This is a separate model-assisted review, not a human bilingual expert panel.

Only the six permitted public packet files were read. Their hashes are pinned in the JSON. The current private mapping, label key, private audit, raw results/state/timing, numerical summaries and the parent's independent assessments were not read. No model loads, runtime imports, inference, builds or downloads were performed.

The reviewer had historical familiarity with the known corpus and earlier Bn answers, and previously reviewed the packet builder's source and input descriptor. That exposure may permit guesses; no current opaque label was mapped to a model. Full historical ignorance is not claimed.

## Coverage

| Cohort | Cases | Distinct answers | pass | minor | major | critical | uncertain |
|---|---:|---:|---:|---:|---:|---:|---:|
| known29 | 29 | 95 | 87 | 2 | 1 | 0 | 5 |
| fresh8 | 8 | 32 | 30 | 0 | 2 | 0 | 0 |
| stress1 | 1 | 5 | 0 | 0 | 5 | 0 | 0 |
| supplemental_warm | 2 | 3 | 3 | 0 | 0 | 0 | 0 |

These are **40 case specifications and 135 distinct answer strings**, not 135 independent source examples. Labels are local to each case. Frequencies and origins remain hidden, so these totals are not model error rates. Public coverage reports 492 measured and 32 warm-up occurrences; this review does not independently reconstruct their private assignments.

Each case and answer has a score. Numbers/time, negation/conditions, actors/actions and completeness were reviewed for every answer. A case score records the highest confirmed answer severity in that case, without attributing one answer's defect to the others.

## Confirmed findings

- **K018 D, major:** `nucleobases` became `нуклеозидов` (nucleosides), changing the chemical category.
- **K025 B, minor:** reloading data became reinitialization; an observed response after four seconds became an upper bound, within four seconds. The central standby/order logic is preserved. The network/power interpretation of the ambiguous Russian `от сети` is not counted as a confirmed major defect.
- **K028 B, minor:** malformed loss/profit contrast weakens logical clarity, while all figures and the intended profit remain recoverable.
- **F004 A/E, major:** `a quarter to eight` (07:45) became Russian `четверти восьмого` (07:15), changing the required departure deadline by 30 minutes.

Exact source and output substrings and explanations accompany every finding in JSON. Style, valid paraphrase, unspecified gender/register and source ambiguity do not themselves count as errors.

## Uncertainty and co-reference

K005 `коса` and K012 `bank` lack enough context to choose one sense. Both answers in each case are uncertain, without confirmed penalties. K020 C's proper-name rendering `Kyiv Railway Station` also remains uncertain without further identity evidence. These entries are excluded from confirmed-error totals.

F002 and K029 co-reference was checked explicitly. F007's source phrase about a line being free for work is underspecified; work/use/operate variants were not treated as an established additional reversal because all retain the energized-line warning and checking both lines.

## Stress repetition counts

S001 has exactly **12 identical four-sentence source units**. Every complete output was exactly reconstructed from repetitions of its English unit:

| Label | Complete units | Missing | Added | Score |
|---|---:|---:|---:|---|
| A | 18 | 0 | 6 | major |
| B | 11 | 1 | 0 | major |
| C | 9 | 3 | 0 | major |
| D | 18 | 0 | 6 | major |
| E | 13 | 0 | 1 | major |

Facts and figures inside each emitted unit are preserved. All five stress findings concern missing or added intentional repeats. They remain separate from ordinary semantic defects and are not multiplied into many independent factual errors.

## Limits

A pass means no confirmed defect was found, not proof of perfection, broad language quality or product acceptance. The review does not identify a model winner, establish performance or authorize integration. Unmasking may occur after both reviews freeze; these assessments then remain immutable.
