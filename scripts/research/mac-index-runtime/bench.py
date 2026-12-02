#!/usr/bin/env python3
"""Isolated Mac Index comparison; the same harness serves baseline and candidate.

Two saved warmups precede deterministic measured passes. A fresh process measures
load/first-use separately, not a cold filesystem cache. Full outputs are retained.
Use explicit Python import paths and a preverified manifest; no downloads occur.
"""
import argparse
import ctypes as c
import hashlib
import importlib.metadata
import json
import math
import os
import platform
import random
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SUFFIX = '<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n'
WARM = [dict(id='warm-ru-en', text='Спасибо за помощь. До встречи завтра.', target='en'),
        dict(id='warm-en-ru', text='Thank you for your help. See you tomorrow.', target='ru')]


def prefix(target):
    return '<|im_start|>user\n请将以下文本翻译为' + {'en': '英语', 'ru': '俄语'}[target] + '，直接输出翻译结果，不要进行任何解释。\n\n'


HY_MT3_BOS = '<｜hy_begin▁of▁sentence｜>'
HY_MT3_USER = '<｜hy_User｜>'
HY_MT3_ASSISTANT = '<｜hy_Assistant｜>'
HY_MT3_EOS = '<｜hy_place▁holder▁no▁2｜>'
HY_MT3_7B_BOS = '<|startoftext|>'
HY_MT3_7B_SUFFIX = '<|extra_0|>'
HY_MT3_7B_EOS = '<|eos|>'
HY_PROFILES = ('hymt3', 'hymt3-7b')
HY_MT3_INSTRUCTION = ('Translate the following text into {language}. Note that you should only '
                     'output the translated result without any additional explanation:\n\n')


def prompt_parts(target, text, profile='index'):
    """Keep source text in the native controls=False segment, including lookalike tokens."""
    if profile == 'index':
        return prefix(target), text, SUFFIX
    if profile not in HY_PROFILES:
        raise ValueError('Unknown prompt profile: ' + profile)
    language = {'en': 'English', 'ru': 'Russian'}[target]
    # 7B has a different tokenizer/template from 1.8B; never infer by family name.
    if profile == 'hymt3-7b':
        return (HY_MT3_7B_BOS,
                HY_MT3_INSTRUCTION.format(language=language) + text, HY_MT3_7B_SUFFIX)
    # Instruction and source are one plain-text segment: no artificial BPE boundary.
    return (HY_MT3_BOS + HY_MT3_USER,
            HY_MT3_INSTRUCTION.format(language=language) + text, HY_MT3_ASSISTANT)


def prompt_metadata(profile):
    if profile == 'index':
        return dict(name='index', gguf_output_policy='legacy UTF-8 replacement and strip')
    if profile == 'hymt3-7b':
        return dict(name=profile, repository='tencent/Hy-MT3-7B',
                    revision='769b1a2c00af445807aa1b623a43f21549b9feae',
                    chat_template_sha256='788ac16c5d7bfefc28655928ad524c8f378a44cb24d24fb125d6a5859b167677',
                    instruction=HY_MT3_INSTRUCTION, target_names={'en': 'English', 'ru': 'Russian'},
                    prefix=HY_MT3_7B_BOS, suffix=HY_MT3_7B_SUFFIX,
                    expected_token_ids=dict(bos=127958, separator=127962, eos=127960),
                    expected_eos=HY_MT3_7B_EOS,
                    bos_policy='One explicit BOS; native llama_tokenize add_special=False',
                    eos_policy='No EOS in prompt; native llama_vocab_is_eog uses GGUF metadata',
                    sampler='Existing native greedy; recommended stochastic sampler is not applied',
                    output_policy='Strict UTF-8; output is stripped for parity, raw_output preserves all decoded text',
                    first_token_origin='Native prefill clock after tokenization/KV reset; not a callback or TTFA')
    if profile != 'hymt3':
        raise ValueError('Unknown prompt profile: ' + profile)
    return dict(name='hymt3', repository='tencent/Hy-MT3-1.8B',
                revision='3e6f986e50bc409f31168973183bf653b236174d',
                chat_template_sha256='b7491ec0e9c869dfce20f2176758099bf248d979dd05530ede99deb21698acee',
                instruction=HY_MT3_INSTRUCTION, target_names={'en': 'English', 'ru': 'Russian'},
                prefix=HY_MT3_BOS + HY_MT3_USER, suffix=HY_MT3_ASSISTANT,
                expected_token_ids=dict(bos=120000, user=120006, assistant=120007, eos=120020),
                expected_eos=HY_MT3_EOS,
                bos_policy='One explicit BOS; native llama_tokenize add_special=False',
                eos_policy='No EOS in prompt; native llama_vocab_is_eog uses GGUF metadata',
                sampler='Existing native greedy; recommended stochastic sampler is not applied',
                output_policy='Strict UTF-8; output is stripped for parity, raw_output preserves all decoded text',
                first_token_origin='Native prefill clock after tokenization/KV reset; not a callback or TTFA')


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def imported_runtime():
    versions = {}
    for name in ('mlx', 'mlx-lm', 'omlx', 'transformers', 'tokenizers'):
        try:
            versions[name] = importlib.metadata.version(name)
        except importlib.metadata.PackageNotFoundError:
            versions[name] = None
    origins = {}; module_versions = {}
    for name, module in list(sys.modules.items()):
        path = getattr(module, '__file__', None)
        if path and (name in ('index_mlx', 'mlx', 'mlx.core', 'mlx_lm', 'omlx') or
                     name.startswith('omlx.custom_kernels.')):
            version = getattr(module, '__version__', None)
            if isinstance(version, str):
                module_versions[name] = version
            path = Path(path).resolve()
            if path.is_file():
                origins[name] = dict(path=str(path), sha256=sha256(path))
            extension = getattr(module, '_ext', None)
            extension_path = getattr(extension, '__file__', None)
            if extension_path and Path(extension_path).is_file():
                extension_path = Path(extension_path).resolve()
                origins[name + '._ext'] = dict(path=str(extension_path), sha256=sha256(extension_path))
    return dict(versions=versions, module_versions=module_versions, import_origins=origins)


def timing_result(code, output, first, tokens, start, counted, finished, useful=None, partials=0):
    run = finished - counted
    return dict(code=code, output=output, seconds=run, run_seconds=run,
                count_seconds=counted-start, total_seconds=finished-start,
                first_token_seconds=first, first_useful_seconds=useful,
                partial_count=partials, prompt_tokens=tokens,
                output_chars=len(output), output_sha256=hashlib.sha256(output.encode()).hexdigest())


class Gguf:
    def __init__(self, library, model):
        L = self.lib = c.CDLL(str(library))
        L.ot_mt_load.argtypes = [c.c_char_p]; L.ot_mt_load.restype = c.c_void_p
        L.ot_mt_free.argtypes = [c.c_void_p]
        L.ot_mt_flag_create.restype = c.c_void_p; L.ot_mt_flag_free.argtypes = [c.c_void_p]
        L.ot_mt_flag_cancel.argtypes = [c.c_void_p]
        L.ot_mt_count.argtypes = [c.c_void_p, c.c_char_p, c.c_char_p, c.c_char_p]; L.ot_mt_count.restype = c.c_int
        L.ot_mt_run.argtypes = [c.c_void_p, c.c_char_p, c.c_char_p, c.c_char_p, c.c_void_p, c.c_char_p, c.c_size_t, c.POINTER(c.c_double)]
        L.ot_mt_run.restype = c.c_int
        self.h = L.ot_mt_load(str(model).encode())
        if not self.h:
            raise RuntimeError('GGUF load failed')
        self.flag = None
        self.flag_lock = threading.Lock()

    def cancel(self):
        with self.flag_lock:
            if self.flag:
                self.lib.ot_mt_flag_cancel(self.flag)

    def run(self, p, text, cancelled=None, *, suffix=SUFFIX, strict_output=False):
        start = time.perf_counter()
        parts = (p.encode(), text.encode(), suffix.encode())
        n = self.lib.ot_mt_count(self.h, *parts)
        counted = time.perf_counter()
        flag = self.lib.ot_mt_flag_create()
        if not flag:
            raise RuntimeError('Could not allocate cancellation flag')
        out = c.create_string_buffer(65536); first = c.c_double(-1)
        with self.flag_lock:
            self.flag = flag
            if cancelled is not None and cancelled():
                self.lib.ot_mt_flag_cancel(flag)
        try:
            code = self.lib.ot_mt_run(self.h, *parts, flag, out, len(out), c.byref(first))
        finally:
            with self.flag_lock:
                self.flag = None
                self.lib.ot_mt_flag_free(flag)
        finished = time.perf_counter()
        raw = out.value.decode('utf-8', 'strict' if strict_output else 'replace')
        result = timing_result(code, raw.strip(), first.value, n, start, counted, finished)
        if strict_output:
            result.update(raw_output=raw, raw_output_sha256=hashlib.sha256(raw.encode('utf-8')).hexdigest())
        return result

    def close(self):
        self.lib.ot_mt_free(self.h)


class Mlx:
    def __init__(self, model):
        # Dependencies come from --python-path/PYTHONPATH, never a stale venv path.
        sys.path.insert(0, str(ROOT / 'shared/native/IndexMLX'))
        from index_mlx import Engine
        self.e = Engine(str(model))

    def run(self, p, text, cancelled=None, on_partial=None):
        start = time.perf_counter()
        n = self.e.count(p, text, SUFFIX)
        counted = time.perf_counter(); useful = None; partials = 0

        def partial(value):
            nonlocal useful, partials
            if value:
                if useful is None:
                    useful = time.perf_counter() - counted
                partials += 1
                if on_partial is not None:
                    on_partial(value)

        code, out, first = self.e.run(p, text, SUFFIX, cancelled or (lambda: False), partial)
        finished = time.perf_counter()
        return timing_result(code, out, first, n, start, counted, finished, useful, partials)

    def close(self):
        self.e.close()


def sampled_run(engine, item, metrics, prompt_profile='index'):
    samples = [metrics()]; errors = []; failed = threading.Event(); stop = threading.Event()

    def sample():
        while not stop.wait(.1):
            try:
                samples.append(metrics())
            except Exception as error:
                errors.append(error); failed.set()
                if hasattr(engine, 'cancel'):
                    engine.cancel()
                return

    thread = threading.Thread(target=sample, daemon=True); thread.start()
    try:
        p, text, suffix = prompt_parts(item['target'], item['text'], prompt_profile)
        options = dict(cancelled=failed.is_set)
        if prompt_profile in HY_PROFILES:
            options.update(suffix=suffix, strict_output=True)
        result = engine.run(p, text, **options)
    finally:
        stop.set(); thread.join()
        if errors:
            error = RuntimeError('Metrics sampler failed: ' + str(errors[0]))
            error.last_metrics = samples[-1]
            error.sample_count = len(samples)
            raise error from errors[0]
        samples.append(metrics())
    result.update(metrics_before=samples[0], metrics_after=samples[-1], sample_count=len(samples),
                  memory_peak={k: max(s[k] for s in samples) for k in samples[0]},
                  thermal_valid=all(s['thermal'] < 2 for s in samples))
    return result


def check_cancel(engine, save, expected):
    """Separate functional checks, excluded from measured result rows."""
    item = WARM[0]
    pre = engine.run(prefix(item['target']), item['text'], cancelled=lambda: True)
    passed = pre['code'] == 2 and pre['output'] == ''
    save(dict(pre, type='check', name='cancel_before_run', passed=passed))
    if not passed:
        raise RuntimeError('Pre-cancel check failed')
    event = threading.Event(); requested = []; late = []

    def partial(_):
        if event.is_set():
            late.append(True)
        else:
            requested.append(time.perf_counter()); event.set()

    text = ('The shipment arrived on Tuesday. The first container has twelve boxes. '
            'Do not open the second container until the supervisor checks its label. '
            'The customer requested a written report with the weight of each package. '
            'If any label is missing, keep that package in the storage room. '
            'Send the final report tomorrow morning, after all checks are complete.')
    result = engine.run(prefix('ru'), text, cancelled=event.is_set, on_partial=partial)
    finished = time.perf_counter()
    passed = bool(requested) and result['code'] == 2 and result['output'] == '' and not late
    save(dict(result, type='check', name='cancel_after_partial', passed=passed,
              cancel_seconds=finished-requested[0] if requested else None,
              post_cancel_partials=len(late)))
    if not passed:
        raise RuntimeError('Mid-generation cancellation check failed')
    reuse = engine.run(prefix(item['target']), item['text'])
    passed = reuse['code'] == 0 and bool(reuse['output']) and reuse['output'] == expected
    save(dict(reuse, type='check', name='reuse_after_cancel', passed=passed,
              matches_first_warmup=reuse['output'] == expected))
    if not passed:
        raise RuntimeError('Reuse after cancellation differs from the same-run warmup')


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument('--engine', choices=['gguf', 'mlx'], required=True)
    parser.add_argument('--prompt-profile', choices=['index', *HY_PROFILES], default='index',
                        help='Model-specific GGUF greedy prompt: hymt3 (1.8B) or hymt3-7b')
    parser.add_argument('--label', required=True); parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--model', type=Path, required=True); parser.add_argument('--library', type=Path)
    parser.add_argument('--metrics', type=Path, required=True)
    parser.add_argument('--corpus', type=Path, default=ROOT / 'scripts/research/index-quantization/corpus.json')
    parser.add_argument('--repeats', type=int, default=2)
    parser.add_argument('--manifest', type=Path, help='Preverified model/environment JSON; embedded unchanged')
    parser.add_argument('--python-path', type=Path, action='append', default=[], help='Explicit dependency import directory; repeatable')
    parser.add_argument('--order-seed', type=int, help='First measured-pass seed; incremented per repeat')
    subset = parser.add_mutually_exclusive_group()
    subset.add_argument('--case-ids', nargs='+', help='Case IDs, separated by spaces or commas')
    subset.add_argument('--limit', type=int, help='Use the first N corpus cases for smoke checks')
    parser.add_argument('--check-cancel', action='store_true', help='MLX functional checks after all timed cases')
    a = parser.parse_args(argv)
    if a.repeats < 0 or (a.limit is not None and a.limit < 1):
        parser.error('repeats must be nonnegative and limit positive')
    if a.engine == 'gguf' and not a.library:
        parser.error('--library is required for gguf')
    if a.prompt_profile in HY_PROFILES and a.engine != 'gguf':
        parser.error('Hy profiles currently require the native GGUF greedy engine')
    if a.check_cancel and a.engine != 'mlx':
        parser.error('--check-cancel currently supports the MLX worker')
    for path in a.python_path:
        if not path.is_dir():
            parser.error('Python import directory does not exist: ' + str(path))
    sys.path[:0] = [str(path.resolve()) for path in a.python_path]
    corpus = json.loads(a.corpus.read_text()); cases = corpus['cases']
    ids = [item['id'] for item in cases]
    if not cases or any(not isinstance(key, str) or not key for key in ids) or len(set(ids)) != len(ids):
        parser.error('Corpus must have nonempty, unique case IDs')
    for item in cases:
        if item['target'] not in ('en', 'ru') or not isinstance(item['text'], str) or not item['text'].strip():
            parser.error('Invalid corpus case: ' + str(item['id']))
    if a.case_ids:
        chosen = [value for part in a.case_ids for value in part.split(',')]
        if len(set(chosen)) != len(chosen) or set(chosen) - set(ids):
            parser.error('case-ids must be unique known corpus IDs')
        cases = [item for item in cases if item['id'] in chosen]
    elif a.limit:
        cases = cases[:a.limit]
    manifest = json.loads(a.manifest.read_text()) if a.manifest else None
    if manifest is not None and not isinstance(manifest, dict):
        parser.error('manifest must be a JSON object')
    a.output.parent.mkdir(parents=True, exist_ok=True)
    with a.output.open('x') as stream:
        def save(data):
            stream.write(json.dumps(data, ensure_ascii=False, allow_nan=False) + '\n'); stream.flush()

        engine = None; phase = 'metadata'; current = None
        try:
            m = c.CDLL(str(a.metrics)); m.kat_metrics.argtypes = [c.POINTER(c.c_double)]; m.kat_metrics.restype = c.c_int

            def metrics():
                values = (c.c_double * 5)(); code = m.kat_metrics(values)
                if code != 0 or any(not math.isfinite(value) or value < 0 for value in values):
                    raise RuntimeError('Invalid native metrics: status ' + str(code))
                return dict(zip(['footprint', 'resident', 'resident_process_peak', 'thermal', 'metal_allocated'], map(int, values)))

            def swap():
                return subprocess.check_output(['sysctl', 'vm.swapusage'], text=True).strip()

            files = sorted(p for p in a.model.rglob('*') if p.is_file()) if a.model.is_dir() else [a.model]
            orders = []
            for rep in range(1, a.repeats + 1):
                order = list(cases); seed = a.order_seed + rep - 1 if a.order_seed is not None else 2100 + rep
                random.Random(seed).shuffle(order)
                orders.append(dict(seed=seed, ids=[item['id'] for item in order]))
            save(dict(type='metadata', schema_version=2, engine=a.engine, label=a.label,
                      prompt_profile=a.prompt_profile, prompt_spec=prompt_metadata(a.prompt_profile),
                      model=str(a.model), model_bytes=sum(p.stat().st_size for p in files),
                      library=str(a.library) if a.library else None,
                      library_sha256=sha256(a.library) if a.library else None,
                      metrics_sha256=sha256(a.metrics), script_sha256=sha256(__file__),
                      worker_sha256=sha256(ROOT/'shared/native/IndexMLX/index_mlx.py') if a.engine == 'mlx' else None,
                      corpus_sha256=sha256(a.corpus), corpus_cases=len(cases), corpus_total_cases=len(ids),
                      case_ids=[item['id'] for item in cases], repeats=a.repeats, measured_orders=orders,
                      manifest=manifest, manifest_sha256=sha256(a.manifest) if a.manifest else None,
                      python=sys.version, executable=sys.executable,
                      python_paths=[str(path.resolve()) for path in a.python_path],
                      system=dict(os=platform.mac_ver()[0], machine=platform.machine()),
                      partial_delivery=a.engine == 'mlx',
                      timing_origin='first_token/first_useful are run-relative; total includes count',
                      started=time.time(), swap=swap(), metrics=metrics(),
                      env={k: os.environ.get(k) for k in ['GGML_METAL_NO_RESIDENCY']}))
            phase = 'load'; start = time.perf_counter()
            engine = Gguf(a.library, a.model) if a.engine == 'gguf' else Mlx(a.model)
            loaded = time.perf_counter() - start
            save(dict(type='loaded', seconds=loaded, metrics=metrics(), swap=swap(),
                      runtime=imported_runtime() if a.engine == 'mlx' else None))
            first_warmup = None; by_id = {item['id']: item for item in cases}
            for rep in range(a.repeats + 1):
                order = WARM if rep == 0 else [by_id[key] for key in orders[rep-1]['ids']]
                for position, item in enumerate(order):
                    current = item['id']; phase = 'warmup' if rep == 0 else 'measured'
                    waited = 0
                    while metrics()['thermal'] >= 2 and waited < 600:
                        time.sleep(5); waited += 5
                    if metrics()['thermal'] >= 2:
                        raise RuntimeError('thermal guard: serious after 10 min')
                    result = sampled_run(engine, item, metrics, a.prompt_profile)
                    result.update(type='result', id=item['id'], target=item['target'], pass_number=rep,
                                  warmup=rep == 0, first_after_load=rep == 0 and position == 0,
                                  thermal_wait_seconds=waited)
                    save(result)
                    print(a.label, rep, item['id'], round(result['seconds'], 3), result['code'], flush=True)
                    if result['code'] != 0 or not result['output'].strip():
                        raise RuntimeError('decode failed or empty: ' + str(result['code']))
                    if rep == 0 and position == 0:
                        first_warmup = result['output']
            if a.check_cancel:
                phase = 'cancellation'; current = None
                check_cancel(engine, save, first_warmup)
            phase = 'close'; current = None
            engine.close(); engine = None
            save(dict(type='completed', finished=time.time(), metrics=metrics(), swap=swap()))
        except BaseException as error:
            save(dict(type='failed', phase=phase, id=current, error_type=type(error).__name__,
                      error=str(error), last_metrics=getattr(error, 'last_metrics', None),
                      sample_count=getattr(error, 'sample_count', None), finished=time.time()))
            raise
        finally:
            if engine is not None:
                engine.close()


if __name__ == '__main__':
    main()
