---
base_model: IndexTeam/Index-Nailong-9B
library_name: llama.cpp
tags:
- gguf
- translation
- index
license: apache-2.0
---

# Index-Nailong-9B-GGUF

**v1.1 update:** All GGUF variants are updated to [Index-Nailong-9B v1.1](https://huggingface.co/IndexTeam/Index-Nailong-9B/tree/v1.1). See the main model card for capabilities and evaluation results.

Official GGUF conversion of [IndexTeam/Index-Nailong-9B](https://huggingface.co/IndexTeam/Index-Nailong-9B), part of the **Index-Translate** multilingual translation model family (150 languages, terminology/format-constrained translation, controlled dubbing translation, long-document translation).

- Technical report: [Index-Translate: A Multilingual Translation Model Family](https://arxiv.org/abs/2609.40181)
- Code: [github.com/bilibili/Index-Translate](https://github.com/bilibili/Index-Translate)

Converted with [llama.cpp](https://github.com/ggml-org/llama.cpp) (commit `0fb8f157702702f33f4e018de8701b2569a1bc28`, 2026-11); static post-training quantization, all bit-widths in this single repository.

## Provided files

(sorted by size)

| File | Size | Notes |
|:-----|-----:|:------|
| [Q2_K](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q2_K.gguf) | 3.83 GB | 2-bit, significant quality loss |
| [Q3_K_S](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q3_K_S.gguf) | 4.26 GB | 3-bit, noticeable quality loss |
| [Q3_K_M](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q3_K_M.gguf) | 4.62 GB | 3-bit, noticeable quality loss |
| [Q3_K_L](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q3_K_L.gguf) | 4.93 GB | 3-bit, noticeable quality loss |
| [IQ4_XS](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.IQ4_XS.gguf) | 5.23 GB | 4-bit I-quant, small |
| [Q4_K_S](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q4_K_S.gguf) | 5.35 GB | 4-bit, slightly smaller/faster |
| [Q4_K_M](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q4_K_M.gguf) | 5.63 GB | 4-bit, good balance, recommended |
| [Q5_K_S](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q5_K_S.gguf) | 6.31 GB | 5-bit, low quality loss |
| [Q5_K_M](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q5_K_M.gguf) | 6.47 GB | 5-bit, low quality loss |
| [Q6_K](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q6_K.gguf) | 7.36 GB | 6-bit, very low quality loss |
| [Q8_0](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.Q8_0.gguf) | 9.53 GB | 8-bit, near-lossless |
| [f16](https://huggingface.co/IndexTeam/Index-Nailong-9B-GGUF/resolve/main/Index-Nailong-9B.f16.gguf) | 17.92 GB | 16-bit conversion baseline |

## Usage

```bash
# Run the recommended Q4_K_M directly:
llama serve -hf IndexTeam/Index-Nailong-9B-GGUF:Q4_K_M
llama cli -hf IndexTeam/Index-Nailong-9B-GGUF:Q4_K_M
```

Translation prompt format (greedy decoding, temperature=0 recommended; use the chat template with `enable_thinking: false`):

```text
请将以下文本翻译为{{target-language}}，直接输出翻译结果，不要进行任何解释。

{{source-text}}
```

```bash
# llama.cpp: run the recommended Q4_K_M with the chat template and thinking disabled
llama-cli -hf IndexTeam/Index-Nailong-9B-GGUF:Q4_K_M --jinja --chat-template-kwargs '{"enable_thinking":false}' --temp 0
```

## Prompting & constrained translation (instTrans)

Beyond plain translation, the models follow the **instTrans** constrained-translation format. The official client wraps requests into the canonical structure `【源文】<text>` + numbered `1. 【硬性要求】<hard constraints>` + `2. 【注意】<soft constraints>` + suffix instructions:

- **Hard constraints** (binary, must hold): strict terminology glossary enforcement (e.g. `碳纤维:carbon fiber, 抗裂缝:crack resistance`), and format/structure preservation for JSON/CSV/code/placeholders.
- **Soft constraints** (graded): tone & style adaptation (e.g. formal business-email register), domain/word-sense disambiguation (e.g. *plant* -> 工厂 in an industrial context), cross-sentence consistency, LaTeX preservation.
- **Syllable-controlled translation** (dubbing): the Index-Homura checkpoints ([IndexTeam/Index-Homura-2B](https://huggingface.co/IndexTeam/Index-Homura-2B), [IndexTeam/Index-Homura-9B](https://huggingface.co/IndexTeam/Index-Homura-9B)) strictly respect a target syllable budget and can be combined with glossaries.

Full prompt reference: [github.com/bilibili/Index-Translate](https://github.com/bilibili/Index-Translate) (Instruction Following section, `docs/prompts.md`, `inference/llm/cases/`).

See the [base model card](https://huggingface.co/IndexTeam/Index-Nailong-9B) for the full instTrans constrained-translation format and serving presets.

## Consistency validation

Each v1.1 variant was loaded with llama.cpp and checked on four short translation examples (Chinese–English and Chinese–Japanese in both directions), including a terminology instruction. All 48 generations completed normally, and all 12 variants followed the specified terminology. SHA-256 checksums are provided in `SHA256SUMS.txt`.

*Converted and published by the Index team, 2026-11-13.*
