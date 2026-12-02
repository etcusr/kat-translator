# Translation research checkpoint

**English** | [Русский](TRANSLATION_CHECKPOINT.ru.md)

E03–E10 results are retained below. Individual experiments do not establish acceptance of the combined release. The [current state](../CURRENT_STATE.md) records the latest verified E11 progress and limitations.

The reproducible experiment protocol is in the [test plan](TRANSLATION_TEST_PLAN.md).

| Stage | State / decision | Evidence |
|---|---|---|
| E03 | Screen completed; Hy 7B integration deferred | [Report](../benchmarks/translation-e03-hymt3-2026-12-01/README.md) |
| E04a | Completed; retain CT2 4.6.0 CPU | [Report](../benchmarks/translation-e04a-ct2-2026-12-01/README.md) |
| E04b | Completed; retain PyTorch MPS Big and CT2 4.6 CPU directions | [Report](../benchmarks/translation-e04b-mps-2026-12-01/README.md) |
| E05 | Accepted for tested Mac Text/OCR: Big max8, directions max2; Voice and iOS stay scalar. | [Report](../benchmarks/translation-e05-batch-2026-12-01/README.md) |
| E06 | Accepted Mac two-direction cache; iOS capacity one; full E11 acceptance open | [Report](../benchmarks/translation-e06-residency-2026-12-01/README.md) |
| E07 | Native screen passed; product promotion deferred for target-app/device memory | [Report](../benchmarks/translation-e07-llama-gdn-2026-12-01/README.md) |
| E08 | Conditional gate met; full-state research smoke passed; speed inconclusive, no integration | [Report](../benchmarks/translation-e08-prefix-cache-2026-12-01/README.md) |
| E09 | Accept Mac OPUS Big RU↔EN scalar beam3; other scalar/ready beam5 retained; E11 combination and shipping-profile gates pending | [Report](../benchmarks/translation-e09-decoding-2026-12-01/README.md) |
| E10 | Complete: Hy30 not promoted after final100; NativeLong not promoted; Omni technical sidecar passed, semantic gate negative; no new base Index weights | [E10 report](../benchmarks/translation-e10-conditional-2026-12-02/README.md) |
| E11 | Application acceptance remains separate; see the current verified status | [Current state](../CURRENT_STATE.md) |

Modern Mac uses the verified MLX/MLX-metal 0.32.5 runtime with the existing Index 9B/MTP2 weights. The compatible Mac variant retains its separately prepared 0.32.2 runtime. iOS retains its existing llama.cpp/Metal runtime. No E10 model was promoted.

Session continuation instructions remain local. See the [publication integrity note](../publication/source-snapshot-2026-12-02.md) for preserved originals and public derivatives.
