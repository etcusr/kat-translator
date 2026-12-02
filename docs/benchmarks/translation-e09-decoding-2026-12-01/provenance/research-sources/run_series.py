#!/usr/bin/env python3
"""Run an explicit research schedule sequentially with deadlines and durable receipts.

No package installation, model download, or global environment changes. Each entry
provides an argv array and a small environment override. Result JSONL files are
written by the selected benchmark; this runner owns only its new output directory.
"""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def save(path, value):
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + '\n')
    temporary.replace(path)


def validate_result(path, expected_ids=None, expected_passes=1, allowed_skips=None, time_key=None):
    rows = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    if not rows or rows[-1].get('type') != 'completed':
        raise ValueError('Benchmark did not record completed')
    if any(row.get('type') == 'failed' for row in rows):
        raise ValueError('Benchmark contains a failed record')
    if any(row.get('passed') is not True for row in rows if row.get('type') in ('check', 'validation')):
        raise ValueError('Benchmark contains an unsuccessful functional check')
    accounted = [row for row in rows if row.get('type') in ('result', 'skipped') and not row.get('warmup')]
    measured = [row for row in accounted if row.get('type') == 'result']
    keys = [(row.get('pass_number'), row.get('id')) for row in accounted]
    if len(keys) != len(set(keys)):
        raise ValueError('Duplicate measured case ID within a pass')
    if not measured:
        raise ValueError('No measured results')
    if expected_ids is not None:
        expected = {(number, identifier) for number in range(1, expected_passes + 1)
                    for identifier in expected_ids}
        if set(keys) != expected:
            raise ValueError('Missing or unexpected measured case IDs/passes')
    if any(row.get('code') != 0 for row in measured):
        raise ValueError('A measured result has a nonzero return code')
    if any(row.get('thermal_valid') is not True for row in accounted):
        raise ValueError('A measured result is thermally invalid')
    allowed_skips = allowed_skips or {}
    for row in accounted:
        if row['type'] == 'skipped':
            expected_skip = allowed_skips.get(row['id'])
            if not expected_skip or row.get('reason') != expected_skip.get('reason'):
                raise ValueError('An unexpected case was skipped')
            count = row.get('prompt_tokens')
            if row.get('reason') != 'input_limit' or type(count) is not int or count < expected_skip['min_prompt_tokens']:
                raise ValueError('A skipped case lacks its preverified input-limit evidence')
        else:
            if not isinstance(row.get('output'), str) or not row['output'].strip():
                raise ValueError('An empty output was marked successful')
            metric = time_key or ('total_seconds' if 'total_seconds' in row else 'request_seconds')
            value = row.get(metric)
            if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
                raise ValueError('Missing or invalid elapsed time')
    return {'measured_results': len(measured), 'skipped_results': len(accounted) - len(measured),
            'jsonl_sha256': sha(path)}


def run_schedule(config_path, output):
    config = json.loads(config_path.read_text())
    runs = config['runs']
    identifiers = [run['id'] for run in runs]
    if not runs or len(set(identifiers)) != len(identifiers):
        raise ValueError('Empty schedule or duplicate run IDs')
    result_paths = [Path(run['result']) for run in runs]
    if any(not path.is_absolute() for path in result_paths):
        raise ValueError('Result paths must be absolute')
    if len({str(path.resolve()) for path in result_paths}) != len(result_paths):
        raise ValueError('Duplicate result paths')
    for run in runs:
        if not re.fullmatch(r'[A-Za-z0-9._-]+', run['id']):
            raise ValueError('Unsafe run ID')
        if not isinstance(run['argv'], list) or not all(isinstance(s, str) for s in run['argv']):
            raise ValueError('argv must be a string array')
        if run.get('timeout_seconds', 600) <= 0:
            raise ValueError('Invalid timeout')
        expected = run.get('expected_ids')
        if not isinstance(expected, list) or not expected or len(set(expected)) != len(expected):
            raise ValueError('Each run needs unique expected case IDs')
        if type(run.get('expected_passes', 1)) is not int or run.get('expected_passes', 1) < 1:
            raise ValueError('Invalid expected pass count')
        if set(run.get('allowed_skips', {})) - set(expected):
            raise ValueError('Skip allowlist contains unknown case IDs')
        if Path(run['result']).exists():
            raise FileExistsError('Refusing to overwrite benchmark result: ' + run['result'])
    output.mkdir(parents=True, exist_ok=False)
    save(output / 'schedule.json', config)
    state = {'schema': 1, 'config_sha256': sha(config_path), 'runner_sha256': sha(Path(__file__)),
             'started': time.time(), 'status': 'running', 'runs': []}
    save(output / 'state.json', state)
    for run in runs:
        receipt = {'id': run['id'], 'variant': run.get('variant'), 'started': time.time(),
                   'status': 'running', 'result': run['result']}
        state['runs'].append(receipt)
        save(output / 'state.json', state)
        print(json.dumps({'event': 'start', 'id': run['id']}), flush=True)
        env = dict(os.environ)
        env.update(config.get('environment', {}))
        env.update(run.get('environment', {}))
        proc = None
        try:
            with (output / (run['id'] + '.stdout.log')).open('x') as stdout, \
                    (output / (run['id'] + '.stderr.log')).open('x') as stderr:
                proc = subprocess.Popen(run['argv'], cwd=config.get('cwd'), env=env,
                                        stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                                        start_new_session=True)
                receipt['pid'] = proc.pid
                save(output / 'state.json', state)
                try:
                    code = proc.wait(timeout=run.get('timeout_seconds', 600))
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGTERM)
                    try:
                        proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(proc.pid, signal.SIGKILL)
                        proc.wait()
                    raise TimeoutError('Benchmark exceeded its deadline')
                receipt['exit_code'] = code
                if code:
                    raise RuntimeError('Benchmark exited with code ' + str(code))
            receipt.update(validate_result(Path(run['result']), run.get('expected_ids'),
                                           run.get('expected_passes', 1), run.get('allowed_skips'),
                                           run.get('time_key')))
            receipt['status'] = 'completed_with_skips' if receipt['skipped_results'] else 'completed'
        except BaseException as error:
            if proc is not None and proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    proc.wait()
            receipt.update(status='failed', error_type=type(error).__name__, error=str(error))
            state['status'] = 'failed'
            raise
        finally:
            receipt['finished'] = time.time()
            receipt['elapsed_seconds'] = receipt['finished'] - receipt['started']
            save(output / 'state.json', state)
            print(json.dumps({'event': receipt['status'], 'id': run['id']}), flush=True)
    status = 'completed_with_skips' if any(r['skipped_results'] for r in state['runs']) else 'completed'
    state.update(status=status, finished=time.time())
    save(output / 'state.json', state)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', required=True, type=Path)
    parser.add_argument('--output-dir', required=True, type=Path)
    args = parser.parse_args()
    run_schedule(args.config, args.output_dir)


if __name__ == '__main__':
    main()
