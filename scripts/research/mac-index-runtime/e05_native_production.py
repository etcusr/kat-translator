#!/usr/bin/env python3
"""Prepare/run actual native production batch2 confirmation or functional probes.

Preparation hashes small source/library inputs only; no native library is loaded.
The root executes all probes/benchmarks sequentially in the M1 measurement window.
"""
import argparse
import ctypes
import json
from pathlib import Path
import shutil
import time

from ct2_series import (ROOT, RESEARCH, METRICS, PYTHON, Stage, artifact, environment,
                        guard, save, schedule, sha, verify_manifest)
from e05_native_production_bench import NativeProduction

BASE = ROOT / ".build/translation-continuation-2026-12-01"
BASELINE = BASE / "e04a-cpu/build-4.6.0/OpusRuntime.framework/Versions/A/OpusRuntime"
BASELINE_SHA = "cab4de08fb50405ee413681acbbc4bf11681ef932912d635371624b12d405c74"
NAME = "e05-native-production-batch1-vs2"


def copy_input(path, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(path, target)
    if sha(path) != sha(target):
        raise RuntimeError("Frozen copy mismatch")
    return artifact(target)


def prepare(args):
    stage = Stage(args.output_root, "E05 actual native production batch2 confirmation")
    evidence = args.e05_evidence.resolve()
    receipt_path = args.build_root / "receipt.json"
    receipt = json.loads(receipt_path.read_text())
    if receipt["status"] != "completed" or not receipt["baseline_preserved"]:
        raise RuntimeError("Native build receipt not completed")
    if sha(BASELINE) != BASELINE_SHA or receipt["baseline"]["sha256"] != BASELINE_SHA:
        raise RuntimeError("Frozen CPU4.6 baseline changed")
    for record in [*receipt["source"], *receipt["artifacts"].values()]:
        if sha(record["path"]) != record["sha256"]:
            raise RuntimeError("Build source/artifact changed: " + record["path"])
    summary_path = evidence / "e05-batch1-vs2-summary.json"
    audit_path = evidence / "e05-batch1-vs2-nested-audit.json"
    summary, audit = json.loads(summary_path.read_text()), json.loads(audit_path.read_text())
    if (abs(summary["drift"]["ordinary_full"]["delta_percent"]) > 5
            or not all(pair["ordinary_full"]["delta_percent"] <= -10 for pair in summary["pairs"])):
        raise RuntimeError("Native batch2 performance/drift gate failed")
    review_record = None
    reviewed_difference = dict(pass_number=1, document="e05-ru-de-equipment",
        segment="e05-ru-de-equipment-1",
        baseline="Der Sensor auf der oberen Platte zeigt 6,4 Volt.",
        candidate="Der Sensor auf der oberen Platte zeigt 6,4 Volt an.")
    if not audit["all_segment_outputs_byte_equal"]:
        if not args.quality_review or not args.quality_review_sha256:
            raise RuntimeError("Nonidentical output requires an explicit pinned quality review")
        if sha(args.quality_review) != args.quality_review_sha256:
            raise RuntimeError("Quality review SHA mismatch")
        if (audit["changed_unique_documents"] != ["e05-ru-de-equipment"]
                or audit["changed_unique_segments"] != [["e05-ru-de-equipment", "e05-ru-de-equipment-1"]]
                or len(audit["pairs"]) != 3
                or any(pair["nested_differences"] != [reviewed_difference] for pair in audit["pairs"])):
            raise RuntimeError("Changed outputs exceed the exact reviewed whitelist")
        expected_pairs = [
            ("e05-batch1-vs2-01-baseline", "e05-batch1-vs2-02-candidate"),
            ("e05-batch1-vs2-04-baseline", "e05-batch1-vs2-03-candidate"),
            ("e05-batch1-vs2-05-baseline", "e05-batch1-vs2-06-candidate")]
        if [(pair["baseline"], pair["candidate"]) for pair in audit["pairs"]] != expected_pairs:
            raise RuntimeError("Changed output pair IDs differ from reviewed series")
        review = json.loads(args.quality_review.read_text())
        reviewed = next((case for case in review["cases"] if case["id"] == "e05-ru-de-equipment"), None)
        if not reviewed or reviewed["preferred"] != "tie" or reviewed["differences"] != []:
            raise RuntimeError("Pinned review does not accept the equivalent formulation")
        review_record = artifact(args.quality_review)
    corpus = evidence / "corpus.json"
    source = json.loads(corpus.read_text())
    if len(source["cases"]) != 8 or any(len(case["segments"]) != 4 for case in source["cases"]):
        raise RuntimeError("Expected eight frozen four-segment documents")
    inputs = stage.out / "inputs"
    frozen_corpus = copy_input(corpus, stage.out / "corpus.json")
    frozen_map = copy_input(evidence / "direction-map.json", inputs / "direction-map.json")
    frozen_old = copy_input(BASELINE, inputs / "baseline-OpusRuntime.dylib")
    frozen_new = copy_input(Path(receipt["artifacts"]["production"]["path"]), inputs / "candidate-OpusRuntime.dylib")
    frozen_trace = copy_input(Path(receipt["artifacts"]["trace"]["path"]), inputs / "trace-OpusRuntime.dylib")
    helpers = [Path(__file__), RESEARCH / "e05_native_production_bench.py", RESEARCH / "ct2_bench.py",
               RESEARCH / "ct2_series.py", RESEARCH / "opus_bench.py",
               RESEARCH / "run_series.py", RESEARCH / "analyze_series.py", RESEARCH / "ct2_audit.py"]
    pins = dict(
        build_receipt=artifact(receipt_path), baseline_live=artifact(BASELINE),
        candidate_live=artifact(receipt["artifacts"]["production"]["path"]),
        trace_live=artifact(receipt["artifacts"]["trace"]["path"]),
        baseline=frozen_old, candidate=frozen_new, trace=frozen_trace,
        corpus=frozen_corpus, direction_map=frozen_map, manifest=artifact(args.manifest),
        metrics=artifact(METRICS), model=str(args.model.resolve()),
        discovery=[artifact(path) for path in (summary_path, audit_path, corpus, evidence / "direction-map.json")],
        helpers=[artifact(path) for path in helpers],
        sources=[artifact(record["path"]) for record in receipt["source"]],
        archive_receipts=receipt["archives"], quality_review=review_record,
        load_count_scope="successful source-informed prepare transitions; native ABI has no telemetry counter")
    save(stage.out / "pins.json", pins)
    variants = {}
    for name, mode, library in (("baseline", "scalar", frozen_old), ("candidate", "batch", frozen_new)):
        variants[name] = dict(label="native-production-" + mode, environment=environment(),
            timeout_seconds=1200, argv=[
                str(PYTHON), "-S", "-B", str(RESEARCH / "e05_native_production_bench.py"),
                "--model", str(args.model.resolve()), "--library", library["path"],
                "--library-sha256", library["sha256"], "--metrics", str(METRICS),
                "--manifest", str(args.manifest.resolve()), "--corpus", frozen_corpus["path"],
                "--direction-map", frozen_map["path"], "--mode", mode])
    config, runs = schedule(stage, NAME, variants, Path(frozen_corpus["path"]), seed=5200, repeats=5)
    save(stage.out / "admission.json", dict(
        selected_maximum_batch_size=2, fixed_ct2_version="4.6.0",
        direct_comparison="frozen production scalar vs actual production ot_opus_run_batch_direction",
        minimum_completed_requests_per_paired_variant=120, measured_per_block=40,
        paired_blocks_per_variant=3, baseline_drift_block_requests=40,
        total_expected_measured_requests=280, expected_warmup_and_conditioning_requests=140,
        source_documents=8, unique_segments=32, new_independent_quality_cases=0,
        plan="5 passes x 8 frozen document shapes in each of 7 process blocks",
        conditioning_passes=2, seed_base=5200, exact_speed_gate_abs_control_drift_percent=5,
        maximum_input_per_item=480, maximum_output_per_item=512, token_budget=960, beam=5,
        trace_used_for_timings=False,
        quality_gate=dict(exact_outputs=audit["all_segment_outputs_byte_equal"], review=review_record,
            reviewed_whitelist=[] if review_record is None else [reviewed_difference],
            decision="Equivalent zeigt/zeigt an formulation only; no blanket nonexact admission"),
        acceptance_limits="Fresh execution reuses known E05 inputs; no UI/TTS/Voice/device/OS pressure acceptance.",
        schedule=artifact(config)))
    stage.state.update(status="prepared", prepared=time.time(), config=str(config),
                       corpus=frozen_corpus["path"], pins=str(stage.out / "pins.json"))
    stage.persist()
    print(json.dumps(dict(status="prepared", output=str(stage.out))))


def check_pins(pins, archives=False):
    for key in ("build_receipt", "baseline_live", "candidate_live", "trace_live", "baseline",
                "candidate", "trace", "corpus", "direction_map", "manifest", "metrics"):
        record = pins[key]
        if artifact(record["path"]) != record:
            raise RuntimeError("Prepared input changed: " + record["path"])
    for record in pins["helpers"] + pins["discovery"] + pins["sources"]:
        if artifact(record["path"]) != record:
            raise RuntimeError("Prepared source changed: " + record["path"])
    if pins.get("quality_review") and artifact(pins["quality_review"]["path"]) != pins["quality_review"]:
        raise RuntimeError("Pinned quality review changed")
    if archives:
        for record in pins["archive_receipts"]:
            if sha(record["path"]) != record["sha256"]:
                raise RuntimeError("Native static archive changed")


def execute(directory):
    guard()
    out = directory.resolve()
    state = json.loads((out / "state.json").read_text())
    if state["status"] != "prepared":
        raise RuntimeError("Only a fresh prepared stage can execute")
    pins = json.loads((out / "pins.json").read_text())
    check_pins(pins, archives=True)
    admission = json.loads((out / "admission.json").read_text())
    if artifact(state["config"]) != admission["schedule"]:
        raise RuntimeError("Prepared schedule changed")
    stage = object.__new__(Stage)
    stage.out, stage.state, stage.hardware = out, state, state["hardware"]
    save(out / "verified-model-pins.json", verify_manifest(pins["manifest"]["path"]))
    config, corpus = Path(state["config"]), Path(state["corpus"])
    runs = json.loads(config.read_text())["runs"]
    receipts = out / (NAME + "-receipts")
    try:
        stage.run(NAME + "-series", [PYTHON, "-S", "-B", RESEARCH / "run_series.py",
            "--config", config, "--output-dir", receipts], timeout=8700)
        summary = out / (NAME + "-summary.json")
        argv = [PYTHON, "-S", "-B", RESEARCH / "analyze_series.py", "--config", config,
                "--receipts", receipts / "state.json", "--output", summary]
        for left, right in ((0, 1), (3, 2), (4, 5)):
            argv += ["--pair", runs[left]["id"] + ":" + runs[right]["id"]]
        argv += ["--drift", runs[0]["id"] + ":" + runs[-1]["id"]]
        stage.run(NAME + "-analysis", argv, timeout=120)
        audit = out / "nested-audit.json"
        stage.run(NAME + "-nested-audit", [PYTHON, "-S", "-B", RESEARCH / "ct2_audit.py",
            "--kind", "batch", "--config", config, "--receipts", receipts / "state.json",
            "--corpus", corpus, "--output", audit], timeout=120)
        data = json.loads(summary.read_text())
        if (sum(x["measured_count"] for x in data["runs"]) != 280
                or any(x["measured_count"] != 40 or x["skipped_count"] for x in data["runs"])):
            raise RuntimeError("Confirmation completion threshold failed")
        check_pins(pins)
        save(out / "verified-model-pins-after.json", verify_manifest(pins["manifest"]["path"]))
        stage.state.update(status="completed", finished=time.time(), summary=str(summary),
            nested_audit=str(audit), decision="Review direct drift/deltas/outputs plus separate app and device acceptance.")
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(), error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise


def probe(directory, output):
    stage = Stage(output, "E05 native production batch2 functional probes")
    pins = json.loads((directory / "pins.json").read_text())
    check_pins(pins, archives=True)
    save(stage.out / "verified-model-pins.json", verify_manifest(pins["manifest"]["path"]))
    save(stage.out / "source-pins.json", pins)
    corpus = json.loads(Path(pins["corpus"]["path"]).read_text())
    case = corpus["cases"][0]
    items = [dict(id=part["id"], text=part["text"], source=case["source"], target=case["target"])
             for part in case["segments"][:2]]
    direction_map = json.loads(Path(pins["direction_map"]["path"]).read_text())
    engines = {}
    events, checks = [], []

    def record(name, value):
        events.append(dict(name=name, value=value))
        save(stage.out / "probe-events.json", events)
        return value

    def check(name, value):
        checks.append(dict(name=name, passed=bool(value)))
        save(stage.out / "checks.json", checks)
        if not value:
            raise RuntimeError("Probe check failed: " + name)

    def call(engine, values, *, capacities=None, cancelled=False, arm=None):
        engine.ensure_context()
        engine.begin()
        try:
            if arm is not None:
                engine.lib.ot_opus_trace_arm(arm)
            if cancelled:
                engine.cancel()
            result = engine.raw_batch(values, capacities, sentinels=True)
            result.update(input=values, capacities=capacities or [65536] * len(values))
            if arm is not None:
                result.update(decoder_steps=engine.lib.ot_opus_trace_steps(),
                              scope_active_after=engine.lib.ot_opus_trace_inside())
            return result
        finally:
            engine.end()

    def texts(result):
        return [x["output"] for x in result["outputs"]]

    stage.state.update(status="running")
    stage.persist()
    try:
        for key in ("baseline", "candidate", "trace"):
            engines[key] = NativeProduction(Path(pins["model"]), Path(pins[key]["path"]),
                                            direction_map, "scalar" if key == "baseline" else "batch")
        old, current, trace = (engines[key] for key in ("baseline", "candidate", "trace"))
        trace.lib.ot_opus_trace_arm.argtypes = [ctypes.c_int]
        trace.lib.ot_opus_trace_arm.restype = None
        for symbol in ("ot_opus_trace_steps", "ot_opus_trace_inside"):
            fn = getattr(trace.lib, symbol)
            fn.argtypes, fn.restype = [], ctypes.c_int
        scalar = []
        for item in items:
            old.begin()
            try:
                scalar.append(dict(input=item, **old.run(item)))
            finally:
                old.end()
        record("baseline_scalar", scalar)
        check("baseline_scalar_complete", all(x["code"] == 0 and x["output"] for x in scalar))
        reference = record("production_reference", call(current, items))
        check("production_reference_complete", reference["code"] == 0 and all(
            x["code"] == 0 and x["output"] for x in reference["outputs"]))
        check("baseline_scalar_exact_for_probe_inputs", texts(reference) == [x["output"] for x in scalar])
        reverse = record("production_reversed_order", call(current, list(reversed(items))))
        check("reversed_item_order_exact", reverse["code"] == 0 and texts(reverse) == list(reversed(texts(reference))))
        limited = record("production_output_capacity", call(current, items, capacities=[1, 65536]))
        check("output_capacity_is_per_item", limited["code"] == 0 and limited["outputs"][0]["code"] == 1
              and not limited["outputs"][0]["output"] and limited["outputs"][1]["code"] == 0
              and limited["outputs"][1]["output"] == reference["outputs"][1]["output"])
        long_item = dict(items[0])
        lo, hi = 1, 2048
        while lo < hi:
            mid = (lo + hi) // 2
            long_item["text"] = "example " * mid
            if current.count(long_item) > 480:
                hi = mid
            else:
                lo = mid + 1
        long_item["text"] = "example " * lo
        long_count, neighbour_count = current.count(long_item), current.count(items[1])
        check("mixed_input_limit_within_group_budget", long_count > 480 and long_count + neighbour_count <= 960)
        mixed = record("production_mixed_input_limit", call(current, [long_item, items[1]]))
        check("input_limit_is_per_item", mixed["code"] == 0 and mixed["outputs"][0]["code"] == 1
              and not mixed["outputs"][0]["output"] and mixed["outputs"][1]["code"] == 0
              and mixed["outputs"][1]["output"] == reference["outputs"][1]["output"])
        bad_count = record("production_oversized_group", call(current, [items[0], items[1], items[0]]))
        check("oversized_group_rejected_empty", bad_count["code"] == -1 and not any(texts(bad_count)))
        bad_budget = record("production_oversized_budget", call(current, [long_item, long_item]))
        check("token_budget_rejected_empty", bad_budget["code"] == -1 and not any(texts(bad_budget)))
        cancelled = record("production_pre_cancel", call(current, items, cancelled=True))
        check("pre_cancel_empty", cancelled["code"] == 2 and not any(texts(cancelled)))
        recovered = record("production_pre_cancel_recovery", call(current, items))
        check("production_same_input_recovery", recovered["code"] == 0 and texts(recovered) == texts(reference))
        trace_reference = record("trace_reference", call(trace, items, arm=0))
        check("production_trace_exact", trace_reference["code"] == 0 and texts(trace_reference) == texts(reference)
              and trace_reference["decoder_steps"] > 3 and trace_reference["scope_active_after"] == 0)
        decode_cancel = record("trace_decode_cancel", call(trace, items, arm=3))
        check("active_decode_cancel_empty", decode_cancel["code"] == 2 and not any(texts(decode_cancel))
              and decode_cancel["decoder_steps"] == 3 and decode_cancel["scope_active_after"] == 0)
        trace_recovery = record("trace_same_input_recovery", call(trace, items, arm=0))
        check("trace_same_context_recovery_exact", trace_recovery["code"] == 0
              and texts(trace_recovery) == texts(reference) and trace_recovery["scope_active_after"] == 0)
        current.unload()
        check("explicit_unload_empty_context", current.context is None and current.active is None)
        reloaded = record("production_unload_reload", call(current, items))
        check("explicit_reload_exact", reloaded["code"] == 0 and texts(reloaded) == texts(reference))
        check_pins(pins)
        save(stage.out / "result.json", dict(status="passed", checks=checks, events=events,
            original_two_segment_input=items, limits=[
                "Trace diagnostic sets the ordinary cancellation flag at actual decode step3; not external/UI latency.",
                "Trace library never appears in timing schedules.",
                "Explicit context unload/reload is not OS memory-pressure or app lifecycle acceptance.",
                "Production ABI exposes no true load counter; context reuse is established, load transitions are source-informed."]))
        stage.state.update(status="completed", finished=time.time(), checks=len(checks))
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(), error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise
    finally:
        for engine in engines.values():
            engine.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--execute-prepared", type=Path)
    parser.add_argument("--probe-prepared", type=Path)
    parser.add_argument("--output-root", type=Path)
    parser.add_argument("--build-root", type=Path, default=BASE / "e05-native-production-r2")
    parser.add_argument("--e05-evidence", type=Path, default=BASE / "e05-directions-cpu")
    parser.add_argument("--quality-review", type=Path)
    parser.add_argument("--quality-review-sha256")
    parser.add_argument("--model", type=Path, default=ROOT / ".build/translation-experiments-2026-12-01/models/opus-directions")
    parser.add_argument("--manifest", type=Path, default=BASE / "e04a-cpu/model-pins.json")
    args = parser.parse_args()
    if args.execute_prepared:
        if args.probe_prepared or args.output_root:
            parser.error("Choose one action")
        execute(args.execute_prepared)
    elif args.probe_prepared:
        if not args.output_root:
            parser.error("Fresh --output-root required for probe")
        probe(args.probe_prepared, args.output_root)
    elif args.output_root:
        try:
            prepare(args)
        except BaseException as error:
            state_path = args.output_root / "state.json"
            if state_path.exists():
                state = json.loads(state_path.read_text())
                if state["status"] == "preflight":
                    state.update(status="failed", finished=time.time(), error_type=type(error).__name__, error=str(error))
                    save(state_path, state)
            raise
    else:
        parser.error("--output-root prepares; --execute-prepared times; --probe-prepared validates lifecycle")


if __name__ == "__main__":
    main()
