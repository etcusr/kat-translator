"""CPU-only regression checks for honest translation benchmark records."""
import contextlib
import importlib.util
import io
import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[2] / 'scripts/research/mac-index-runtime/bench.py'
spec = importlib.util.spec_from_file_location('bench_candidate', SOURCE)
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


class Function:
    def __init__(self, fn): self.fn = fn
    def __call__(self, *args): return self.fn(*args)


class Metrics:
    def __init__(self):
        def read(out):
            for i, value in enumerate((100, 120, 150, 0, 80)): out[i] = value
            return 0
        self.kat_metrics = Function(read)


class FakeEngine:
    fail = False
    def __init__(self, _): self.closed = False
    def run(self, p, text, cancelled=None, on_partial=None):
        if self.fail and text.startswith('Case'):
            raise RuntimeError('synthetic request failure')
        cancelled = cancelled or (lambda: False)
        if cancelled(): return bench.timing_result(2, '', -1., 10, 0, .1, .2)
        if on_partial: on_partial('partial')
        if cancelled(): return bench.timing_result(2, '', -1., 10, 0, .1, .2, .02, 1)
        return bench.timing_result(0, 'translated: ' + text, .02, 10, 0, .1, .2, .02, 1)
    def close(self): self.closed = True


class Tests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        worker = self.root / 'shared/native/IndexMLX/index_mlx.py'
        worker.parent.mkdir(parents=True)
        worker.write_text('fixture only')
        self.model = self.root / 'model.bin'; self.model.write_bytes(b'fake model')
        self.metrics = self.root / 'metrics.dylib'; self.metrics.write_bytes(b'fake metrics')
        self.corpus = self.root / 'corpus.json'
        self.corpus.write_text(json.dumps({'cases': [dict(id=str(n), target='en', text='Case ' + str(n)) for n in range(6)]}))
        self.manifest = self.root / 'manifest.json'
        self.manifest.write_text(json.dumps({'model_sha256': bench.sha256(self.model)}))
        self.addCleanup(patch.stopall)
        patch.object(bench, 'ROOT', self.root).start()
        patch.object(bench, 'Mlx', FakeEngine).start()
        patch.object(bench.c, 'CDLL', lambda _: Metrics()).start()
        patch.object(bench.subprocess, 'check_output', lambda *a, **k: 'swap: 0').start()
        patch.object(bench, 'imported_runtime', lambda: {'versions': {'mlx': 'fake'}, 'import_origins': {}}).start()

    def run_cli(self, name='run', extra=()):
        output = self.root / (name + '.jsonl')
        args = ['--engine', 'mlx', '--label', name, '--output', str(output), '--model', str(self.model),
                '--metrics', str(self.metrics), '--corpus', str(self.corpus), '--repeats', '1',
                '--manifest', str(self.manifest), '--order-seed', '2101', *extra]
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            bench.main(args)
        return [json.loads(line) for line in output.read_text().splitlines()]

    def test_completed_manifest_and_matched_order(self):
        a = self.run_cli('B0'); b = self.run_cli('B1')
        self.assertEqual(a[0]['measured_orders'], b[0]['measured_orders'])
        self.assertEqual(a[0]['corpus_sha256'], bench.sha256(self.corpus))
        self.assertEqual(a[0]['manifest']['model_sha256'], bench.sha256(self.model))
        rows = [r for r in a if r['type'] == 'result']
        self.assertEqual(sum(r['warmup'] for r in rows), 2)
        self.assertEqual(sum(not r['warmup'] for r in rows), 6)
        self.assertTrue(all(r['thermal_valid'] for r in rows))
        self.assertEqual(a[-1]['type'], 'completed')
        self.assertEqual(a[1]['runtime']['versions']['mlx'], 'fake')

    def test_cancellation_rows_not_measurements(self):
        rows = self.run_cli(extra=['--limit', '1', '--check-cancel'])
        checks = [r for r in rows if r['type'] == 'check']
        self.assertEqual([r['name'] for r in checks], ['cancel_before_run', 'cancel_after_partial', 'reuse_after_cancel'])
        self.assertTrue(all(r['passed'] for r in checks))
        self.assertEqual(sum(r['type'] == 'result' for r in rows), 3)

    def test_failure_retains_rows_without_completed(self):
        with patch.object(FakeEngine, 'fail', True), self.assertRaisesRegex(RuntimeError, 'synthetic'):
            self.run_cli()
        rows = [json.loads(line) for line in (self.root/'run.jsonl').read_text().splitlines()]
        self.assertEqual(rows[-1]['type'], 'failed')
        self.assertEqual(rows[-1]['phase'], 'measured')
        self.assertNotIn('completed', [r['type'] for r in rows])

    def test_output_is_never_overwritten(self):
        self.run_cli(); before = (self.root/'run.jsonl').read_bytes()
        with self.assertRaises(FileExistsError): self.run_cli()
        self.assertEqual((self.root/'run.jsonl').read_bytes(), before)

    def test_case_selection_and_unknown_rejection(self):
        rows = self.run_cli(extra=['--case-ids', '1,4'])
        self.assertEqual(rows[0]['case_ids'], ['1', '4'])
        with self.assertRaises(SystemExit): self.run_cli('bad', ['--case-ids', 'missing'])
        self.assertFalse((self.root/'bad.jsonl').exists())

    def test_metrics_sampling_failure_cancels_and_fails(self):
        calls = 0
        class Engine:
            cancelled = False
            def cancel(self): self.cancelled = True
            def run(self, p, text, cancelled):
                deadline = time.monotonic() + 2
                while not cancelled() and time.monotonic() < deadline: time.sleep(.005)
                return {'code': 2}
        engine = Engine()
        def metrics():
            nonlocal calls
            calls += 1
            if calls > 1: raise RuntimeError('synthetic metrics loss')
            return {'footprint': 1, 'thermal': 0}
        with self.assertRaisesRegex(RuntimeError, 'Metrics sampler failed'):
            bench.sampled_run(engine, {'target': 'en', 'text': 'fixture'}, metrics)
        self.assertTrue(engine.cancelled)

    def test_thermal_invalid_is_preserved(self):
        r = bench.sampled_run(FakeEngine(None), {'target': 'en', 'text': 'fixture'},
                              lambda: {'footprint': 1, 'thermal': 2})
        self.assertFalse(r['thermal_valid'])

    def test_mlx_timers_and_first_useful_without_gpu(self):
        # Restore the actual wrapper class; instantiate without loading Engine.
        namespace = {'__name__': 'cpu_test', '__file__': str(SOURCE)}
        exec(compile(SOURCE.read_text(), str(SOURCE), 'exec'), namespace)
        wrapper = namespace['Mlx'].__new__(namespace['Mlx'])
        class Worker:
            def count(self, *a): return 12
            def run(self, p, text, suffix, cancelled, partial):
                partial('translation')
                return 0, 'translation', 0.
        wrapper.e = Worker()
        r = wrapper.run('prefix', 'text')
        self.assertEqual(r['code'], 0)
        self.assertEqual(r['partial_count'], 1)
        self.assertIsNotNone(r['first_useful_seconds'])
        self.assertAlmostEqual(r['total_seconds'], r['count_seconds'] + r['run_seconds'])
        self.assertEqual(r['seconds'], r['run_seconds'])


class SeriesValidationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        path = SOURCE.with_name('run_series.py')
        spec = importlib.util.spec_from_file_location('translation_series_test', path)
        cls.series = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.series)

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.output = Path(self.temp.name) / 'result.jsonl'
        self.valid = dict(type='result', id='one', pass_number=1, warmup=False,
                          code=0, output='Translation', thermal_valid=True, total_seconds=.1)

    def write(self, rows):
        self.output.write_text(''.join(json.dumps(row) + '\n' for row in rows))

    def test_partial_or_invalid_series_is_rejected(self):
        invalid = [dict(self.valid, output=''), dict(self.valid, thermal_valid=None),
                   dict(self.valid, total_seconds=None), dict(self.valid, total_seconds=-1)]
        for row in invalid:
            with self.subTest(row=row):
                self.write([row, {'type': 'completed'}])
                with self.assertRaises(ValueError):
                    self.series.validate_result(self.output, ['one'])
        self.write([self.valid, {'type': 'completed'}])
        with self.assertRaises(ValueError):
            self.series.validate_result(self.output, ['one', 'missing'])
        self.write([self.valid, {'type': 'check', 'passed': False}, {'type': 'completed'}])
        with self.assertRaises(ValueError):
            self.series.validate_result(self.output, ['one'])

    def test_skips_require_predeclared_input_limit(self):
        skipped = dict(type='skipped', id='two', pass_number=1, warmup=False,
                       reason='input_limit', prompt_tokens=500, thermal_valid=True, code=1)
        self.write([self.valid, skipped, {'type': 'completed'}])
        with self.assertRaises(ValueError):
            self.series.validate_result(self.output, ['one', 'two'])
        result = self.series.validate_result(self.output, ['one', 'two'],
            allowed_skips={'two': {'reason': 'input_limit', 'min_prompt_tokens': 481}})
        self.assertEqual(result['measured_results'], 1)
        self.assertEqual(result['skipped_results'], 1)
        skipped['prompt_tokens'] = 480
        self.write([self.valid, skipped, {'type': 'completed'}])
        with self.assertRaises(ValueError):
            self.series.validate_result(self.output, ['one', 'two'],
                allowed_skips={'two': {'reason': 'input_limit', 'min_prompt_tokens': 481}})


if __name__ == '__main__': unittest.main()
