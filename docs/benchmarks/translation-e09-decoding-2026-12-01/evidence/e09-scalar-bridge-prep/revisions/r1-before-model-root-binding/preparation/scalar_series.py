#!/usr/bin/env python3
"""Prepare/execute a fresh actual-scalar 3-pair series after the functional bridge.
Reuses existing Stage/schedule/run_series/analyze_series and actual ProductionPool.
"""
import argparse
import json
from pathlib import Path
import sys
import time

import scalar_bridge as bridge
sys.path.insert(0, str(bridge.RESEARCH))
from ct2_series import Stage, schedule, artifact, save, METRICS

NAME = "e09-actual-scalar5-vs-ruen3"
SEED = 6900

def check_functional(path, prepared_path):
    value = bridge.read(path)
    bridge.require(value["status"] == "FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED" and
                   value["prepared"] == bridge.pin(prepared_path) and
                   value["performance_claim"] is False and value["production_adoption"] is False,
                   "Successful exact functional bridge; no product adoption")
    return value

def prepare(a):
    bridge.host()
    p = bridge.prepared(a.prepared)
    check_functional(a.functional, a.prepared)
    bridge.require(Path(a.output).resolve().is_relative_to(bridge.ROOT / ".build"), "Owned fresh stage")
    stage = Stage(a.output, "E09 actual scalar production confirmation")
    own_inputs = {Path(x["path"]).name: x for x in p["inputs"]}
    corpus = Path(own_inputs["cases.json"]["path"])
    helpers = [Path(__file__), Path(__file__).with_name("scalar_bench.py"), Path(bridge.__file__),
        bridge.RESEARCH / "e05_production_bench.py", bridge.RESEARCH / "ct2_bench.py",
        bridge.RESEARCH / "opus_bench.py", bridge.RESEARCH / "ct2_series.py",
        bridge.RESEARCH / "run_series.py", bridge.RESEARCH / "analyze_series.py"]
    pins = dict(prepared=bridge.pin(a.prepared), functional=bridge.pin(a.functional),
                helpers=[artifact(path) for path in helpers], metrics=artifact(METRICS))
    save(stage.out / "pins.json", pins)
    variants = {}
    for role in ("baseline", "candidate"):
        variants[role] = dict(label="actual-scalar-" + role, environment=p["environment"],
            timeout_seconds=1800, argv=[p["executable"], "-S", "-B",
                str(Path(__file__).with_name("scalar_bench.py").resolve()),
                "--prepared", str(Path(a.prepared).resolve()),
                "--functional", str(Path(a.functional).resolve()),
                "--functional-sha256", pins["functional"]["sha256"], "--variant", role])
    config, runs = schedule(stage, NAME, variants, corpus, seed=SEED, repeats=1)
    admission = dict(schema="kat.e09.actual-scalar-series.v1", profile_frozen=True,
        functional_bridge=pins["functional"], prepared=pins["prepared"], schedule=artifact(config),
        corpus=artifact(corpus), per_variant_paired_requests=300, total_measured=700,
        warmups=14, conditioning=700, lifecycle_requests=28, total_harness_requests=1442,
        phase_order="two route warmups; one fixed conditioning pass; one fixed measured pass; lifecycle checks",
        pairs=[[runs[a]["id"], runs[b]["id"]] for a,b in ((0,1),(3,2),(4,5))],
        drift=[runs[0]["id"], runs[6]["id"]], seed_base=SEED,
        source_api="Actual Engine.run in both variants, no generate instrumentation",
        candidate_scope="scalar EN/RU only beam3; all other supported scalar routes and ready remain5",
        comparison="Direct fresh scalar5 versus scalarRUEN3; no multiplication with research or batch8 gains",
        evidence_scope="100 previously frozen confirmation inputs; no new quality corpus",
        limits="Full harness request, not Swift segmentation/queue/wire/Voice/TTS. Process memory not whole-app.",
        adoption=False)
    save(stage.out / "admission.json", admission)
    stage.state.update(status="prepared", config=str(config), prepared=pin_path(a.prepared),
        functional=pin_path(a.functional), corpus=str(corpus), pins=str(stage.out / "pins.json"))
    stage.persist()
    print(json.dumps(dict(status="prepared_not_executed", output=str(stage.out),
                          schedule_sha256=artifact(config)["sha256"], measured=700)))

def pin_path(path):
    return str(Path(path).resolve())

def inputs(path):
    out = Path(path).resolve()
    pins = bridge.read(out / "pins.json")
    for record in [pins["prepared"], pins["functional"], pins["metrics"], *pins["helpers"]]:
        bridge.check(record)
    p = bridge.prepared(pins["prepared"]["path"])
    check_functional(pins["functional"]["path"], pins["prepared"]["path"])
    admission = bridge.read(out / "admission.json")
    bridge.check(admission["schedule"])
    bridge.check(admission["corpus"])
    bridge.require(admission["prepared"] == pins["prepared"] and admission["functional_bridge"] == pins["functional"],
                   "Series admission identity")
    return p, pins, admission

def execute(a):
    bridge.host()
    out = Path(a.stage).resolve()
    state = bridge.read(out / "state.json")
    bridge.require(state["status"] == "prepared", "Only one fresh execution; preserve failed stages")
    p, pins, admission = inputs(out)
    stage = object.__new__(Stage)
    stage.out, stage.state, stage.hardware = out, state, state["hardware"]
    config = Path(admission["schedule"]["path"])
    runs = bridge.read(config)["runs"]
    receipts = out / (NAME + "-receipts")
    try:
        bridge.verify(argparse.Namespace(prepared=Path(pins["prepared"]["path"]), phase="before",
            output=out / "runtime-model-before"))
        stage.run(NAME + "-series", [p["executable"], "-S", "-B", bridge.RESEARCH / "run_series.py",
            "--config", config, "--output-dir", receipts], timeout=12600)
        summary = out / (NAME + "-summary.json")
        argv = [p["executable"], "-S", "-B", bridge.RESEARCH / "analyze_series.py",
            "--config", config, "--receipts", receipts / "state.json", "--output", summary]
        for left, right in admission["pairs"]:
            argv += ["--pair", left + ":" + right]
        argv += ["--drift", ":".join(admission["drift"])]
        stage.run(NAME + "-analysis", argv, timeout=120)
        result = bridge.read(summary)
        bridge.require(result["status"] == "verified_completed_series" and len(result["runs"]) == 7 and
            all(x["measured_count"] == 100 and x["skipped_count"] == 0 for x in result["runs"]),
            "All 700 actual scalar measurements required")
        inputs(out)
        bridge.verify(argparse.Namespace(prepared=Path(pins["prepared"]["path"]), phase="after",
            output=out / "runtime-model-after"))
        stage.state.update(status="completed", finished=time.time(), summary=str(summary),
            measured=700, paired_per_variant=300, output_parity="Each corpus row required exact text for its functional profile",
            decision="Root reviews fresh pairs/drift/p95/quality scope and subsequent application gates; no automatic adoption")
        stage.persist()
        print(json.dumps(dict(status="completed", output=str(out), measured=700)))
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(), error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    q = sub.add_parser("prepare")
    for name in ("prepared", "functional", "output"):
        q.add_argument("--" + name, type=Path, required=True)
    q = sub.add_parser("execute")
    q.add_argument("--stage", required=True, type=Path)
    a = parser.parse_args()
    globals()[a.action](a)

if __name__ == "__main__":
    main()
