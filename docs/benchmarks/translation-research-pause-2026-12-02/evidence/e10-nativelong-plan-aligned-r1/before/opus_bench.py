#!/usr/bin/env python3
"""Isolated OPUS single-request benchmark; no app, downloads or model writes.

CPU calls the production C ABI. MPS imports the production opus_gpu.Engine with
the caller's frozen OpusPython PYTHONPATH. Each language direction gets a warmup
(two for the RU/EN corpus). Inputs over 480 tokens are recorded as skipped, never
truncated or silently segmented. This is not app segmentation/UI/voice acceptance.
--manifest is an external, precomputed verification record: weights are not hashed
here. Small runner/runtime/corpus artifacts are hashed before model loading.
Optional CPU --direction-map: {"ru-de":{"direction":"zle-de","marker":""}}.
"""
import argparse
import ctypes as c
import hashlib
import importlib.metadata
import importlib.util
import json
import math
import os
from pathlib import Path
import platform
import random
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[3]
LIMIT = 480
METRIC_KEYS = ("footprint", "resident", "resident_process_peak", "thermal", "metal_allocated")


def small_artifact(path):
    path = Path(path).resolve()
    size = path.stat().st_size
    if not path.is_file() or size > 64 * 1024 * 1024:
        raise ValueError("Expected a small artifact, not model weights: " + str(path))
    return dict(path=str(path), bytes=size, sha256=hashlib.sha256(path.read_bytes()).hexdigest())


class Metrics:
    def __init__(self, path):
        self.lib = c.CDLL(str(path.resolve()))
        self.lib.kat_metrics.argtypes = [c.POINTER(c.c_double)]
        self.lib.kat_metrics.restype = c.c_int

    def snapshot(self):
        values = (c.c_double * 5)()
        code = self.lib.kat_metrics(values)
        if code != 0 or any(not math.isfinite(v) or v < 0 for v in values):
            raise RuntimeError("Invalid memory/thermal metrics")
        result = dict(zip(METRIC_KEYS, map(int, values)))
        if result["thermal"] > 3:
            raise RuntimeError("Unknown thermal state")
        return result

    def cool(self):
        start = time.perf_counter()
        while self.snapshot()["thermal"] >= 2:
            if time.perf_counter() - start >= 600:
                raise RuntimeError("Thermal guard: serious/critical for 10 minutes")
            time.sleep(5)
        return time.perf_counter() - start


class Cpu:
    def __init__(self, model, library, direction_map):
        self.lib = L = c.CDLL(str(library.resolve()))
        ptr, txt, integer = c.c_void_p, c.c_char_p, c.c_int
        signatures = {
            "load": ([txt], ptr), "free": ([ptr], None),
            "flag_create": ([], ptr), "flag_cancel": ([ptr], None),
            "flag_free": ([ptr], None), "last_error": ([], txt),
            "count": ([ptr, txt, txt, txt], integer),
            "prepare": ([ptr, txt, txt, ptr], integer),
            "run": ([ptr, txt, txt, txt, ptr, txt, c.c_size_t], integer),
            "count_direction": ([ptr, txt, txt, txt], integer),
            "prepare_direction": ([ptr, txt, ptr], integer),
            "run_direction": ([ptr, txt, txt, txt, ptr, txt, c.c_size_t], integer),
        }
        for name, (args, ret) in signatures.items():
            fn = getattr(L, "ot_opus_" + name)
            fn.argtypes, fn.restype = args, ret
        self.context = L.ot_opus_load(str(model.resolve()).encode())
        if not self.context:
            raise RuntimeError("OPUS tokenizer/package load failed: " + self.error())
        self.direction_map, self.active, self.flag = direction_map, None, None

    def error(self):
        raw = self.lib.ot_opus_last_error()
        return raw.decode("utf-8", "replace")[:500] if raw else "unknown native error"

    def route(self, item):
        pair = item["source"] + "-" + item["target"]
        if self.direction_map is not None:
            entry = self.direction_map[pair]
            return entry["direction"], entry["marker"]
        group = lambda lang: "zle" if lang in ("ru", "uk", "be") else lang
        return group(item["source"]) + "-" + group(item["target"]), ""

    def begin(self):
        self.flag = self.lib.ot_opus_flag_create()
        if not self.flag:
            raise RuntimeError("Cancellation flag allocation failed")

    def end(self):
        if self.flag:
            self.lib.ot_opus_flag_free(self.flag)
            self.flag = None

    def cancel(self):
        self.lib.ot_opus_flag_cancel(self.flag)

    def count(self, item):
        args = (self.context, item["text"].encode())
        if self.direction_map is not None:
            return self.lib.ot_opus_count_direction(*args, *(x.encode() for x in self.route(item)))
        return self.lib.ot_opus_count(*args, item["source"].encode(), item["target"].encode())

    def prepare(self, item):
        direction, _ = self.route(item)
        changed = direction != self.active
        if self.direction_map is not None:
            code = self.lib.ot_opus_prepare_direction(self.context, direction.encode(), self.flag)
        else:
            code = self.lib.ot_opus_prepare(self.context, item["source"].encode(), item["target"].encode(), self.flag)
        if code == 0:
            self.active = direction
        return dict(code=code, direction=direction, model_loaded=changed and code == 0)

    def run(self, item):
        out = c.create_string_buffer(65536)
        args = (self.context, item["text"].encode())
        if self.direction_map is not None:
            code = self.lib.ot_opus_run_direction(*args, *(x.encode() for x in self.route(item)), self.flag, out, len(out))
        else:
            code = self.lib.ot_opus_run(*args, item["source"].encode(), item["target"].encode(), self.flag, out, len(out))
        return dict(code=code, output=out.value.decode("utf-8", "strict") if code == 0 else "",
                    error=self.error() if code < 0 else None)

    def close(self):
        self.end()
        if self.context:
            self.lib.ot_opus_free(self.context)
            self.context = None


class Mps:
    def __init__(self, model):
        worker = ROOT / "shared/native/OpusGPU/opus_gpu.py"
        spec = importlib.util.spec_from_file_location("kat_production_opus_gpu", worker)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.engine = module.Engine(str(model.resolve()))
        self.request_input = module.request_input

    def begin(self):
        self.engine.stopped = lambda: False

    def end(self):
        self.engine.stopped = lambda: False

    def cancel(self):
        self.engine.stopped = lambda: True

    def count(self, item):
        answer = self.engine.count(item)
        if answer.get("code") != 0:
            raise RuntimeError("Production tokenizer count failed")
        return answer["count"]

    def prepare(self, item):
        direction, _ = self.request_input(item["source"], item["target"], item["text"])
        loaded = direction not in self.engine.models
        self.engine.model_for(direction)
        self.engine.torch.mps.synchronize()
        return dict(code=0, direction=direction, model_loaded=loaded)

    def run(self, item):
        answer = self.engine.run(item)
        self.engine.torch.mps.synchronize()
        if answer.get("code") == 0 and (answer.get("device") != "mps:0" or answer.get("precision") != "float16"):
            raise RuntimeError("Unexpected MPS device/precision")
        return dict(code=answer.get("code", -1), output=answer.get("text", ""))

    def close(self):
        self.engine.models.clear()
        self.engine.torch.mps.synchronize()
        self.engine.torch.mps.empty_cache()


def request(engine, item, pre_cancel=False):
    start = time.perf_counter()
    result = dict(count_seconds=None, prepare_seconds=None, run_seconds=None,
                  first_token_seconds=None, output="")
    engine.begin()
    try:
        t = time.perf_counter()
        count = engine.count(item)
        result.update(count_seconds=time.perf_counter() - t, prompt_tokens=count)
        if not isinstance(count, int) or count <= 0:
            raise RuntimeError("Invalid token count")
        if count > LIMIT:
            result.update(type="skipped", reason="input_limit", code=1)
        else:
            t = time.perf_counter()
            prepared = engine.prepare(item)
            result.update(prepare_seconds=time.perf_counter() - t, **prepared)
            if prepared["code"] != 0:
                raise RuntimeError("Model preparation failed with code " + str(prepared["code"]))
            if pre_cancel:
                engine.cancel()
            t = time.perf_counter()
            answer = engine.run(item)
            result.update(type="result", run_seconds=time.perf_counter() - t, **answer)
    finally:
        engine.end()
    result["seconds"] = result["request_seconds"] = time.perf_counter() - start
    return result


def measured(metrics, operation):
    waited = metrics.cool()
    samples, errors, stop = [metrics.snapshot()], [], threading.Event()

    def sample():
        try:
            while not stop.wait(0.1):
                samples.append(metrics.snapshot())
        except Exception as error:
            errors.append(str(error))

    thread = threading.Thread(target=sample, daemon=True)
    thread.start()
    try:
        result = operation()
    finally:
        stop.set()
        thread.join()
    samples.append(metrics.snapshot())
    if errors:
        raise RuntimeError("Metrics sampler failed: " + errors[0])
    peak = {key: max(s[key] for s in samples) for key in METRIC_KEYS}
    result.update(thermal_wait_seconds=waited, memory_before=samples[0], memory_after=samples[-1],
                  memory_peak=peak, memory_samples=len(samples), thermal_valid=peak["thermal"] < 2)
    return result


def warmups(cases):
    fixed = {("ru", "en"): "Спасибо за помощь. До встречи завтра.",
             ("en", "ru"): "Thank you for your help. See you tomorrow."}
    result = []
    for source, target in sorted({(x["source"], x["target"]) for x in cases}):
        candidates = [x for x in cases if (x["source"], x["target"]) == (source, target)]
        text = fixed.get((source, target), min(candidates, key=lambda x: len(x["text"]))["text"])
        result.append(dict(id="warm-" + source + "-" + target, source=source, target=target, text=text))
    return result


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--engine", choices=("cpu", "mps"), required=True)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--library", type=Path)
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--corpus", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--repeats", type=int, default=2)
    parser.add_argument("--order-seed", type=int, default=2100)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--direction-map", type=Path)
    args = parser.parse_args(argv)
    if args.repeats < 1 or not args.model.is_dir():
        parser.error("Require repeats >= 1 and an existing model directory")
    if args.engine == "cpu" and args.library is None:
        parser.error("CPU requires --library")
    if args.engine == "mps" and (args.library or args.direction_map):
        parser.error("MPS uses the production worker and legacy directions, not --library/--direction-map")
    cases = json.loads(args.corpus.read_text())["cases"]
    if not cases or len({x["id"] for x in cases}) != len(cases):
        raise ValueError("Corpus must contain nonempty, unique case ids")
    for item in cases:
        if any(not isinstance(item.get(k), str) or not item[k] or "\0" in item[k] for k in ("id", "source", "target", "text")):
            raise ValueError("Invalid corpus fields")
    direction_map = json.loads(args.direction_map.read_text()) if args.direction_map else None
    if direction_map is not None:
        for item in cases:
            entry = direction_map[item["source"] + "-" + item["target"]]
            if not isinstance(entry.get("direction"), str) or "-" not in entry["direction"] or any(x in entry["direction"] for x in ("/", "\\", "\0")) or not isinstance(entry.get("marker"), str) or "\0" in entry["marker"]:
                raise ValueError("Invalid direction map")
    artifacts = {name: small_artifact(path) for name, path in {
        "runner": Path(__file__), "corpus": args.corpus, "metrics": args.metrics,
        "manifest": args.manifest, "worker": ROOT / "shared/native/OpusGPU/opus_gpu.py",
        "native_source": ROOT / "shared/native/OpusRuntime/OpusRuntime.cpp",
    }.items()}
    if args.library:
        artifacts["library"] = small_artifact(args.library)
    if args.direction_map:
        artifacts["direction_map"] = small_artifact(args.direction_map)
    manifest = json.loads(args.manifest.read_text())
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("x") as output:
        def save(row):
            output.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            output.flush()

        engine = None
        current = None
        try:
            metrics = Metrics(args.metrics)
            warm = warmups(cases)
            save(dict(type="metadata", schema_version=1, engine=args.engine, label=args.label,
                      model=str(args.model.resolve()), artifacts=artifacts, external_manifest=manifest,
                      weights_hashed_by_runner=False, corpus_cases=len(cases), repeats=args.repeats,
                      order_seed=args.order_seed, warmups=len(warm), started=time.time(),
                      python=sys.version, os=platform.system(), os_version=platform.release(), machine=platform.machine(),
                      swap=subprocess.check_output(["sysctl", "vm.swapusage"], text=True).strip(),
                      settings=dict(beam=5, input_limit=480, output_limit=512, threads=4,
                                    device="cpu" if args.engine == "cpu" else "mps", precision="int8_float32" if args.engine == "cpu" else "float16"),
                      timing_scope="single request: count + prepare/direction loading + run; no segmentation/UI/ASR/TTS",
                      ttft_available=False, memory_sampling_seconds=0.1,
                      memory_notes="sampled peaks; process lifetime RSS high-water; Metal bytes are not additive to footprint/RSS",
                      retention="one direction" if args.engine == "cpu" else "both directions after warmup",
                      checks_excluded_from_performance=True, metrics=metrics.snapshot()))
            waited = metrics.cool()
            started = time.perf_counter()
            engine = Cpu(args.model, args.library, direction_map) if args.engine == "cpu" else Mps(args.model)
            initialized = time.perf_counter() - started
            versions = {}
            if args.engine == "mps":
                for name in ("torch", "transformers", "sentencepiece", "sacremoses", "tokenizers"):
                    versions[name] = importlib.metadata.version(name)
            save(dict(type="loaded", seconds=initialized, versions=versions,
                      env={name: os.environ.get(name) for name in ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE", "PYTORCH_ENABLE_MPS_FALLBACK", "PYTORCH_MPS_FAST_MATH", "PYTHONNOUSERSITE")},
                      meaning="engine/tokenizer initialization; model weights load lazily in prepare",
                      thermal_wait_seconds=waited, metrics=metrics.snapshot()))
            successful, skipped = 0, 0
            for rep in range(args.repeats + 1):
                order = warm if rep == 0 else list(cases)
                if rep:
                    random.Random(args.order_seed + rep).shuffle(order)
                for item in order:
                    current = dict(id=item["id"], pass_number=rep, warmup=rep == 0)
                    result = measured(metrics, lambda: request(engine, item))
                    result.update(**current, source=item["source"], target=item["target"])
                    valid = result["thermal_valid"] and (result["type"] == "skipped" or (result["code"] == 0 and bool(result["output"].strip())))
                    result["include_in_performance"] = bool(rep and result["type"] == "result" and valid)
                    save(result)
                    print(args.label, rep, item["id"], result["type"], round(result["seconds"], 4), flush=True)
                    if not valid or (rep == 0 and result["type"] == "skipped"):
                        raise RuntimeError("Request/thermal validation failed: " + item["id"] + " code=" + str(result["code"]))
                    if rep:
                        skipped += result["type"] == "skipped"
                        successful += result["type"] == "result"
            for name, cancelled in (("pre_cancel_before_run", True), ("short_recovery", False)):
                current = dict(validation=name)
                result = measured(metrics, lambda: request(engine, warm[0], pre_cancel=cancelled))
                passed = result["thermal_valid"] and result["code"] == (2 if cancelled else 0) and (cancelled or bool(result["output"].strip()))
                result.update(type="validation", name=name, passed=passed, include_in_performance=False,
                              scope="direct engine pre-cancel/recovery only; not mid-decode, IPC or UI progress")
                save(result)
                if not passed:
                    raise RuntimeError("Validation failed: " + name)
            current = None
            engine.close()
            engine = None
            save(dict(type="completed", finished=time.time(), successful_measured_requests=successful,
                      skipped_measured_requests=skipped, expected_measured_requests=len(cases) * args.repeats,
                      metrics=metrics.snapshot(), swap=subprocess.check_output(["sysctl", "vm.swapusage"], text=True).strip()))
        except BaseException as error:
            save(dict(type="failed", error_type=type(error).__name__, error=str(error), current=current, finished=time.time()))
            raise
        finally:
            if engine is not None:
                engine.close()


if __name__ == "__main__":
    main()
