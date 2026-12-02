from pathlib import Path

def _make_conditional_view(causal,full_config,visual,language_source):
    from transformers.models.qwen3_5.modeling_qwen3_5 import Qwen3_5ForConditionalGeneration,Qwen3_5Model,Qwen3_5PreTrainedModel
    from transformers import GenerationConfig
    # Both wrappers are empty shells: neither full constructor nor post_init runs.
    model=Qwen3_5Model.__new__(Qwen3_5Model)
    Qwen3_5PreTrainedModel.__init__(model,full_config)
    model.language_model=causal.model;model.visual=visual;model.rope_deltas=None
    view=Qwen3_5ForConditionalGeneration.__new__(Qwen3_5ForConditionalGeneration)
    Qwen3_5PreTrainedModel.__init__(view,full_config)
    view.model=model;view.lm_head=causal.lm_head
    generation_file=Path(language_source)/'generation_config.json'
    view.generation_config=(GenerationConfig.from_pretrained(language_source,local_files_only=True)
        if generation_file.exists()else GenerationConfig.from_model_config(full_config))
    view.eval()
    assert view.model.language_model is causal.model and view.lm_head is causal.lm_head
    return view
