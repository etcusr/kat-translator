#!/usr/bin/env python3
"""Prepare or execute one direct E05 scalar-vs-production-batch confirmation.

Preparation performs no Torch import, model load, compilation or inference.
Execution is authorized only on M1 Max and consumes the frozen prepared schedule.
"""
import argparse
import ast
import json
from pathlib import Path
import shutil
import time

from ct2_series import (ROOT, RESEARCH, METRICS, PYTHON, Stage, artifact, environment,
                        guard, save, schedule, sha, verify_manifest)

BASELINE_SHA = "cf969d13cbe5a0934c4dd4a439557d81a29be879380d25ee569badfe1d2e9cab"
CORPUS_SHA = "e8e0fe8357b80c625d0270cf2ef69434bc7a9997a93de31603c1a6475b36de01"
DERIVED_SHA = "5552496e6e60bbe54e7ca38bc4a3c5e4363966df3b5777bfcb6a0d28154e64bc"
NAME = "e05-production-batch1-vs8"


def scalar_contract(source):
    tree = ast.parse(Path(source).read_text())
    result = {}
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name in ("request_input", "complete"):
            result[node.name] = ast.dump(node, include_attributes=False)
        elif isinstance(node, ast.ClassDef) and node.name == "Engine":
            for method in node.body:
                if isinstance(method, ast.FunctionDef) and method.name != "run_batch":
                    result["Engine." + method.name] = ast.dump(method, include_attributes=False)
    return result


def frozen_copy(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)
    if sha(source) != sha(destination):
        raise RuntimeError("Copy mismatch")
    return artifact(destination)


def prepare(args):
    stage = Stage(args.output_root, "E05 direct production confirmation")
    old_root = args.baseline_root.resolve()
    evidence = args.e05_evidence.resolve()
    baseline = old_root / "tree/shared/native/OpusGPU/opus_gpu.py"
    candidate = ROOT / "shared/native/OpusGPU/opus_gpu.py"
    original, derived = evidence / "corpus.json", evidence / "batch8-derived-corpus.json"
    for path, digest in ((baseline, BASELINE_SHA), (original, CORPUS_SHA), (derived, DERIVED_SHA)):
        if sha(path) != digest:
            raise RuntimeError("Unexpected frozen input: " + str(path))
    old_manifest = json.loads((old_root / "manifest.json").read_text())
    record = next(x for x in old_manifest["files"] if x["path"] == "shared/native/OpusGPU/opus_gpu.py")
    if record["sha256"] != BASELINE_SHA or old_manifest["git_commit"] != "f1dbf2f25ad7940b175cf4cb06237cf4946a88c0":
        raise RuntimeError("Baseline is not the pre-E05 production snapshot")
    old_contract, new_contract = scalar_contract(baseline), scalar_contract(candidate)
    if old_contract != new_contract:
        raise RuntimeError("Existing scalar Engine behavior changed")
    if "def run_batch(" not in candidate.read_text():
        raise RuntimeError("Production candidate has no run_batch")
    checks = [
        evidence / "state.json", evidence / "batch8-gate.json",
        evidence / "e05-batch1-vs4-summary.json", evidence / "e05-batch1-vs4-nested-audit.json",
        evidence / "e05-batch4-vs8-summary.json", evidence / "e05-batch4-vs8-nested-audit.json"]
    if json.loads(checks[0].read_text())["status"] != "completed":
        raise RuntimeError("E05 discovery series not complete")
    if not json.loads(checks[1].read_text())["eligible"]:
        raise RuntimeError("Selected maximum batch8 lacks admission")
    for summary_path, audit_path in ((checks[2], checks[3]), (checks[4], checks[5])):
        summary, audit = json.loads(summary_path.read_text()), json.loads(audit_path.read_text())
        if (abs(summary["drift"]["ordinary_full"]["delta_percent"]) > 5
                or not all(pair["ordinary_full"]["delta_percent"] <= -10 for pair in summary["pairs"])
                or not audit["all_segment_outputs_byte_equal"]):
            raise RuntimeError("Discovery acceptance gate failed")
    originals = json.loads(original.read_text())["cases"]
    joins = json.loads(derived.read_text())["cases"]
    if len(originals) != 8 or len(joins) != 4:
        raise RuntimeError("Unexpected discovery corpus")
    original_segments = {(x["source"], x["target"], s["id"], s["text"]) for x in originals for s in x["segments"]}
    derived_segments = {(x["source"], x["target"], s["id"], s["text"]) for x in joins for s in x["segments"]}
    if len(original_segments) != 32 or derived_segments != original_segments:
        raise RuntimeError("Derived cases must reuse precisely the original 32 segments")
    corpus = stage.out / "corpus.json"
    save(corpus, dict(origin="Frozen E05 discovery inputs, reused for independent confirmation execution",
        source_documents=8, unique_segments=32, document_shapes=12,
        independent_new_quality_examples=0,
        limits="Repeated passes and four concatenated documents are not independent quality cases.",
        cases=originals + joins))
    inputs = stage.out / "inputs"
    frozen_old = frozen_copy(baseline, inputs / "baseline_opus_gpu.py")
    frozen_new = frozen_copy(candidate, inputs / "candidate_opus_gpu.py")
    frozen_copy(original, inputs / "original-corpus.json")
    frozen_copy(derived, inputs / "derived-corpus.json")
    helpers = [Path(__file__), RESEARCH / "e05_production_bench.py", RESEARCH / "ct2_bench.py",
               RESEARCH / "ct2_series.py", RESEARCH / "opus_bench.py",
               RESEARCH / "run_series.py", RESEARCH / "analyze_series.py", RESEARCH / "ct2_audit.py"]
    pins = dict(
        baseline_manifest=artifact(old_root / "manifest.json"),
        baseline_live_snapshot=artifact(baseline), candidate_live=artifact(candidate),
        baseline=frozen_old, candidate=frozen_new,
        corpus=artifact(corpus), manifest=artifact(args.manifest),
        discovery=[artifact(path) for path in checks + [original, derived]],
        helpers=[artifact(path) for path in helpers], metrics=artifact(METRICS),
        model=str(args.model.resolve()), scalar_contract_unchanged=True,
        frozen_preimplementation_commit=old_manifest["git_commit"])
    save(stage.out / "pins.json", pins)
    variants = {}
    for name, mode, worker in (("baseline", "scalar", frozen_old), ("candidate", "batch", frozen_new)):
        variants[name] = dict(label="production-" + mode, environment=environment(pytorch=True),
            timeout_seconds=1200, argv=[
                str(PYTHON), "-S", "-B", str(RESEARCH / "e05_production_bench.py"),
                "--model", str(args.model.resolve()), "--worker", worker["path"],
                "--worker-sha256", worker["sha256"], "--metrics", str(METRICS),
                "--manifest", str(args.manifest.resolve()), "--corpus", str(corpus),
                "--mode", mode, "--repeats", "3", "--conditioning-passes", "2"])
    config, runs = schedule(stage, NAME, variants, corpus, seed=5100, repeats=3)
    save(stage.out / "admission.json", dict(
        selected_maximum_batch_size=8, direct_comparison="frozen production scalar vs new production run_batch",
        minimum_completed_requests_per_paired_variant=108, measured_per_block=36,
        paired_blocks_per_variant=3, baseline_drift_block_requests=36,
        total_expected_measured_requests=252, expected_warmup_and_conditioning_requests=182,
        source_documents=8, unique_segments=32, document_shapes=12,
        new_independent_quality_cases=0, plan="3 passes x 12 document shapes in each of 7 process blocks",
        conditioning_passes=2, seed_base=5100, exact_speed_gate_abs_control_drift_percent=5,
        maximum_input_per_item=480, maximum_output_per_item=512, token_budget=960, beam=5,
        interpretation="No multiplication of earlier batch1->4 and batch4->8 gains; infer direct effect only.",
        acceptance_limits="Fresh execution is not fresh quality corpus, UI/TTS/Voice/device acceptance or active cancellation proof.",
        schedule=artifact(config)))
    stage.state.update(status="prepared", prepared=time.time(), config=str(config),
                       corpus=str(corpus), pins=str(stage.out / "pins.json"),
                       execution="Awaiting root's exclusive M1 measurement window")
    stage.persist()
    print(json.dumps(dict(status="prepared", output=str(stage.out),
        execute=["python3", "-B", str(Path(__file__)), "--execute-prepared", str(stage.out)])))


def pinned_records(pins):
    for key in ("baseline_manifest", "baseline_live_snapshot", "candidate_live", "baseline",
                "candidate", "corpus", "manifest", "metrics"):
        yield pins[key]
    yield from pins["helpers"]
    yield from pins["discovery"]


def check_pins(pins):
    for record in pinned_records(pins):
        if artifact(record["path"]) != record:
            raise RuntimeError("Prepared input changed: " + record["path"])


def execute(directory):
    guard()
    out = directory.resolve()
    state = json.loads((out / "state.json").read_text())
    if state["status"] != "prepared":
        raise RuntimeError("Only a fresh prepared stage can execute; preserve interrupted results")
    pins = json.loads((out / "pins.json").read_text())
    check_pins(pins)
    admission = json.loads((out / "admission.json").read_text())
    if artifact(state["config"]) != admission["schedule"]:
        raise RuntimeError("Prepared schedule changed")
    stage = object.__new__(Stage)
    stage.out, stage.state, stage.hardware = out, state, state["hardware"]
    model_pins = verify_manifest(pins["manifest"]["path"])
    save(out / "verified-model-pins.json", model_pins)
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
        raw_audit = out / "nested-audit-document-shapes.json"
        stage.run(NAME + "-nested-audit", [PYTHON, "-S", "-B", RESEARCH / "ct2_audit.py",
            "--kind", "batch", "--config", config, "--receipts", receipts / "state.json",
            "--corpus", corpus, "--output", raw_audit], timeout=120)
        audit = json.loads(raw_audit.read_text())
        audit.update(independent_quality_cases=8, unique_nested_segments=32, document_shapes=12,
            new_independent_quality_examples=0,
            interpretation="8 source documents / 32 unique segments; four joined documents and repeated passes add no independent quality examples.",
            unadjusted_document_shape_audit=artifact(raw_audit))
        save(out / "nested-audit.json", audit)
        data = json.loads(summary.read_text())
        if (sum(x["measured_count"] for x in data["runs"]) != 252
                or any(x["measured_count"] != 36 or x["skipped_count"] for x in data["runs"])):
            raise RuntimeError("Confirmation completion threshold failed")
        check_pins(pins)
        verified_after = verify_manifest(pins["manifest"]["path"])
        save(out / "verified-model-pins-after.json", verified_after)
        stage.state.update(status="completed", finished=time.time(), summary=str(summary),
            nested_audit=str(out / "nested-audit.json"),
            decision="Review direct deltas, drift, exact outputs and separate app/cancellation gates; no automatic adoption")
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(),
                           error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--execute-prepared", type=Path)
    parser.add_argument("--output-root", type=Path)
    parser.add_argument("--baseline-root", type=Path, default=ROOT / ".build/translation-continuation-2026-12-01/e05-integration-baseline")
    parser.add_argument("--e05-evidence", type=Path, default=ROOT / ".build/translation-continuation-2026-12-01/e05-big-pytorch")
    parser.add_argument("--model", type=Path, default=ROOT / "model-store/research/opus-gpu-pinned")
    parser.add_argument("--manifest", type=Path, default=ROOT / ".build/translation-continuation-2026-12-01/e04b-mps/pytorch-model-pins.json")
    args = parser.parse_args()
    if args.execute_prepared:
        if args.output_root:
            parser.error("Choose preparation or execution")
        execute(args.execute_prepared)
    elif args.output_root:
        prepare(args)
    else:
        parser.error("--output-root prepares without inference; --execute-prepared executes")


if __name__ == "__main__":
    main()
