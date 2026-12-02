from pathlib import Path
import importlib

def _make_conditional_view(causal,full_config,visual,language_source):
 module=importlib.import_module(causal.__class__.__module__)
 name=full_config.architectures[0];prefix=name.removesuffix('ForConditionalGeneration')
 assert name in ('Qwen3_5ForConditionalGeneration','Qwen3_5MoeForConditionalGeneration')
 Conditional=getattr(module,name);Body=getattr(module,prefix+'Model');Base=getattr(module,prefix+'PreTrainedModel')
 body=Body.__new__(Body);Base.__init__(body,full_config)
 body.language_model=causal.model;body.visual=visual;body.rope_deltas=None
 conditional=Conditional.__new__(Conditional);Base.__init__(conditional,full_config)
 conditional.model=body;conditional.lm_head=causal.lm_head
 from transformers import GenerationConfig
 generation_file=Path(language_source)/'generation_config.json'
 conditional.generation_config=(GenerationConfig.from_pretrained(language_source,local_files_only=True)if generation_file.exists()else GenerationConfig.from_model_config(full_config))
 conditional.eval();assert body.language_model is causal.model and conditional.lm_head is causal.lm_head
 return conditional
