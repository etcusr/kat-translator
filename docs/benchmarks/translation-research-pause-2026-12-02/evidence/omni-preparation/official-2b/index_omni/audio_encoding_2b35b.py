AUDIO_PAD = 248076
import torch
import torch.nn as nn

class Qwen35AudioForCausalLM(nn.Module):
    @property
    def device(self):
        return next(self.llm.parameters()).device
    def encode_audio(self, wav_paths):
        """wav paths → (sum_frames, 2048) connector 后的 audio embeddings + 每段帧数。"""
        import librosa
        feats_list, lens = [], []
        for p in wav_paths:
            wav, _ = librosa.load(p, sr=16000)
            f = self.fe(wav, sampling_rate=16000, return_tensors='pt',
                        return_attention_mask=True)
            T = int(f.attention_mask.sum(-1)[0])
            feats_list.append(f.input_features[0][:, :T])  # 切掉 pad, (128, T)
            lens.append(T)
        embs = []
        dt = next(self.audio_tower.parameters()).dtype
        for feats, fl in zip(feats_list, lens):
            fl = torch.tensor([fl], device=self.device)
            out = self.audio_tower(input_features=feats.to(self.device, dt),
                                   feature_lens=fl)
            h = out.last_hidden_state if hasattr(out, 'last_hidden_state') else out[0]
            # 注意: encoder 输出无 batch 维, (T', 2048)
            embs.append(self.connector(h.to(dt)))
        return embs  # list of (T_i, 2048)
    def forward(self, input_ids, attention_mask=None, labels=None,
                audio_embs=None, **kwargs):
        """audio_embs: list[(T_i, 2048)] 每个对应序列里一段 <|audio_start|> N×<|audio_pad|> <|audio_end|>。
        N 必须等于 T_i(渲染 prompt 时按帧数占位)。"""
        embed = self.llm.get_input_embeddings()
        inputs_embeds = embed(input_ids)
        if audio_embs is not None:
            pad_mask = input_ids == AUDIO_PAD  # (B, L)
            n_pad = int(pad_mask.sum())
            n_audio = sum(e.shape[0] for e in audio_embs)
            assert n_pad == n_audio, f'pad tokens {n_pad} != audio frames {n_audio}'
            flat = torch.cat(audio_embs).to(inputs_embeds.dtype)
            inputs_embeds = inputs_embeds.clone()
            inputs_embeds[pad_mask] = flat
        return self.llm(inputs_embeds=inputs_embeds, attention_mask=attention_mask,
                        labels=labels, **kwargs)
