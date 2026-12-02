#!/usr/bin/env python3
"""Actual uninstrumented Engine.run timing. New narrow runner; existing helpers stay frozen."""
import argparse
from collections import Counter
import json
from pathlib import Path
import platform
import sys
import time

import scalar_bridge as bridge
sys.path.insert(0, str(bridge.RESEARCH))
from ct2_bench import ordered, request
from ct2_series import METRICS
from e05_production_bench import ProductionPool
from opus_bench import Metrics, measured, small_artifact, warmups

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("prepared", "functional", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    parser.add_argument("--functional-sha256", required=True)
    parser.add_argument("--variant", choices=("baseline", "candidate"), required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--order-seed", type=int, required=True)
    args = parser.parse_args()
    bridge.host()
    p = bridge.prepared(args.prepared)
    bridge.require(bridge.pin(args.functional)["sha256"] == args.functional_sha256, "Functional receipt changed")
    functional = bridge.read(args.functional)
    bridge.require(functional["status"] == "FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED" and
                   functional["prepared"] == bridge.pin(args.prepared), "Successful exact actual-scalar bridge first")
    bridge.require(str(Path(sys.executable).resolve()) == p["executable"] and sys.flags.no_site and
                   sys.flags.dont_write_bytecode, "Exact standalone Python -S -B")
    inputs = {Path(x["path"]).name: x for x in p["inputs"]}
    worker = inputs["baseline_opus_gpu.py" if args.variant == "baseline" else "candidate_scalar_ruen_opus_gpu.py"]
    cases = bridge.read(inputs["cases.json"]["path"])["cases"]
    refs = bridge.read(inputs["references.json"]["path"])[args.variant]
    bridge.require(len(cases) == 100 and all((x["source"], x["target"]) in bridge.ROUTES for x in cases),
                   "Frozen RU/EN confirmation100")
    args.model, args.worker, args.mode = Path(p["model"]), Path(worker["path"]), "scalar"
    args.batch_size, args.token_budget, args.order = 1, 960, "shuffle"
    # This legacy adapter argument only validates its API; it never becomes generate.num_beams.
    # Actual generation is the frozen Engine.run source, observed in the required functional gate.
    args.beam = 5
    effective_beam = 3 if args.variant == "candidate" else 5
    artifacts = {key: small_artifact(value) for key, value in {
        "runner": Path(__file__), "bridge": Path(bridge.__file__),
        "worker": args.worker, "metrics": METRICS,
        "corpus": inputs["cases.json"]["path"], "references": inputs["references.json"]["path"],
        "manifest": p["model_manifest"]["path"], "functional": args.functional,
        "request_harness": bridge.RESEARCH / "ct2_bench.py",
        "production_adapter": bridge.RESEARCH / "e05_production_bench.py",
        "metrics_harness": bridge.RESEARCH / "opus_bench.py"}.items()}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    pool = None
    with args.output.open("x") as stream:
        def save(row):
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            stream.flush()
        try:
            metrics = Metrics(METRICS)
            order = ordered(cases, args.order_seed + 1, args.order)
            save(dict(type="metadata", schema_version=1, label=args.label, engine="pytorch-mps",
                actual_pid=__import__("os").getpid(), model=str(args.model), artifacts=artifacts,
                corpus_cases=100, case_ids=[x["id"] for x in cases], repeats=1, order=args.order,
                order_seed=args.order_seed, measured_orders=[dict(seed=args.order_seed + 1, ids=[x["id"] for x in order])],
                started=time.time(), python=sys.version, os=platform.system(), machine=platform.machine(),
                settings=dict(backend="pytorch", device="mps", requested_compute="float16",
                    expected_actual_compute="float16", threads=4, beam=effective_beam, batch_size=1,
                    token_budget=960, max_input_per_item=480, max_output_per_item=512, residency=2),
                generation_profile=dict(actual_api="Engine.run", scalar_ruen_beam=effective_beam,
                    other_supported_scalar_beam=5, ready_beam=5, ready_executed=False,
                    legacy_adapter_call_guard_beam=5, source_and_actual_kwargs_proof=bridge.pin(args.functional)),
                cohorts=dict(Counter(x["cohort"] for x in cases)),
                timing_scope="count + prepare + complete actual Engine.run; no generate instrumentation, UI, sentence planning, ASR or TTS",
                first_fragment_metric="First complete scalar response, not first token or audible TTS",
                token_id_scope="Actual token IDs proven by the separate pinned functional bridge; timing records full returned text without generate capture",
                memory_sampling_seconds=.1,
                memory_notes="Sampled process footprint/RSS/Metal and lifetime RSS peak are separate, non-additive; not app memory"))
            bridge.check_model_layout(p)
            pool = ProductionPool(args)
            warm = warmups(cases)
            passes = [("warmup", warm), ("conditioning", ordered(cases, args.order_seed, args.order)),
                      ("measurement", order)]
            successful = 0
            for phase, items in passes:
                for item in items:
                    result = measured(metrics, lambda: request(pool, item, args))
                    valid = result["thermal_valid"] and result["type"] == "result" and result["code"] == 0 and bool(result["output"])
                    matched = None if phase == "warmup" else result["output"] == refs[item["id"]]["output"]
                    result.update(id=item["id"], source=item["source"], target=item["target"],
                        pass_number=1 if phase == "measurement" else 0, warmup=phase != "measurement",
                        phase=phase, include_in_performance=phase == "measurement" and valid,
                        exact_functional_profile_text=matched)
                    save(result)
                    bridge.require(valid and (matched is None or matched), "Failed request or unexpected actual profile output")
                    if phase == "measurement":
                        bridge.require(result["actual_loads"] == 0 and result["cache_hit"] is True, "Measured cold load")
                        successful += 1
            for name, cancelled in (("cancel_before_prepare", True), ("recovery_after_cancel", False)):
                row = measured(metrics, lambda: request(pool, warm[0], args, pre_cancel=cancelled))
                passed = row["code"] == (2 if cancelled else 0) and row["thermal_valid"]
                if cancelled:
                    passed = passed and row["output"] == ""
                row.update(type="validation", name=name, passed=passed, include_in_performance=False)
                save(row)
                bridge.require(passed, "Lifecycle failure: " + name)
            before = request(pool, warm[0], args)
            info_before = pool.info()
            pool.unload()
            info_unloaded = pool.info()
            after = request(pool, warm[0], args)
            passed = before["code"] == after["code"] == 0 and before["output"] == after["output"] and all(
                not value["loaded"] for value in info_unloaded["runtimes"].values()) and after["actual_loads"] == 1
            save(dict(type="validation", name="unload_reload", passed=passed,
                before=before, after=after, info_before=info_before, info_unloaded=info_unloaded,
                include_in_performance=False, scope="Explicit runtime model dictionary unload/reload; not OS pressure or all-RAM return"))
            bridge.require(passed and successful == 100, "Incomplete scalar timing block")
            info = pool.info()
            pool.close()
            pool = None
            bridge.prepared(args.prepared)
            save(dict(type="completed", finished=time.time(), successful_measured_requests=successful,
                skipped_measured_requests=0, expected_measured_requests=100, pool_info_before_close=info,
                metrics=metrics.snapshot()))
        except BaseException as error:
            save(dict(type="failed", error_type=type(error).__name__, error=str(error), finished=time.time()))
            raise
        finally:
            if pool is not None:
                pool.close()

if __name__ == "__main__":
    main()
