AUDIO_PAD = 248076
import torch
import torch.nn as nn

class Qwen35Audio9BForCausalLM(nn.Module):
    @property
    def device(self):
        return next(self.llm.parameters()).device
    def encode_audio(self, wav_paths):
        """wav paths → list of (T_i, 4096) connector 后 audio embeddings + 各段帧数。"""
        import librosa
        embs = []
        dt = next(self.audio_tower.parameters()).dtype
        for p in wav_paths:
            wav, _ = librosa.load(p, sr=16000)
            f = self.fe(wav, sampling_rate=16000, return_tensors='pt',
                        return_attention_mask=True)
            T = int(f.attention_mask.sum(-1)[0])
            feats = f.input_features[0][:, :T]
            out = self.audio_tower(input_features=feats.to(self.device, dt),
                                   feature_lens=torch.tensor([T], device=self.device))
            h = out.last_hidden_state if hasattr(out, 'last_hidden_state') else out[0]
            embs.append(self.connector(h.to(self.device, dt)))
        return embs
    def forward(self, input_ids, attention_mask=None, labels=None,
                audio_embs=None, **kwargs):
        embed = self.llm.get_input_embeddings()
        inputs_embeds = embed(input_ids)
        if audio_embs is not None:
            pad_mask = input_ids == AUDIO_PAD
            n_pad = int(pad_mask.sum())
            n_audio = sum(e.shape[0] for e in audio_embs)
            assert n_pad == n_audio, f'pad tokens {n_pad} != audio frames {n_audio}'
            inputs_embeds = inputs_embeds.clone()
            inputs_embeds[pad_mask] = torch.cat(audio_embs).to(inputs_embeds.dtype)
        return self.llm(inputs_embeds=inputs_embeds, attention_mask=attention_mask,
                        labels=labels, **kwargs)
