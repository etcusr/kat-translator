"""Portable paths for the original frozen language graphs and native frontends."""
from pathlib import Path, PurePosixPath
from types import SimpleNamespace
import contextlib
import copy
import hashlib
import importlib
import importlib.metadata
import json
import shutil
import tempfile
import threading


def _path(root, relative):
    rel = PurePosixPath(relative)
    if rel.is_absolute() or '..' in rel.parts:
        raise ValueError('Repository paths must be relative: ' + relative)
    return root.joinpath(*rel.parts)


def _tensor_record(tensor):
    import torch
    raw = tensor.detach().cpu().contiguous().reshape(-1).view(torch.uint8).numpy().tobytes()
    return {'shape': list(tensor.shape), 'dtype': str(tensor.dtype),
            'content_sha256': hashlib.sha256(raw).hexdigest()}


class _Files:
    def __init__(self, root, verify):
        self.root = root
        manifest = json.loads((root / 'weights-manifest.json').read_text())
        self.expected = {row['path']: row for row in manifest['files']}
        if len(self.expected) != len(manifest['files']):
            raise ValueError('Duplicate manifest path')
        self.verify = verify
        self.checked = {}

    def path(self, relative):
        path = _path(self.root, relative)
        expected = self.expected[relative]
        st = path.stat()
        signature = (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns)
        if st.st_size != expected['bytes']:
            raise ValueError('File size mismatch: ' + relative)
        if self.checked.get(relative) != signature:
            if self.verify:
                h = hashlib.sha256()
                with path.open('rb') as stream:
                    while block := stream.read(8 * 1024 * 1024):
                        h.update(block)
                if h.hexdigest() != expected['sha256']:
                    raise ValueError('File SHA256 mismatch: ' + relative)
            after = path.stat()
            if signature != (after.st_dev, after.st_ino, after.st_size, after.st_mtime_ns):
                raise ValueError('File changed while being checked: ' + relative)
            self.checked[relative] = signature
        return path

    def json(self, relative):
        return json.loads(self.path(relative).read_text())

    def safetensors(self, relative):
        from safetensors.torch import load_file
        path = self.path(relative)
        result = load_file(str(path), device='cpu')
        self.path(relative)
        return result

    def torch_payload(self, relative):
        import torch
        # Keep the same verified file descriptor for the accepted tensor payload.
        path = self.path(relative)
        with path.open('rb') as stream:
            value = torch.load(stream, map_location='cpu', weights_only=True)
        self.path(relative)
        return value


def _signature(model):
    return {name: (id(value), value.data_ptr(), value._version, tuple(value.shape), str(value.dtype))
            for name, value in model.named_parameters()}


def _audio_state(files, scale):
    if scale == '2B':
        return files.safetensors('modules/audio529.safetensors')
    if scale == '9B':
        return files.safetensors('modules/audio526.safetensors')
    index = files.json('modules/audio-subset.safetensors.index.json')['weight_map']
    state = {}
    for filename in sorted(set(index.values())):
        block = files.safetensors('modules/' + filename)
        if set(block) != {key for key, value in index.items() if value == filename}:
            raise ValueError('Native audio shard/index key mismatch')
        if state.keys() & block.keys():
            raise ValueError('Duplicate native audio tensor')
        state.update(block)
    if set(state) != set(index):
        raise ValueError('Native audio index mismatch')
    return state


def _frontend(llm, tokenizer, omni_config, state, scale, device):
    import torch
    from transformers.models.qwen3_omni_moe.modeling_qwen3_omni_moe import (
        Qwen3OmniMoeAudioEncoder, Qwen3OmniMoeAudioEncoderConfig,
    )
    from .audio_frontends import AudioConnector, AudioConnector9B, load_feature_extractor
    if scale == '9B':
        from .audio_encoding_9b import Qwen35Audio9BForCausalLM as AudioClass
        with torch.device('meta'):
            connector = AudioConnector9B(out_dim=llm.config.hidden_size)
        connector_count = 1
    else:
        from .audio_encoding_2b35b import Qwen35AudioForCausalLM as AudioClass
        connector = AudioConnector(dim=llm.config.hidden_size)
        connector_count = 4
    # The old private reference-checkpoint constructors are never invoked.
    audio = AudioClass.__new__(AudioClass)
    torch.nn.Module.__init__(audio)
    audio.llm = llm
    audio.tokenizer = tokenizer
    config = Qwen3OmniMoeAudioEncoderConfig(**{
        key: value for key, value in omni_config['thinker_config']['audio_config'].items()
        if not key.startswith('_')})
    audio.audio_tower = Qwen3OmniMoeAudioEncoder(config)
    audio.connector = connector
    tower = {key.removeprefix('audio_model.'): value for key, value in state.items()
             if key.startswith('audio_model.')}
    adapter = {key.removeprefix('connector.'): value for key, value in state.items()
               if key.startswith('connector.')}
    if len(tower) != 525 or len(adapter) != connector_count or len(state) != 525 + connector_count:
        raise ValueError('Unexpected native audio tensor set')
    audio.audio_tower.load_state_dict(tower, strict=True, assign=True)
    audio.connector.load_state_dict(adapter, strict=True, assign=True)
    audio.audio_tower.to(device=device)
    audio.connector.to(device=device)
    audio.fe = load_feature_extractor()
    for value in audio.parameters():
        value.requires_grad_(False)
    audio.eval()
    return audio


class IndexTranslateOmni:
    """One shared frozen LLM, with task-specific image and audio frontends."""

    @classmethod
    def from_pretrained(cls, model_dir, *, device_map=None, verify_files=True,
                        load_visual=True, load_zh_asr=True):
        import torch
        from transformers import AutoConfig, AutoModelForCausalLM, AutoTokenizer
        if importlib.metadata.version('transformers') != '5.6.0':
            raise RuntimeError('This native-format release requires transformers==5.6.0')
        self = cls()
        self.root = Path(model_dir).expanduser().resolve()
        self.files = _Files(self.root, verify_files)
        self.scale = self.files.json('release.json')['scale']
        if self.scale not in ('2B', '9B', '35B'):
            raise ValueError('Unknown release scale')
        self.config = self.files.json('assets/' + self.scale + '/runtime-config.json')
        language = self.root / 'language'
        # Authenticate every original language file, including the 15 inactive 9B keys.
        for rel in sorted(self.files.expected):
            if rel.startswith('language/'):
                self.files.path(rel)
        placement = device_map
        if placement is None:
            placement = {'': 0} if self.scale != '35B' else {
                'model.embed_tokens': 0, 'model.rotary_emb': 0,
                **{f'model.layers.{i}': i // 10 for i in range(40)},
                'model.norm': 3, 'lm_head': 3}
        kwargs = dict(dtype=torch.bfloat16, local_files_only=True, output_loading_info=True,
                      device_map=placement)
        if self.scale == '35B':
            from .language_serialization import NATIVE_KEY_MAPPING
            kwargs.update(key_mapping=NATIVE_KEY_MAPPING, experts_implementation='eager')
        causal_config = AutoConfig.from_pretrained(language, local_files_only=True)
        self.causal, info = AutoModelForCausalLM.from_pretrained(language, config=causal_config, **kwargs)
        if any(info.get(key) for key in ('missing_keys', 'mismatched_keys', 'error_msgs')):
            raise ValueError('Language loading mismatch')
        inactive = set(self.config['inactive_source_keys'])
        if set(info.get('unexpected_keys', [])) not in (set(), inactive):
            raise ValueError('Unexpected language keys')
        expected = {'2B': 321, '9B': 427, '35B': 693}[self.scale]
        if len(self.causal.state_dict()) != expected or len(dict(self.causal.named_parameters())) != expected:
            raise ValueError('Canonical language key count mismatch')
        if self.causal.__class__.__name__ != self.config['language_class']:
            raise ValueError('Unexpected native language class')
        if self.scale == '35B':
            from .language_serialization import validate_index
            index = self.files.json('language/model.safetensors.index.json')['weight_map']
            validate_index(index, set(self.causal.state_dict()), 'CONDITIONAL_LANGUAGE_ONLY')
            self.causal.set_experts_implementation('eager')
        elif self.scale == '9B':
            indexed = set(self.files.json('language/model.safetensors.index.json')['weight_map'])
            if indexed - set(self.causal.state_dict()) != inactive or set(self.causal.state_dict()) - indexed:
                raise ValueError('Original inactive language key set mismatch')
        for value in self.causal.parameters():
            value.requires_grad_(False)
        self.causal.eval()
        self._fixed = _signature(self.causal)
        self.tokenizer = AutoTokenizer.from_pretrained(language, local_files_only=True)
        self.device = self.causal.get_input_embeddings().weight.device
        omni = self.files.json('assets/' + self.scale + '/native-omni-config.json')
        self.audio = _frontend(self.causal, self.tokenizer, omni,
                               _audio_state(self.files, self.scale), self.scale, self.device)
        self.audio_rows = None
        if self.scale == '9B':
            from .audio_input_rows import AudioInputRows
            rows = self.files.safetensors('modules/audio-input-rows3.safetensors')
            if set(rows) != {'source_audio_input_rows'}:
                raise ValueError('Unexpected 9B independent input buffer file')
            self.audio_rows = AudioInputRows(self.causal.get_input_embeddings(),
                rows['source_audio_input_rows'], [248070, 248071, 248076],
                self.config['native_audio_input_rows'])
        self.zh_audio = self.zh_rows = None
        if self.scale == '35B' and load_zh_asr:
            self._load_zh(omni)
        self.model = self.processor = None
        self._processor_directory = None
        if load_visual:
            self._load_visual()
        self._lock = threading.Lock()
        self._assert_fixed()
        return self

    def _load_zh(self, omni):
        from .independent3_inference import from_saved_frontend
        audio = self.files.torch_payload('profiles/zh_asr/new-audio529.pt')
        front = self.files.torch_payload('profiles/zh_asr/independent-frontend3.pt')
        if audio['schema'] != 'NEW_AUDIO529_CANDIDATE_ONLY_V1' or front['schema'] != 'NEW_SEEDED_INDEPENDENT3_INPUTCONNECTOR_CANDIDATE_V1':
            raise ValueError('Unexpected independent Chinese ASR profile schema')
        if set(front['tensors']) != {'audio_start', 'audio_end', 'audio_pad'}:
            raise ValueError('Unexpected independent frontend keys')
        if {key: _tensor_record(value) for key, value in front['tensors'].items()} != front['records']:
            raise ValueError('Independent frontend content mismatch')
        self.zh_audio = _frontend(self.causal, self.tokenizer, omni, audio['audio529'], '35B', self.device)
        self.zh_rows = from_saved_frontend(self.causal.get_input_embeddings(),
                                           front['tensors'], front['initialization'])

    def _load_visual(self):
        import torch
        from transformers import AutoConfig, AutoProcessor
        image_dir = 'assets/' + self.scale + '/image_processor'
        self._processor_directory = tempfile.TemporaryDirectory(prefix='index-omni-processor-')
        processor_root = Path(self._processor_directory.name)
        for rel in self.files.expected:
            if rel.startswith(image_dir + '/'):
                shutil.copyfile(self.files.path(rel), processor_root / PurePosixPath(rel).name)
        # Own image template/configs take priority over language tokenizer metadata.
        for name in ('tokenizer.json', 'vocab.json', 'merges.txt', 'special_tokens_map.json',
                     'added_tokens.json', 'chat_template.jinja'):
            rel = 'language/' + name
            if rel in self.files.expected and not (processor_root / name).exists():
                (processor_root / name).symlink_to(self.files.path(rel))
        full = AutoConfig.from_pretrained(processor_root, local_files_only=True)
        if full.text_config.hidden_size != self.causal.config.hidden_size:
            raise ValueError('Image/language hidden size mismatch')
        module = importlib.import_module(self.causal.__class__.__module__)
        vision_class = getattr(module, self.config['vision_class'])
        visual = vision_class._from_config(full.vision_config)
        if any(value.dtype != torch.float32 for value in visual.parameters()):
            raise ValueError('Visual master must remain FP32')
        state = self.files.safetensors('modules/' + self.config['visual_file'])
        if len(state) != self.config['visual_count'] or any(value.dtype != torch.float32 for value in state.values()):
            raise ValueError('Unexpected visual tensor count/dtype')
        if not all(key.startswith('model.visual.') for key in state):
            raise ValueError('Unexpected visual namespace')
        local = {key.removeprefix('model.visual.'): value for key, value in state.items()}
        visual.load_state_dict(local, strict=True)
        visual.to(device=self.device)
        for value in visual.parameters():
            value.requires_grad_(False)
        visual.eval()
        full.text_config = copy.deepcopy(self.causal.config)
        if self.scale == '2B':
            from .image_view_2b import _make_conditional_view
            generation_dir = str(processor_root)
        else:
            from .image_view_large import _make_conditional_view
            generation_dir = str(self.root / 'language')
        self.model = _make_conditional_view(self.causal, full, visual, generation_dir)
        if self.scale == '35B':
            self.model.set_experts_implementation('eager')
            self.model.config._experts_implementation = 'eager'
            self.model.config.text_config._experts_implementation = 'eager'
            self.model.model.language_model.config._experts_implementation = 'eager'
            for child in self.model.modules():
                if child.__class__.__name__ == 'Qwen3_5MoeExperts':
                    child.config._experts_implementation = 'eager'
        self.processor = AutoProcessor.from_pretrained(processor_root, local_files_only=True,
                                                       min_pixels=65536, max_pixels=1048576)
        if self.processor.tokenizer.get_vocab() != self.tokenizer.get_vocab():
            raise ValueError('Image/language vocabulary mismatch')
        template = json.loads((processor_root / 'tokenizer_config.json').read_text())['chat_template']
        self.processor.tokenizer.chat_template = self.processor.chat_template = template

    def _assert_fixed(self):
        if _signature(self.causal) != self._fixed:
            raise RuntimeError('Frozen language parameters changed')
        if any(value.requires_grad or value.grad is not None for value in self.causal.parameters()):
            raise RuntimeError('Language graph must remain frozen')
        if self.model is not None and (self.model.model.language_model is not self.causal.model or
                                       self.model.lm_head is not self.causal.lm_head):
            raise RuntimeError('Image and audio must share one language graph')

    @contextlib.contextmanager
    def _call(self, rows=None):
        import torch
        with self._lock:
            self._assert_fixed()
            if self.model is not None:
                self.model.model.rope_deltas = None
            try:
                with torch.inference_mode():
                    with rows.audio_context() if rows is not None else contextlib.nullcontext():
                        yield
            finally:
                if self.model is not None:
                    self.model.model.rope_deltas = None
                self._assert_fixed()

    def audio_generate(self, user, wavs, *, task='en_asr'):
        """Native greedy 256-token audio decoding; 35B zh_asr selects its independent profile."""
        from .audio_generation import expand_prompt, generate_one
        if task not in ('zh_asr', 'en_asr', 'en_to_zh', 'zh_to_en'):
            raise ValueError('Unknown audio task')
        if not wavs or user.count('<audio>') != len(wavs):
            raise ValueError('Supply one <audio> placeholder per audio file')
        audio, rows, causal = self.audio, self.audio_rows, self.causal
        if self.scale == '35B' and task == 'zh_asr':
            if self.zh_audio is None:
                raise RuntimeError('The independent Chinese ASR profile was not loaded')
            from .zh_conditional_guard import _GuardedCausalView
            audio, rows = self.zh_audio, self.zh_rows
            scalar = dict(max_new_tokens=256, do_sample=False, temperature=None,
                          eos_token_id=[self.tokenizer.eos_token_id,
                                        self.tokenizer.convert_tokens_to_ids('<|im_end|>')],
                          pad_token_id=self.tokenizer.eos_token_id)
            causal = _GuardedCausalView(self.causal, {'raw': self.causal.generation_config.to_dict(),
                                                     'original_native_scalar_kwargs': scalar})
        view = SimpleNamespace(llm=causal, device=self.device, encode_audio=audio.encode_audio)
        with self._call(rows):
            prompt, embeddings = expand_prompt(view, self.tokenizer, user, wavs)
            return generate_one(view, self.tokenizer, prompt, embeddings, 256, 0.0)

    def image_generate(self, messages, *, max_new_tokens=4096):
        import torch
        from .processor_prompt_adapter import adapt_prompt_messages
        if self.model is None:
            raise RuntimeError('The image frontend was not loaded')
        formatted, _ = adapt_prompt_messages(messages)
        with self._call():
            inputs = self.processor.apply_chat_template(formatted, tokenize=True, return_dict=True,
                return_tensors='pt', add_generation_prompt=True, **self.config['image_template_kwargs'])
            inputs = {key: value.to(self.device) if hasattr(value, 'to') else value
                      for key, value in inputs.items()}
            prefix = inputs['input_ids'].shape[1]
            with torch.autocast('cuda', dtype=torch.bfloat16):
                result = self.model.generate(**inputs, max_new_tokens=max_new_tokens, do_sample=False,
                    num_beams=1, eos_token_id=[248044, 248046], pad_token_id=self.tokenizer.eos_token_id)
            tokens = result[0, prefix:]
            return self.processor.batch_decode([tokens], skip_special_tokens=True)[0]

    def text_generate(self, messages, *, max_new_tokens=4096):
        with self._call():
            inputs = self.tokenizer.apply_chat_template(messages, tokenize=True,
                return_dict=True, return_tensors='pt', add_generation_prompt=True)
            inputs = {key: value.to(self.device) for key, value in inputs.items()}
            result = self.causal.generate(**inputs, max_new_tokens=max_new_tokens, do_sample=False)
            return self.tokenizer.decode(result[0, inputs['input_ids'].shape[1]:], skip_special_tokens=True)
