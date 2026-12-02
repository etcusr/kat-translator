#!/usr/bin/env python3
"""E06 separate functional LRU proof after a positive residency comparison.

--output-root prepares frozen inputs only. --execute-prepared requires a completed,
positive E06 directory and performs native inference. Never a performance rerun.
"""
import argparse
import json
from pathlib import Path
import shutil
import time
from types import SimpleNamespace

from ct2_bench import Pool, request
from ct2_series import ROOT, RESEARCH, Stage, artifact, guard, save, sha, verify_manifest

BASE = ROOT / ".build/translation-continuation-2026-12-01"
LIBRARY = BASE / "e05-directions-cpu/research-build/OpusRuntime.framework/Versions/A/OpusRuntime"
LIBRARY_SHA = "3e9d32dc362ecd564208f04de6e5f8938a95d69c31ff05cd9a78d4670c7c7b47"
CASES = [
    dict(alias="A", id="e06-pool-A", source="en", target="es",
         text="Please place the blue folder beside window seven."),
    dict(alias="B", id="e06-pool-B", source="es", target="en",
         text="El recibo verde está debajo del cuaderno."),
    dict(alias="C", id="e06-pool-C", source="ru", target="de",
         text="Отнесите белую коробку к двери номер шесть."),
]
ORDER = ["A", "B", "A", "C", "B"]


def prepare(args):
    stage = Stage(args.output_root, "E06 LRU functional probe preparation")
    if sha(args.library) != LIBRARY_SHA:
        raise RuntimeError("Only verified E05 CT2 CPU4.6 research library is admitted")
    routes = json.loads(args.direction_map.read_text())
    keys = [routes[case["source"] + "-" + case["target"]]["direction"] for case in CASES]
    if len(set(keys)) != 3:
        raise RuntimeError("A/B/C must identify three distinct model directions")
    inputs = stage.out / "inputs"
    inputs.mkdir()
    library = inputs / "ResearchOpus.dylib"
    shutil.copyfile(args.library, library)
    if sha(library) != LIBRARY_SHA:
        raise RuntimeError("Library copy mismatch")
    corpus = stage.out / "corpus.json"
    save(corpus, dict(origin="Three new synthetic functional inputs frozen before inference; no user text",
        role="Cache/cancellation/reload equality checks, not a heldout quality or performance benchmark",
        cases=CASES))
    direction_map = inputs / "direction-map.json"
    shutil.copyfile(args.direction_map, direction_map)
    sources = [Path(__file__), RESEARCH / "ct2_bench.py", RESEARCH / "ct2_series.py",
               RESEARCH / "opus_bench.py", RESEARCH / "ct2_prepare_native.py"]
    pins = dict(library=artifact(library), original_library=artifact(args.library),
        corpus=artifact(corpus), direction_map=artifact(direction_map),
        direction_map_source=artifact(args.direction_map), manifest=artifact(args.manifest),
        model=str(args.model.resolve()), sources=[artifact(path) for path in sources])
    save(stage.out / "pins.json", pins)
    save(stage.out / "plan.json", dict(
        reference="One-context sequential A/B/C references, closed before the LRU pool",
        sequence=ORDER, expected_mru_order=[["A"], ["A", "B"], ["B", "A"], ["A", "C"], ["C", "B"]],
        expected_evicted_aliases=[None, None, None, "B", "A"],
        expected_request_actual_loads=[1, 1, 0, 1, 1],
        expected_total_actual_loads=[1, 2, 2, 3, 4], maximum_live_contexts=2,
        cancellation="Pre-cancel before prepare separately for both resident handles; exact same-input recovery and no cross-handle contamination",
        unload="Explicitly unload both resident models, retain tokenizer contexts, reload each once and require exact output",
        source_review="Pool uses OrderedDict.move_to_end on hits and evicts before creating replacement. Alternating two-route screening does not exercise third-route eviction.",
        gate="Completed E06, eligible measured loading share, >=10% gain in all3pairs, <=5% drift, warm-cache proof and exact output parity",
        limits="No timer-based active-decode claim, no performance claim, no OS memory-pressure or app/device acceptance"))
    stage.state.update(status="prepared", prepared=time.time(), pins=str(stage.out / "pins.json"))
    stage.persist()
    print(json.dumps(dict(status="prepared", output=str(stage.out))))


def check_pins(pins):
    for key in ("library", "original_library", "corpus", "direction_map", "direction_map_source", "manifest"):
        record = pins[key]
        if artifact(record["path"]) != record:
            raise RuntimeError("Prepared input changed: " + record["path"])
    for record in pins["sources"]:
        if artifact(record["path"]) != record:
            raise RuntimeError("Prepared helper changed: " + record["path"])


def positive_evidence(directory):
    state_path = directory / "state.json"
    gate_path = directory / "loading-gate.json"
    plan_path = directory / "predeclared-plan.json"
    summary_path = directory / "e06-residency-summary.json"
    audit_path = directory / "e06-residency-load-audit.json"
    state, gate, plan, summary, audit = [json.loads(path.read_text())
        for path in (state_path, gate_path, plan_path, summary_path, audit_path)]
    if state["status"] != "completed" or not gate["eligible"] or plan["library"]["sha256"] != LIBRARY_SHA:
        raise RuntimeError("Completed positive E06 on the same research runtime required")
    if (abs(summary["drift"]["ordinary_full"]["delta_percent"]) > 5
            or not all(pair["ordinary_full"]["delta_percent"] <= -10 for pair in summary["pairs"])
            or not audit["all_segment_outputs_byte_equal"]):
        raise RuntimeError("E06 speed/drift/output admission gate did not pass")
    for pair in summary["pairs"]:
        entry = audit["runs"][pair["candidate"]]
        if (entry["actual_model_loads"] != 0 or entry["cache_hits"] != entry["measured_requests"]
                or entry["max_live_contexts"] != 2):
            raise RuntimeError("E06 candidate warm cache proof missing")
    return [artifact(path) for path in (state_path, gate_path, plan_path, summary_path, audit_path)]


def execute(directory, e06):
    guard()
    out = directory.resolve()
    state = json.loads((out / "state.json").read_text())
    if state["status"] != "prepared":
        raise RuntimeError("Only fresh prepared probe may execute; preserve previous results")
    pins = json.loads((out / "pins.json").read_text())
    check_pins(pins)
    admission = positive_evidence(e06.resolve())
    stage = object.__new__(Stage)
    stage.out, stage.state, stage.hardware = out, state, state["hardware"]
    save(out / "positive-e06-evidence.json", admission)
    save(out / "verified-model-pins.json", verify_manifest(pins["manifest"]["path"]))
    cases = {case["alias"]: {k: v for k, v in case.items() if k != "alias"}
             for case in json.loads(Path(pins["corpus"]["path"]).read_text())["cases"]}
    direction_map = json.loads(Path(pins["direction_map"]["path"]).read_text())
    route_alias = {direction_map[item["source"] + "-" + item["target"]]["direction"]: alias
                   for alias, item in cases.items()}
    args = SimpleNamespace(model=Path(pins["model"]), library=Path(pins["library"]["path"]),
        device="cpu", compute="int8_float32", expected_compute="int8_float32",
        residency=1, batch_size=1, token_budget=960, beam=5)
    reference_pool = pool = None
    references, events, checks = {}, [], []

    def record(name, value):
        events.append(dict(name=name, value=value))
        save(out / "events.json", events)
        return value

    def check(name, passed):
        checks.append(dict(name=name, passed=bool(passed)))
        save(out / "checks.json", checks)
        if not passed:
            raise RuntimeError("Functional assertion failed: " + name)

    def keys(current):
        return [route_alias[key] for key in current.contexts]

    stage.state.update(status="running", started_execution=time.time())
    stage.persist()
    try:
        reference_pool = Pool(args, direction_map)
        for alias in ("A", "B", "C"):
            answer = record("reference_" + alias, request(reference_pool, cases[alias], args))
            check("reference_" + alias + "_complete", answer["code"] == 0 and bool(answer["output"]))
            references[alias] = answer["output"]
        record("reference_pool_before_close", reference_pool.info())
        reference_pool.close()
        check("reference_pool_freed_before_candidate", not reference_pool.contexts)
        reference_pool = None
        args.residency = 2
        pool = Pool(args, direction_map)
        expected_keys = [["A"], ["A", "B"], ["B", "A"], ["A", "C"], ["C", "B"]]
        expected_loads, expected_totals = [1, 1, 0, 1, 1], [1, 2, 2, 3, 4]
        expected_created, expected_evicted = [1, 2, 2, 3, 4], [0, 0, 0, 1, 2]
        for index, alias in enumerate(ORDER):
            before_keys = keys(pool)
            before = pool.info()
            answer = request(pool, cases[alias], args)
            after = pool.info()
            record("lru_%d_%s" % (index + 1, alias), dict(
                input=cases[alias], before_keys=before_keys, after_keys=keys(pool),
                before=before, after=after, answer=answer,
                evicted_aliases=[key for key in before_keys if key not in keys(pool)]))
            check("lru_%d_exact_output" % (index + 1),
                  answer["code"] == 0 and answer["output"] == references[alias])
            check("lru_%d_native_load_counter" % (index + 1),
                  answer["actual_loads"] == expected_loads[index]
                  and after["total_actual_loads"] == expected_totals[index]
                  and answer["cache_hit"] == (expected_loads[index] == 0))
            check("lru_%d_order_and_bound" % (index + 1),
                  keys(pool) == expected_keys[index] and after["live_contexts"] <= 2
                  and after["created_contexts"] == expected_created[index]
                  and after["evicted_contexts"] == expected_evicted[index])
        for alias in ("C", "B"):
            before = pool.info()
            cancelled = record("precancel_" + alias, request(pool, cases[alias], args, pre_cancel=True))
            check("precancel_" + alias + "_empty_and_no_load",
                  cancelled["code"] == 2 and cancelled["output"] == ""
                  and cancelled["runtime"]["actual_loads"] == 0
                  and pool.info()["total_actual_loads"] == before["total_actual_loads"])
            recovered = record("recovery_" + alias, request(pool, cases[alias], args))
            check("recovery_" + alias + "_exact_warm",
                  recovered["code"] == 0 and recovered["output"] == references[alias]
                  and recovered["actual_loads"] == 0 and recovered["cache_hit"]
                  and pool.info()["live_contexts"] == 2
                  and pool.info()["evicted_contexts"] == 2)
        before_unload = pool.info()
        pool.unload()
        unloaded = record("both_models_explicitly_unloaded", dict(before=before_unload, after=pool.info()))
        check("both_models_unloaded_with_counters_retained",
              unloaded["after"]["live_contexts"] == 2
              and all(not item["loaded"] for item in unloaded["after"]["runtimes"].values())
              and unloaded["after"]["total_actual_loads"] == 4)
        for expected_total, alias in ((5, "C"), (6, "B")):
            reloaded = record("reload_" + alias, request(pool, cases[alias], args))
            check("reload_" + alias + "_exact_one_load",
                  reloaded["code"] == 0 and reloaded["output"] == references[alias]
                  and reloaded["actual_loads"] == 1
                  and pool.info()["total_actual_loads"] == expected_total
                  and pool.info()["created_contexts"] == 4 and pool.info()["evicted_contexts"] == 2)
        record("candidate_before_close", pool.info())
        pool.close()
        closed = record("candidate_after_close", pool.info())
        check("all_contexts_freed", closed["live_contexts"] == 0 and closed["total_actual_loads"] == 6)
        pool = None
        check_pins(pins)
        save(out / "result.json", dict(status="passed", checks=checks, references=references,
            events=events, expected_evictions=["B", "A"], maximum_live_contexts=2,
            scope="Actual existing native research ABI; source-isolated functional verification only.",
            cancellation_scope="Pre-cancel before prepare for both resident handles; no active-decode/timer/latency claim.",
            memory_scope="Explicit two-model unload and handle cleanup; not OS memory-pressure or whole-app acceptance.",
            performance_claim=False, positive_e06=admission))
        stage.state.update(status="completed", finished=time.time(), checks=len(checks))
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(),
                           error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise
    finally:
        if reference_pool is not None:
            reference_pool.close()
        if pool is not None:
            pool.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--execute-prepared", type=Path)
    parser.add_argument("--positive-e06", type=Path)
    parser.add_argument("--output-root", type=Path)
    parser.add_argument("--library", type=Path, default=LIBRARY)
    parser.add_argument("--model", type=Path, default=ROOT / ".build/translation-experiments-2026-12-01/models/opus-directions")
    parser.add_argument("--manifest", type=Path, default=BASE / "e04a-cpu/model-pins.json")
    parser.add_argument("--direction-map", type=Path, default=BASE / "e05-directions-cpu/direction-map.json")
    args = parser.parse_args()
    if args.execute_prepared:
        if not args.positive_e06 or args.output_root:
            parser.error("Execution requires --positive-e06 and no --output-root")
        execute(args.execute_prepared, args.positive_e06)
    elif args.output_root:
        prepare(args)
    else:
        parser.error("--output-root prepares only; --execute-prepared performs the admitted probe")


if __name__ == "__main__":
    main()
