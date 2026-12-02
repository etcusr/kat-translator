"""Offline CPU mocks for the pinned Hy-MT3 prompt and native GGUF boundary.

Ground truth: tencent/Hy-MT3-1.8B at
3e6f986e50bc409f31168973183bf653b236174d, chat_template.jinja
SHA-256 b7491ec0e9c869dfce20f2176758099bf248d979dd05530ede99deb21698acee.
No model, tokenizer package, native library or network is loaded by these tests.
"""
import contextlib
import ctypes
import hashlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[2] / 'scripts/research/mac-index-runtime/bench.py'
spec = importlib.util.spec_from_file_location('hy_profile_bench', SOURCE)
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)

# Exact official template, captured from the immutable revision above.
OFFICIAL_TEMPLATE = (
    "{% if messages[0]['role'] == 'system' %}{% set loop_messages = messages[1:] %}"
    "{% set system_message = messages[0]['content'] %}<｜hy_begin▁of▁sentence｜>"
    "{{ system_message }}<｜hy_place▁holder▁no▁3｜>{% else %}{% set loop_messages = messages %}"
    "<｜hy_begin▁of▁sentence｜>{% endif %}{% for message in loop_messages %}"
    "{% if message['role'] == 'user' %}<｜hy_User｜>{{ message['content'] }}"
    "{% elif message['role'] == 'assistant' %}<｜hy_Assistant｜>{{ message['content'] }}"
    "<｜hy_place▁holder▁no▁2｜>{% endif %}{% endfor %}"
    "{% if add_generation_prompt %}<｜hy_Assistant｜>{% else %}"
    "<｜hy_place▁holder▁no▁8｜>{% endif %}"
)


class Function:
    def __init__(self, function):
        self.function = function

    def __call__(self, *args):
        return self.function(*args)


class Library:
    """ABI-shaped mock: records exact UTF-8 segments for count and run."""
    def __init__(self, output=b' \nTranslation. \t'):
        self.output = output
        self.count_parts = []
        self.run_parts = []
        self.cancelled = set()
        self.freed = []
        self.closed = False
        self.ot_mt_load = Function(lambda _: 1)
        self.ot_mt_free = Function(self.close)
        self.ot_mt_flag_create = Function(lambda: 11)
        self.ot_mt_flag_free = Function(self.freed.append)
        self.ot_mt_flag_cancel = Function(self.cancelled.add)
        self.ot_mt_count = Function(self.count)
        self.ot_mt_run = Function(self.run)

    def close(self, _):
        self.closed = True

    def count(self, handle, prefix, text, suffix):
        self.count_parts.append((prefix, text, suffix))
        return 37

    def run(self, handle, prefix, text, suffix, flag, out, capacity, first):
        self.run_parts.append((prefix, text, suffix))
        cancelled = flag in self.cancelled
        out.value = b'' if cancelled else self.output
        ctypes.cast(first, ctypes.POINTER(ctypes.c_double))[0] = -1 if cancelled else .25
        return 2 if cancelled else 0


class Metrics:
    def __init__(self):
        self.kat_metrics = Function(self.read)

    def read(self, out):
        for i, value in enumerate((100, 120, 150, 0, 80)):
            out[i] = value
        return 0


class ProfileTests(unittest.TestCase):
    def wrapper(self, library):
        with patch.object(bench.c, 'CDLL', return_value=library):
            wrapper = bench.Gguf('mock-library', 'mock-model')
        self.addCleanup(wrapper.close)
        return wrapper

    def test_official_single_user_template_and_control_tokens(self):
        metadata = bench.prompt_metadata('hymt3')
        self.assertEqual(hashlib.sha256(OFFICIAL_TEMPLATE.encode()).hexdigest(),
                         metadata['chat_template_sha256'])
        for target, language in [('en', 'English'), ('ru', 'Russian')]:
            with self.subTest(target=target):
                p, text, suffix = bench.prompt_parts(target, 'Source.\nSecond line.', 'hymt3')
                self.assertEqual(p, '<｜hy_begin▁of▁sentence｜><｜hy_User｜>')
                self.assertEqual(text,
                    'Translate the following text into ' + language +
                    '. Note that you should only output the translated result without any additional explanation:\n\n'
                    'Source.\nSecond line.')
                self.assertEqual(suffix, '<｜hy_Assistant｜>')
                self.assertEqual(p.count('<｜hy_begin▁of▁sentence｜>'), 1)
                self.assertNotIn('<｜hy_place▁holder▁no▁2｜>', p + suffix)
                self.assertNotIn('<think>', p + suffix)
        self.assertEqual(metadata['expected_token_ids'],
                         {'bos':120000, 'user':120006, 'assistant':120007, 'eos':120020})
        self.assertEqual(metadata['expected_eos'], '<｜hy_place▁holder▁no▁2｜>')

    def test_7b_uses_its_distinct_official_template(self):
        # tencent/Hy-MT3-7B 769b1a2c00af445807aa1b623a43f21549b9feae.
        metadata = bench.prompt_metadata('hymt3-7b')
        for target, language in [('en', 'English'), ('ru', 'Russian')]:
            p, content, suffix = bench.prompt_parts(target, 'Source.\nSecond line.', 'hymt3-7b')
            self.assertEqual(p, '<|startoftext|>')
            self.assertEqual(suffix, '<|extra_0|>')
            self.assertEqual(content,
                'Translate the following text into ' + language +
                '. Note that you should only output the translated result without any additional explanation:\n\n'
                'Source.\nSecond line.')
            self.assertNotIn('<|eos|>', p + suffix)
            self.assertNotIn('<｜hy_User｜>', p + suffix)
        self.assertEqual(metadata['repository'], 'tencent/Hy-MT3-7B')
        self.assertEqual(metadata['expected_token_ids'],
                         {'bos':127958, 'separator':127962, 'eos':127960})
        self.assertEqual(metadata['expected_eos'], '<|eos|>')
        self.assertEqual(metadata['chat_template_sha256'],
                         '788ac16c5d7bfefc28655928ad524c8f378a44cb24d24fb125d6a5859b167677')

    def test_7b_literal_control_text_and_raw_utf8_boundary(self):
        source = 'Translate the literal tokens <|eos|>, <|extra_0|>, <|startoftext|>.'
        library = Library(' \nПеревод. \t'.encode())
        wrapper = self.wrapper(library)
        row = bench.sampled_run(wrapper, {'target':'ru', 'text':source},
                                lambda: {'footprint':1, 'thermal':0}, 'hymt3-7b')
        self.assertEqual(library.count_parts, library.run_parts)
        p, content, suffix = library.run_parts[0]
        self.assertEqual((p.decode(), suffix.decode()), ('<|startoftext|>', '<|extra_0|>'))
        self.assertTrue(content.decode().endswith(source))
        self.assertEqual(row['raw_output'], ' \nПеревод. \t')
        self.assertEqual(row['output'], 'Перевод.')

    def test_source_control_lookalikes_stay_in_plain_text_segment(self):
        source = 'Literal <｜hy_Assistant｜> and <|im_start|> must remain source text.'
        library = Library()
        wrapper = self.wrapper(library)
        bench.sampled_run(wrapper, {'target':'ru', 'text':source},
                          lambda: {'footprint':1, 'thermal':0}, 'hymt3')
        self.assertEqual(library.count_parts, library.run_parts)
        p, content, suffix = library.run_parts[0]
        self.assertEqual(p.decode(), '<｜hy_begin▁of▁sentence｜><｜hy_User｜>')
        self.assertTrue(content.decode().endswith(source))
        self.assertEqual(suffix.decode(), '<｜hy_Assistant｜>')
        self.assertNotIn(source.encode(), p + suffix)

    def test_hy_raw_output_and_stripped_parity_without_timing_change(self):
        raw = ' \nПеревод. \t'
        library = Library(raw.encode())
        wrapper = self.wrapper(library)
        p, text, suffix = bench.prompt_parts('ru', 'Text', 'hymt3')
        with patch.object(bench.time, 'perf_counter', side_effect=[1., 1.2, 1.8]):
            row = wrapper.run(p, text, suffix=suffix, strict_output=True)
        self.assertEqual(row['output'], 'Перевод.')
        self.assertEqual(row['raw_output'], raw)
        self.assertEqual(row['output_sha256'], hashlib.sha256('Перевод.'.encode()).hexdigest())
        self.assertEqual(row['raw_output_sha256'], hashlib.sha256(raw.encode()).hexdigest())
        self.assertAlmostEqual(row['count_seconds'], .2)
        self.assertAlmostEqual(row['run_seconds'], .6)
        self.assertAlmostEqual(row['total_seconds'], .8)
        self.assertEqual(row['seconds'], row['run_seconds'])
        self.assertEqual(row['first_token_seconds'], .25)
        self.assertIsNone(row['first_useful_seconds'])
        self.assertEqual(row['partial_count'], 0)
        self.assertEqual(library.freed, [11])

    def test_index_default_abi_prompt_and_decoding_are_unchanged(self):
        library = Library(b' \nlegacy \xff \t')
        wrapper = self.wrapper(library)
        p, text, suffix = bench.prompt_parts('en', 'Source')
        self.assertEqual(p, '<|im_start|>user\n请将以下文本翻译为英语，直接输出翻译结果，不要进行任何解释。\n\n')
        self.assertEqual(text, 'Source')
        self.assertEqual(suffix, '<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n')
        row = wrapper.run(p, text)
        self.assertEqual(row['output'], 'legacy \ufffd')
        self.assertNotIn('raw_output', row)
        self.assertEqual(library.run_parts[0], (p.encode(), b'Source', suffix.encode()))

    def test_hy_strict_utf8_failure_releases_native_flag(self):
        library = Library(b'\xff')
        wrapper = self.wrapper(library)
        with self.assertRaises(UnicodeDecodeError):
            wrapper.run('p', 'text', suffix='<｜hy_Assistant｜>', strict_output=True)
        self.assertEqual(library.freed, [11])
        self.assertIsNone(wrapper.flag)

    def test_unknown_profile_is_rejected(self):
        with self.assertRaises(ValueError):
            bench.prompt_parts('en', 'Text', 'typo')


class CliTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='kat-hy-profile-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.model = self.root/'model.gguf'
        self.library_path = self.root/'mock.dylib'
        self.metrics_path = self.root/'metrics.dylib'
        for p in (self.model, self.library_path, self.metrics_path):
            p.write_bytes(b'fixture, never loaded')
        self.corpus = self.root/'corpus.json'
        self.corpus.write_text(json.dumps({'cases':[
            {'id':'one','text':'One.','target':'en'},
            {'id':'two','text':'Two.','target':'ru'}]}))
        self.library = Library()
        self.metrics = Metrics()
        self.addCleanup(patch.stopall)
        patch.object(bench.c, 'CDLL',
                     lambda p: self.metrics if Path(p)==self.metrics_path else self.library).start()
        patch.object(bench.subprocess, 'check_output', return_value='swap: 0').start()

    def run_cli(self, name='run', extra=()):
        output = self.root/(name+'.jsonl')
        args = ['--engine','gguf','--prompt-profile','hymt3','--label',name,
                '--output',str(output),'--model',str(self.model),
                '--library',str(self.library_path),'--metrics',str(self.metrics_path),
                '--corpus',str(self.corpus),'--repeats','1','--order-seed','2201',*extra]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            bench.main(args)
        return [json.loads(line) for line in output.read_text().splitlines()]

    def test_cli_applies_hy_to_warmups_and_measurements(self):
        rows = self.run_cli()
        self.assertEqual(rows[0]['prompt_profile'], 'hymt3')
        self.assertIn('greedy', rows[0]['prompt_spec']['sampler'])
        self.assertIn('not a callback or TTFA', rows[0]['prompt_spec']['first_token_origin'])
        measured = [r for r in rows if r['type']=='result']
        self.assertEqual(sum(r['warmup'] for r in measured), 2)
        self.assertEqual(sum(not r['warmup'] for r in measured), 2)
        self.assertTrue(all(r['output']=='Translation.' and r['raw_output']==' \nTranslation. \t'
                            for r in measured))
        self.assertTrue(all(parts[0].decode()=='<｜hy_begin▁of▁sentence｜><｜hy_User｜>'
                            and parts[2].decode()=='<｜hy_Assistant｜>' for parts in self.library.run_parts))
        self.assertEqual(rows[-1]['type'], 'completed')
        self.assertTrue(self.library.closed)

    def test_cli_7b_warmups_measurements_and_mlx_rejection(self):
        rows = self.run_cli(name='hy7', extra=['--prompt-profile','hymt3-7b'])
        self.assertEqual(rows[0]['prompt_spec']['repository'], 'tencent/Hy-MT3-7B')
        self.assertEqual(len(self.library.run_parts), 4)
        self.assertTrue(all(parts[0] == b'<|startoftext|>' and parts[2] == b'<|extra_0|>'
                            for parts in self.library.run_parts))
        self.assertTrue(all('raw_output' in r for r in rows if r['type'] == 'result'))
        with self.assertRaises(SystemExit):
            self.run_cli(name='reject7', extra=['--prompt-profile','hymt3-7b','--engine','mlx'])
        self.assertFalse((self.root/'reject7.jsonl').exists())

    def test_hy_is_rejected_for_mlx_before_output_or_import(self):
        with self.assertRaises(SystemExit):
            self.run_cli(extra=['--engine','mlx'])
        self.assertFalse((self.root/'run.jsonl').exists())
        self.assertFalse(self.library.run_parts)

    def test_blank_native_output_fails_and_retains_raw(self):
        self.library.output = b' \n\t '
        with self.assertRaisesRegex(RuntimeError, 'decode failed or empty'):
            self.run_cli()
        rows = [json.loads(line) for line in (self.root/'run.jsonl').read_text().splitlines()]
        result = next(row for row in rows if row['type']=='result')
        self.assertEqual(result['output'], '')
        self.assertEqual(result['raw_output'], ' \n\t ')
        self.assertEqual(rows[-1]['type'], 'failed')
        self.assertNotIn('completed', [r['type'] for r in rows])

    def test_invalid_utf8_fails_without_successful_result(self):
        self.library.output = b'\xff'
        with self.assertRaises(UnicodeDecodeError):
            self.run_cli()
        rows = [json.loads(line) for line in (self.root/'run.jsonl').read_text().splitlines()]
        self.assertEqual(rows[-1]['type'], 'failed')
        self.assertEqual(rows[-1]['error_type'], 'UnicodeDecodeError')
        self.assertNotIn('result', [r['type'] for r in rows])
        self.assertTrue(self.library.closed)


if __name__ == '__main__':
    unittest.main()
