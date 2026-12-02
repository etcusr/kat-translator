AUDIO_DIM = 2048
EMBED_RMS_9B = 0.0137
AUT_RMS = 0.0143
import torch
import torch.nn as nn

class AudioConnector(nn.Module):
    """α=exp(s) scalar + near-identity adapter: h' = α·(h + β·W₂σ(W₁h))。"""

    def __init__(self, dim=2048, alpha_init=1.0, beta_init=0.01, adapter_rank=None):
        super().__init__()
        self.log_alpha = nn.Parameter(torch.tensor(float(torch.log(torch.tensor(alpha_init)))))
        r = adapter_rank or dim  # 默认 full-rank 但 β 小初始化 → 近恒等
        self.w1 = nn.Linear(dim, r, bias=False)
        self.w2 = nn.Linear(r, dim, bias=False)
        nn.init.eye_(self.w1.weight) if r == dim else nn.init.zeros_(self.w1.weight)
        nn.init.zeros_(self.w2.weight)
        self.beta = nn.Parameter(torch.tensor(float(beta_init)))

    def forward(self, h):
        return torch.exp(self.log_alpha) * (h + self.beta * self.w2(torch.nn.functional.gelu(self.w1(h))))

class AudioConnector9B(nn.Module):
    """h' = W·h; W: 2048→4096 列正交 × gain。

    gain = EMBED_RMS_9B / AUT_RMS / √(2048/4096), 使输出帧 RMS ≈ 9B embed 行 RMS。
    2026-09-11 用户拍板删 log_alpha(极简): scale 由 W init 决定, 全局标量冗余。
    """

    def __init__(self, in_dim=AUDIO_DIM, out_dim=4096,
                 gain=EMBED_RMS_9B / AUT_RMS / (AUDIO_DIM / 4096) ** 0.5):
        super().__init__()
        self.proj = nn.Linear(in_dim, out_dim, bias=False)
        nn.init.orthogonal_(self.proj.weight)  # out>in → 列正交, 保范数
        self.proj.weight.data *= gain

    def forward(self, h):
        return self.proj(h)

def load_feature_extractor():
    from transformers import WhisperFeatureExtractor
    fe = WhisperFeatureExtractor(feature_size=128, hop_length=160, n_fft=400,
                                 sampling_rate=16000, padding_value=0.0,
                                 return_attention_mask=True)
    # 构造器忽略 n_samples; 必须事后设(默认 480000=30s 会截断 60s 语料)
    fe.n_samples = 4800000
    fe.nb_max_frames = 30000
    return fe
