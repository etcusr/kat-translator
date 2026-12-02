#!/usr/bin/env python3
"""E05 actual native production ABI confirmation, scalar4.6 vs bounded batch2."""
import argparse
import ctypes as c
import json
from pathlib import Path
import platform
import sys
import time

from ct2_bench import ordered, request, segments
from ct2_series import guard, sha
from opus_bench import Cpu, Metrics, measured, small_artifact, warmups


class NativeProduction(Cpu):
    def __init__(self, model, library, direction_map, mode):
        self.model = model.resolve()
        self.mode = mode
        self.load_count = 0
        self.context_creations = 1
        self.context_evictions = 0
        super().__init__(model, library, direction_map)
        if mode == "batch":
            fn = self.lib.ot_opus_run_batch_direction
            fn.argtypes = [c.c_void_p, c.POINTER(c.c_char_p), c.c_int, c.c_char_p,
                           c.c_char_p, c.c_void_p, c.POINTER(c.c_void_p),
                           c.POINTER(c.c_int), c.POINTER(c.c_int)]
            fn.restype = c.c_int

    def ensure_context(self):
        if self.context:
            return False
        self.context = self.lib.ot_opus_load(str(self.model).encode())
        if not self.context:
            raise RuntimeError("Tokenizer reload failed: " + self.error())
        self.context_creations += 1
        return True

    def info(self):
        return dict(device="cpu", effective_compute_type="int8_float32",
            compute_evidence="pinned CPU4.6 build/source and E04a validation; no new native info ABI",
            load_count=self.load_count, loaded=self.active is not None, direction=self.active,
            load_count_method="successful prepare route transitions per production source; not native trace telemetry",
            context_present=bool(self.context), implementation="production ot_opus_" + (
                "run_direction" if self.mode == "scalar" else "run_batch_direction"))

    def prepare(self, item):
        before = self.info()
        result = super().prepare(item)
        actual_loads = int(result["model_loaded"])
        self.load_count += actual_loads
        return dict(result, actual_loads=actual_loads, cache_hit=result["code"] == 0 and not actual_loads,
                    runtime_before=before, runtime_after=self.info())

    def raw_batch(self, items, capacities=None, sentinels=False):
        if self.mode != "batch":
            raise ValueError("Batch ABI not enabled")
        if len({self.route(item) for item in items}) != 1:
            raise ValueError("One exact native route required")
        n = len(items)
        capacities = capacities or [65536] * n
        if len(capacities) != n or any(not 1 <= value <= 65536 for value in capacities):
            raise ValueError("Safe probe capacities required")
        texts = (c.c_char_p * n)(*[item["text"].encode() for item in items])
        buffers = [c.create_string_buffer(size) for size in capacities]
        if sentinels:
            for buffer in buffers:
                buffer.raw = b"X" * (len(buffer) - 1) + b"\0"
        pointers = (c.c_void_p * n)(*[c.cast(buffer, c.c_void_p) for buffer in buffers])
        sizes = (c.c_int * n)(*capacities)
        codes = (c.c_int * n)(*([-777] * n))
        direction, marker = self.route(items[0])
        code = self.lib.ot_opus_run_batch_direction(
            self.context, texts, n, direction.encode(), marker.encode(), self.flag,
            pointers, sizes, codes)
        raw_outputs = [buffer.value.decode("utf-8", "strict") for buffer in buffers]
        return dict(code=code, outputs=[dict(id=item["id"], code=codes[index], output=raw_outputs[index])
                    for index, item in enumerate(items)],
                    error=self.error() if code < 0 else None)

    def batch(self, items, beam, token_budget, capacity=65536):
        if beam != 5 or token_budget != 960:
            raise ValueError("Fixed production profile required")
        if self.mode == "scalar":
            if len(items) != 1:
                raise ValueError("Scalar baseline receives exactly one input")
            result = super().run(items[0])
            return dict(code=result["code"] if result["code"] in (-1, 2) else 0,
                        outputs=[dict(id=items[0]["id"], **result)])
        if not 1 <= len(items) <= 2:
            raise ValueError("Production native batch maximum is two")
        result = self.raw_batch(items, [capacity] * len(items))
        if result["code"] in (2, -1) and any(x["output"] for x in result["outputs"]):
            raise RuntimeError("Failed batch published partial output")
        return result

    def unload(self):
        self.end()
        if self.context:
            self.lib.ot_opus_free(self.context)
            self.context = None
            self.active = None
            self.context_evictions += 1


class NativePool:
    def __init__(self, args):
        self.adapter = NativeProduction(args.model, args.library,
            json.loads(args.direction_map.read_text()), args.mode)
        self.first = True

    def get(self, item):
        created = self.adapter.ensure_context() or self.first
        self.first = False
        return self.adapter, created

    def info(self):
        adapter = self.adapter
        return dict(created_contexts=adapter.context_creations,
            evicted_contexts=adapter.context_evictions, live_contexts=int(bool(adapter.context)),
            runtimes={"native": adapter.info()}, total_actual_loads=adapter.load_count)

    def unload(self):
        self.adapter.unload()

    def close(self):
        self.adapter.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("model", "library", "metrics", "manifest", "direction-map", "corpus", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--library-sha256", required=True)
    parser.add_argument("--mode", choices=("scalar", "batch"), required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--order-seed", type=int, default=5200)
    args = parser.parse_args()
    guard()
    if sha(args.library) != args.library_sha256:
        raise RuntimeError("Native library changed")
    args.batch_size = 1 if args.mode == "scalar" else 2
    args.token_budget, args.beam, args.order = 960, 5, "shuffle"
    corpus = json.loads(args.corpus.read_text())
    cases = corpus["cases"]
    if len(cases) != 8 or len({x["id"] for x in cases}) != 8 or any(
            len(segments(x)) != 4 for x in cases):
        raise ValueError("Eight frozen four-segment directional documents required")
    artifacts = {key: small_artifact(path) for key, path in dict(
        runner=Path(__file__), library=args.library, metrics=args.metrics,
        corpus=args.corpus, manifest=args.manifest, direction_map=args.direction_map,
        request_harness=Path(__file__).with_name("ct2_bench.py"),
        engine=Path(__file__).with_name("opus_bench.py")).items()}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    pool = None
    with args.output.open("x") as stream:
        def save(row):
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            stream.flush()
        try:
            metrics = Metrics(args.metrics)
            save(dict(type="metadata", schema_version=1, label=args.label, engine="ct2-cpu",
                model=str(args.model.resolve()), artifacts=artifacts,
                external_manifest=json.loads(args.manifest.read_text()),
                corpus_cases=8, case_ids=[x["id"] for x in cases], repeats=5,
                order_seed=args.order_seed, order=args.order,
                measured_orders=[dict(seed=args.order_seed + rep,
                    ids=[x["id"] for x in ordered(cases, args.order_seed + rep, args.order)])
                    for rep in range(1, 6)],
                started=time.time(), python=sys.version, os=platform.system(), machine=platform.machine(),
                settings=dict(backend="native", device="cpu", requested_compute="int8_float32",
                    expected_actual_compute="int8_float32", threads=4, beam=5, batch_size=args.batch_size,
                    token_budget=960, max_input_per_item=480, max_output_per_item=512, residency=1),
                load_counter_scope="Successful prepare transitions, inferred from pinned production source; no native telemetry export",
                timing_scope="Engine: tokenize + prepare + complete batch(es); no UI, TTS or segmentation",
                first_fragment_metric="First complete batch, not first token or audible TTS",
                weights_hashed_by_runner=False, memory_sampling_seconds=.1,
                memory_notes="Process footprint/RSS/Metal are separate, non-additive sampled metrics"))
            pool = NativePool(args)
            warm = warmups([dict(x, text=segments(x)[0]["text"]) for x in cases])
            passes = [("warmup", warm)]
            passes += [("conditioning", ordered(cases, args.order_seed, args.order))] * 2
            passes += [("measurement", ordered(cases, args.order_seed + rep, args.order))
                       for rep in range(1, 6)]
            rep = successful = 0
            for phase, items in passes:
                if phase == "measurement":
                    rep += 1
                for item in items:
                    result = measured(metrics, lambda: request(pool, item, args))
                    valid = result["thermal_valid"] and result["type"] == "result" and result["code"] == 0 and bool(result["output"])
                    result.update(id=item["id"], source=item["source"], target=item["target"],
                        pass_number=rep, warmup=phase != "measurement", phase=phase,
                        include_in_performance=phase == "measurement" and valid)
                    save(result)
                    print(args.label, phase, item["id"], round(result["seconds"], 4), flush=True)
                    if not valid:
                        raise RuntimeError("No skipped or failed request allowed in confirmation")
                    successful += phase == "measurement"
            for name, cancelled in (("cancel_before_prepare", True), ("recovery_after_cancel", False)):
                result = measured(metrics, lambda: request(pool, warm[0], args, pre_cancel=cancelled))
                passed = result["code"] == (2 if cancelled else 0) and result["thermal_valid"]
                result.update(type="validation", name=name, passed=passed, include_in_performance=False)
                save(result)
                if not passed:
                    raise RuntimeError("Functional validation failed: " + name)
            before = request(pool, warm[0], args)
            info_before = pool.info()
            pool.unload()
            info_unloaded = pool.info()
            after = request(pool, warm[0], args)
            passed = before["code"] == after["code"] == 0 and before["output"] == after["output"] and all(
                not value["loaded"] for value in info_unloaded["runtimes"].values()) and after["actual_loads"] == 1
            save(dict(type="validation", name="unload_reload", passed=passed,
                before=before, after=after, info_before=info_before, info_unloaded=info_unloaded,
                include_in_performance=False, scope="Explicit runtime unload, not OS memory pressure"))
            if not passed:
                raise RuntimeError("Unload/reload validation failed")
            total_info = pool.info()
            pool.close()
            pool = None
            if sha(args.library) != args.library_sha256:
                raise RuntimeError("Native library changed during run")
            save(dict(type="completed", finished=time.time(), successful_measured_requests=successful,
                skipped_measured_requests=0, expected_measured_requests=40,
                pool_info_before_close=total_info, metrics=metrics.snapshot()))
        except BaseException as error:
            save(dict(type="failed", error_type=type(error).__name__, error=str(error), finished=time.time()))
            raise
        finally:
            if pool is not None:
                pool.close()


if __name__ == "__main__":
    main()
