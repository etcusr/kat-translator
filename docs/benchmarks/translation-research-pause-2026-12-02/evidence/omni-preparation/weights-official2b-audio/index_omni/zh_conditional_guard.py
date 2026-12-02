CAP = 256


GUARD = dict(schema="ZH35B_GENERATED_PREFIX_LOOP_V1", penalty=1.10, min_tokens=12,
             min_copies=3, max_period=16)


def loop_continuation(tail):
    """Return the first token of the shortest repeated suffix period."""
    for width in range(1, min(len(tail) // GUARD["min_copies"], GUARD["max_period"]) + 1):
        copies = max(GUARD["min_copies"], (GUARD["min_tokens"] + width - 1) // width)
        span = width * copies
        if span <= len(tail):
            block = tail[-width:]
            if tail[-span:] == block * copies:
                return block[0]
    return None


class _LoopPenalty:
    def __init__(self, eos_ids):
        self.eos_ids = frozenset(eos_ids)
        self.steps = 0
        self.triggers = 0

    def __call__(self, input_ids, scores):
        from torch import where

        # The pinned native inputs_embeds path starts with zero token IDs.
        assert input_ids.shape == (1, self.steps) and scores.shape[0] == 1
        self.steps += 1
        if self.steps <= GUARD["min_tokens"]:
            return scores
        token = loop_continuation(input_ids[0, -3 * GUARD["max_period"]:].tolist())
        if token is None or token in self.eos_ids:
            return scores

        self.triggers += 1
        logit = scores[0, token]
        factor = GUARD["penalty"]
        scores[0, token] = where(logit < 0, logit * factor, logit / factor)
        return scores


class _GuardedCausalView:
    """Add one request-local processor after the native recorder's boundary."""
    def __init__(self, causal, contract):
        self.causal = causal
        self.generation_config = causal.generation_config
        self.native_config = contract["raw"]
        self.native_kwargs = contract["original_native_scalar_kwargs"]
        self.guard = None

    def get_input_embeddings(self):
        return self.causal.get_input_embeddings()

    def generate(self, **kwargs):
        from transformers import LogitsProcessorList

        assert self.guard is None and "logits_processor" not in kwargs
        native_kwargs = {key: value for key, value in kwargs.items()
                         if key not in {"input_ids", "inputs_embeds", "attention_mask"}}
        assert native_kwargs == self.native_kwargs, "NATIVE_AUDIO_GENERATION_KWARGS_CHANGED"
        assert self.generation_config.to_dict() == self.native_config, "NATIVE_AUDIO_GENERATION_CONFIG_CHANGED"
        assert kwargs.get("input_ids") is None and kwargs["inputs_embeds"].shape[0] == 1
        assert kwargs["do_sample"] is False and kwargs["max_new_tokens"] == CAP
        self.guard = _LoopPenalty(kwargs["eos_token_id"])
        return self.causal.generate(**kwargs, logits_processor=LogitsProcessorList([self.guard]))

