#!/usr/bin/env python3
"""E05 confirmation: frozen scalar production Engine vs new production run_batch.

Only the adapter/provenance differ from the existing measurement framework.
The candidate calls Engine.run_batch itself; no research generate implementation.
"""
import argparse
import importlib.util
import json
from pathlib import Path
import platform
import sys
import time

from ct2_bench import ordered, request, segments
from ct2_series import guard, sha
from opus_bench import Metrics, measured, small_artifact, warmups


class ProductionAdapter:
    def __init__(self, model, worker, mode):
        spec = importlib.util.spec_from_file_location("e05_pinned_production_worker", worker)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.engine = module.Engine(str(model.resolve()))
        self.request_input = module.request_input
        self.mode = mode
        self.actual_loads = 0
        original_load = self.engine.load

        def counted_load(direction):
            loaded = original_load(direction)
            self.actual_loads += 1
            return loaded
        self.engine.load = counted_load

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

    def info(self):
        return dict(device="mps", effective_compute_type="float16",
                    load_count=self.actual_loads, loaded=bool(self.engine.models),
                    loaded_directions=sorted(self.engine.models),
                    implementation="production Engine." + ("run" if self.mode == "scalar" else "run_batch"))

    def prepare(self, item):
        before = self.info()
        direction, _ = self.request_input(item["source"], item["target"], item["text"])
        if self.engine.stopped():
            return dict(code=2, direction=direction, actual_loads=0, model_loaded=False,
                        cache_hit=False, runtime_before=before, runtime_after=self.info())
        self.engine.model_for(direction)
        self.engine.torch.mps.synchronize()
        after = self.info()
        loads = after["load_count"] - before["load_count"]
        return dict(code=0, direction=direction, actual_loads=loads, model_loaded=bool(loads),
                    cache_hit=not loads, runtime_before=before, runtime_after=after)

    def batch(self, items, beam, token_budget, capacity=65536):
        if beam != 5 or token_budget != 960 or not 1 <= len(items) <= 8:
            raise ValueError("Fixed production batch profile required")
        if len({(x["source"], x["target"]) for x in items}) != 1:
            raise ValueError("One exact language route per batch")
        if self.mode == "scalar":
            if len(items) != 1:
                raise ValueError("Frozen baseline is scalar")
            answer = self.engine.run(items[0])
            if answer.get("code") == 0 and (
                    answer.get("device") != "mps:0" or answer.get("precision") != "float16"):
                raise RuntimeError("Unexpected baseline backend")
            if answer.get("code") == 2:
                return dict(code=2, outputs=[])
            raw = [answer]
        else:
            answer = self.engine.run_batch(dict(
                source=items[0]["source"], target=items[0]["target"],
                texts=[x["text"] for x in items]))
            if answer.get("code") == 2:
                if set(answer) != {"code"}:
                    raise RuntimeError("Cancelled batch returned partial contents")
                return dict(code=2, outputs=[])
            if answer.get("code") != 0:
                return dict(code=answer.get("code", -1), outputs=[])
            raw = answer.get("items")
            if not isinstance(raw, list) or len(raw) != len(items):
                raise RuntimeError("Malformed production batch result")
        output = []
        for item, result in zip(items, raw):
            code, text = result.get("code", -1), result.get("text", "")
            if code not in (0, 1) or (code == 0 and (not text or len(text.encode()) + 1 > capacity)):
                raise RuntimeError("Unexpected production item result")
            output.append(dict(id=item["id"], code=code, output=text if code == 0 else ""))
        return dict(code=0, outputs=output)

    def unload(self):
        self.engine.models.clear()
        self.engine.torch.mps.synchronize()
        self.engine.torch.mps.empty_cache()

    def close(self):
        self.unload()


class ProductionPool:
    def __init__(self, args):
        self.adapter = ProductionAdapter(args.model, args.worker, args.mode)
        self.created = False

    def get(self, item):
        created = not self.created
        self.created = True
        return self.adapter, created

    def info(self):
        return dict(created_contexts=1, evicted_contexts=0, live_contexts=1,
                    runtimes={"pytorch": self.adapter.info()},
                    total_actual_loads=self.adapter.actual_loads)

    def unload(self):
        self.adapter.unload()

    def close(self):
        self.adapter.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("model", "worker", "metrics", "manifest", "corpus", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--worker-sha256", required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--mode", choices=("scalar", "batch"), required=True)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--conditioning-passes", type=int, default=2)
    parser.add_argument("--order-seed", type=int, default=5100)
    args = parser.parse_args()
    guard()
    if args.repeats != 3 or args.conditioning_passes != 2:
        parser.error("Confirmation pins three measured and two conditioning passes")
    if sha(args.worker) != args.worker_sha256:
        raise RuntimeError("Worker source changed")
    args.batch_size = 1 if args.mode == "scalar" else 8
    args.token_budget, args.beam, args.order = 960, 5, "shuffle"
    corpus = json.loads(args.corpus.read_text())
    cases = corpus["cases"]
    if len(cases) != 12 or len({x["id"] for x in cases}) != 12:
        raise ValueError("Exactly twelve frozen document shapes required")
    if sorted(len(segments(x)) for x in cases) != [4] * 8 + [8] * 4:
        raise ValueError("Expected eight original and four derived documents")
    if len({(x["source"], x["target"], s["text"]) for x in cases for s in segments(x)}) != 32:
        raise ValueError("Expected 32 unique routed segments")
    artifacts = {key: small_artifact(path) for key, path in dict(
        runner=Path(__file__), worker=args.worker, metrics=args.metrics,
        corpus=args.corpus, manifest=args.manifest,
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
            save(dict(type="metadata", schema_version=1, label=args.label, engine="pytorch-mps",
                model=str(args.model.resolve()), artifacts=artifacts,
                external_manifest=json.loads(args.manifest.read_text()),
                corpus_cases=12, case_ids=[x["id"] for x in cases], repeats=args.repeats,
                order_seed=args.order_seed, order=args.order,
                measured_orders=[dict(seed=args.order_seed + rep,
                    ids=[x["id"] for x in ordered(cases, args.order_seed + rep, args.order)])
                    for rep in range(1, args.repeats + 1)],
                started=time.time(), python=sys.version, os=platform.system(), machine=platform.machine(),
                settings=dict(backend="pytorch", device="mps", requested_compute="float16",
                    expected_actual_compute="float16", threads=4, beam=5, batch_size=args.batch_size,
                    token_budget=960, max_input_per_item=480, max_output_per_item=512, residency=2),
                quality_scope=dict(unique_segments=32, source_documents=8, document_shapes=12,
                    independent_new_quality_examples=0, derived_documents_are_not_independent=True),
                timing_scope="Engine: tokenize + prepare + complete batch(es); no UI, ASR, TTS or segmentation",
                first_fragment_metric="First complete batch, not first token or audible TTS",
                weights_hashed_by_runner=False, memory_sampling_seconds=.1,
                memory_notes="Process footprint/RSS/Metal are separate, non-additive sampled metrics"))
            pool = ProductionPool(args)
            warm = warmups([dict(x, text=segments(x)[0]["text"]) for x in cases])
            successful = 0
            passes = [("warmup", warm)]
            passes += [("conditioning", ordered(cases, args.order_seed, args.order))] * 2
            passes += [("measurement", ordered(cases, args.order_seed + rep, args.order))
                       for rep in range(1, 4)]
            rep = 0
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
            if sha(args.worker) != args.worker_sha256:
                raise RuntimeError("Worker changed during run")
            save(dict(type="completed", finished=time.time(), successful_measured_requests=successful,
                skipped_measured_requests=0, expected_measured_requests=36,
                pool_info_before_close=total_info, metrics=metrics.snapshot()))
        except BaseException as error:
            save(dict(type="failed", error_type=type(error).__name__, error=str(error), finished=time.time()))
            raise
        finally:
            if pool is not None:
                pool.close()


if __name__ == "__main__":
    main()
