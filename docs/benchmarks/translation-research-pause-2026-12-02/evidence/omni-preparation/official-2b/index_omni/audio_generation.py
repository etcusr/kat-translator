import os
import torch

def expand_prompt(model, tok, user_content: str, wav_paths):
    """<audio> 占位 → <|audio_start|> N×<|audio_pad|> <|audio_end|>, N=实际编码帧数。"""
    assert user_content.count("<audio>") == len(wav_paths)
    embs = model.encode_audio(wav_paths)
    for e in embs:
        block = "<|audio_start|>" + "<|audio_pad|>" * e.shape[0] + "<|audio_end|>"
        user_content = user_content.replace("<audio>", block, 1)
    # chat template 训练的 assistant 含空 think 骨架(<think>\n\n</think>\n\n), prefill 之对齐训练分布
    prompt = f"<|im_start|>user\n{user_content}<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    return prompt, embs

@torch.inference_mode()
def generate_one(model, tok, prompt: str, embs, max_new_tokens: int, temperature: float = 0.0):
    ids = tok(prompt, return_tensors="pt").input_ids.to(model.device)
    embed = model.llm.get_input_embeddings()
    inputs_embeds = embed(ids)
    pad_mask = ids == 248076  # <|audio_pad|>
    assert int(pad_mask.sum()) == sum(e.shape[0] for e in embs)
    inputs_embeds = inputs_embeds.clone()
    inputs_embeds[pad_mask] = torch.cat(embs).to(inputs_embeds.dtype)
    attn = torch.ones_like(ids)
    im_end = tok.convert_tokens_to_ids("<|im_end|>")
    out = model.llm.generate(
        inputs_embeds=inputs_embeds,
        attention_mask=attn,
        max_new_tokens=max_new_tokens,
        do_sample=temperature > 0,  # 2026-09-11 AD-27: eval 一律 temp=0 greedy; 0.3=AD-26 旧口径(复现用)
        temperature=temperature if temperature > 0 else None,
        eos_token_id=[tok.eos_token_id, im_end],
        pad_token_id=tok.eos_token_id,
    )
    return tok.decode(out[0], skip_special_tokens=True).strip()
