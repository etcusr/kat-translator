#!/usr/bin/env python3
"""Bounded E02 controller. No imports/inference except explicitly launched pinned bench."""
import argparse
import ctypes
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import random
import signal
import subprocess
import time

AREA = Path(__file__).resolve().parent
ROOT = AREA.parent.parent
PINS_PATH = AREA / "e02-input-pins.json"
PINS_SHA = "29902b13484e039979d92758fec16caa8741bce2679e5753f33b26eab2da780a"
OUT = AREA / "e02-supervisor"
RECEIPTS = AREA / "e02-greedy-receipts"
SUMMARY = AREA / "e02-greedy-summary.json"
STRESS = "mtp-synthetic_long_ru"
WALL_SECONDS = 2700
BLIND_SEED = 22042026


def sha(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for block in iter(lambda: f.read(4 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def read(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write(path, value, exclusive=False):
    text = json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n"
    if exclusive:
        with Path(path).open("x", encoding="utf-8") as f:
            f.write(text)
    else:
        tmp = Path(str(path) + ".tmp")
        tmp.write_text(text, encoding="utf-8")
        tmp.replace(path)


def option(argv, name):
    if argv.count(name) != 1:
        raise ValueError("Expected exactly one argument: " + name)
    return argv[argv.index(name) + 1]


def stat(path):
    s = Path(path).stat()
    return dict(bytes=s.st_size, mtime_ns=s.st_mtime_ns, inode=s.st_ino, device=s.st_dev)


def pincheck(pins, full):
    checked = []
    for item in pins["files"]:
        p = ROOT / item["path"]
        if stat(p) != item["stat"]:
            raise ValueError("Input metadata changed: " + item["path"])
        if full or not item["large_model"]:
            if sha(p) != item["sha256"]:
                raise ValueError("Input hash mismatch: " + item["path"])
        checked.append(dict(path=item["path"], sha256=item["sha256"],
                            verification="full_sha256" if full or not item["large_model"] else "stat_only"))
    return checked


def hardware():
    brand = subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    memory = int(subprocess.check_output(["/usr/sbin/sysctl", "-n", "hw.memsize"], text=True))
    if platform.system() != "Darwin" or platform.machine() != "arm64" or brand != "Apple M1 Max" or memory != 68719476736:
        raise RuntimeError("Wrong hardware; E02 requires pinned M1 Max 64 GiB")
    if os.environ.get("GGML_METAL_NO_RESIDENCY") is not None:
        raise RuntimeError("GGML_METAL_NO_RESIDENCY must be unset")
    processes = subprocess.check_output(["/bin/ps", "-axo", "pid=,comm="], text=True).splitlines()
    blocked = []
    for row in processes:
        bits = row.strip().split(None, 1)
        if len(bits) != 2:
            continue
        name = Path(bits[1]).name.lower()
        if name in ("xcodebuild", "xctest", "kat", "kat translator", "native_mlx_smoke", "simulator") or name.startswith("llama-"):
            blocked.append(dict(pid=int(bits[0]), process=name))
    if blocked:
        raise RuntimeError("Known competing process present: " + json.dumps(blocked))
    return dict(system=platform.system(), machine=platform.machine(), cpu=brand, memory_bytes=memory,
                process_guard="Known heavy process names; exclusive GPU slot confirmed separately by root")


def thermal():
    lib = ctypes.CDLL(str(ROOT / ".build/mac-index-runtime/libmetrics.dylib"))
    lib.kat_metrics.argtypes = [ctypes.POINTER(ctypes.c_double)]
    lib.kat_metrics.restype = ctypes.c_int
    values = (ctypes.c_double * 5)()
    code = lib.kat_metrics(values)
    if code or any(not math.isfinite(x) or x < 0 for x in values):
        raise RuntimeError("Native metrics unavailable")
    result = dict(zip(("footprint", "resident", "resident_process_peak", "thermal", "metal_allocated"), map(int, values)))
    if result["thermal"] != 0:
        raise RuntimeError("E02 initial thermal state is not nominal: " + str(result["thermal"]))
    return result


def validate_schedule(pins, fresh=True):
    config = read(AREA / "e02-greedy-schedule.json")
    plan = read(AREA / "e02-greedy-plan.json")
    cases = read(ROOT / "scripts/research/index-quantization/corpus.json")["cases"]
    ids = [c["id"] for c in cases]
    expected = [
        ("e02-01-pair1-index2b", "index", "2201"),
        ("e02-02-pair1-hy", "hymt3", "2201"),
        ("e02-03-pair2-hy", "hymt3", "2202"),
        ("e02-04-pair2-index2b", "index", "2202"),
        ("e02-05-pair3-index2b", "index", "2203"),
        ("e02-06-pair3-hy", "hymt3", "2203"),
        ("e02-07-drift-index2b", "index", "2201")]
    if len(ids) != 30 or len(set(ids)) != 30 or len(config["runs"]) != 7:
        raise ValueError("Unexpected experiment cardinality")
    for run, (identifier, profile, seed) in zip(config["runs"], expected):
        argv = run["argv"]
        if (run["id"] != identifier or option(argv, "--prompt-profile") != profile
                or option(argv, "--order-seed") != seed or option(argv, "--repeats") != "1"
                or option(argv, "--engine") != "gguf" or run["expected_ids"] != ids
                or run["expected_passes"] != 1 or run["time_key"] != "total_seconds"
                or option(argv, "--output") != run["result"]
                or Path(run["result"]) != AREA / (identifier + ".jsonl")):
            raise ValueError("Schedule no longer matches preregistered design")
    if fresh:
        destinations = [Path(r["result"]) for r in config["runs"]] + [RECEIPTS, SUMMARY]
        destinations += [AREA / ("e02-blind-" + name + ".json") for name in
                         ("ordinary", "stress", "repeat-changes", "mapping")]
        if any(p.exists() for p in destinations):
            raise FileExistsError("E02 destination exists; no resume/overwrite is permitted")
    return config, plan, cases


def stop_owned(proc):
    """SIGINT lets run_series clean its new-session child; bounded targeted fallback."""
    if proc.poll() is not None:
        return
    owned = []
    try:
        receipts = read(RECEIPTS / "state.json")
        for row in receipts.get("runs", []):
            pid = row.get("pid")
            if row.get("status") == "running" and type(pid) is int:
                ppid = subprocess.check_output(["/bin/ps", "-p", str(pid), "-o", "ppid="], text=True).strip()
                if ppid == str(proc.pid) and os.getpgid(pid) == pid:
                    owned.append((pid, row["id"]))
    except (OSError, ValueError, subprocess.CalledProcessError):
        pass
    try:
        os.killpg(proc.pid, signal.SIGINT)
        proc.wait(timeout=12)
    except (ProcessLookupError, subprocess.TimeoutExpired):
        pass
    for pid, identifier in owned:
        try:
            command = subprocess.check_output(["/bin/ps", "-p", str(pid), "-o", "command="], text=True)
            if (str(ROOT / "scripts/research/mac-index-runtime/bench.py") in command
                    and "--label " + identifier in command and os.getpgid(pid) == pid):
                os.killpg(pid, signal.SIGKILL)
        except (ProcessLookupError, subprocess.CalledProcessError):
            pass
    if proc.poll() is None:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait(timeout=5)


def launch(argv, phase, state, deadline):
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        raise TimeoutError("Supervisor wall deadline exhausted")
    state.update(phase=phase, updated=time.time())
    write(OUT / "state.json", state)
    with (OUT / (phase + ".stdout.log")).open("x") as stdout, (OUT / (phase + ".stderr.log")).open("x") as stderr:
        proc = subprocess.Popen(argv, cwd=ROOT, stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr,
                                start_new_session=True, env=dict(os.environ, PYTHONDONTWRITEBYTECODE="1"))
        state.update(child_pid=proc.pid)
        write(OUT / "state.json", state)
        try:
            code = proc.wait(timeout=remaining)
            if code:
                raise RuntimeError(phase + " exited with code " + str(code))
        except BaseException:
            stop_owned(proc)
            raise
        finally:
            state.update(last_child_exit_code=proc.poll(), child_pid=None)
            write(OUT / "state.json", state)


def export_blind(config, cases):
    raw = {}
    evidence = []
    for run in config["runs"]:
        path = Path(run["result"])
        rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
        raw[run["id"]] = {r["id"]: r for r in rows if r.get("type") == "result" and r.get("warmup") is False}
        if set(raw[run["id"]]) != set(run["expected_ids"]):
            raise ValueError("Blind export missing measured result")
        evidence.append(dict(run_id=run["id"], path=str(path), bytes=path.stat().st_size, sha256=sha(path)))
    primary = [config["runs"][0], config["runs"][1]]
    rng = random.Random(BLIND_SEED)
    ordered = list(cases)
    rng.shuffle(ordered)
    ordinary, stress, changes, mapping = [], [], [], []
    for number, case in enumerate(ordered, 1):
        blind_id = "case-" + str(number).zfill(2)
        choices = list(primary)
        rng.shuffle(choices)
        item = dict(id=blind_id, source_language=case["source"], target_language=case["target"],
                    source=case["text"], outputs={})
        for key in ("reference", "references"):
            if key in case:
                item[key] = case[key]
        for label, selected in zip(("A", "B"), choices):
            reference = raw[selected["id"]][case["id"]]["output"]
            item["outputs"][label] = reference
            group = [r for r in config["runs"] if r["variant"] == selected["variant"]]
            alternatives = {}
            refs = []
            for run in group:
                row = raw[run["id"]][case["id"]]
                digest = hashlib.sha256(row["output"].encode("utf-8")).hexdigest()
                refs.append(dict(run_id=run["id"], output_sha256=digest,
                                 raw_output_sha256=row.get("raw_output_sha256")))
                if row["output"] != reference:
                    alternatives[digest] = row["output"]
            if alternatives:
                changes.append(dict(id=blind_id, label=label, scope="stress" if case["id"] == STRESS else "ordinary",
                                    source_language=case["source"], target_language=case["target"],
                                    source=case["text"], primary_output=reference,
                                    alternative_outputs=list(alternatives.values())))
            mapping.append(dict(id=blind_id, label=label, source_id=case["id"],
                                variant=selected["variant"], primary_run=selected["id"], all_run_outputs=refs))
        (stress if case["id"] == STRESS else ordinary).append(item)
    common = dict(schema_version=1, status="ready_for_blind_review",
                  output_policy="Full production-style trimmed text; raw bytes remain in original JSONL",
                  instructions="Assess source faithfulness, meaning, numbers, terms, completeness, direction and echo; do not infer model identity. Record exact supporting quotes and distinguish semantic errors from style.")
    for name, records in (("ordinary", ordinary), ("stress", stress), ("repeat-changes", changes)):
        write(AREA / ("e02-blind-" + name + ".json"), dict(common, scope=name, cases=records), exclusive=True)
    write(AREA / "e02-blind-mapping.json",
          dict(schema_version=1, private_until_reviews_complete=True, seed=BLIND_SEED,
               mappings=mapping, raw_artifacts=evidence), exclusive=True)
    return dict(ordinary_cases=len(ordinary), stress_cases=len(stress),
                changed_case_variant_records=len(changes), raw_artifacts=evidence)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", action="store_true", help="Execute only after root releases GPU slot")
    args = parser.parse_args()
    if sha(PINS_PATH) != PINS_SHA:
        raise ValueError("Input pin file changed")
    pins = read(PINS_PATH)
    config, plan, cases = validate_schedule(pins)
    if not args.run:
        pincheck(pins, full=False)
        print(json.dumps(dict(status="prepared", runs=7, measured_requests=210, warmups=14,
                              model_hashes="deferred until --run", no_inference=True)))
        return
    OUT.mkdir(exist_ok=False)
    state = dict(status="running", phase="preflight", started=time.time(), supervisor_pid=os.getpid(),
                 supervisor_sha256=sha(__file__), pins_sha256=PINS_SHA, wall_seconds=WALL_SECONDS,
                 authorization="Root released GPU slot after Mac acceptance r3")
    write(OUT / "state.json", state)
    deadline = time.monotonic() + WALL_SECONDS
    try:
        state["hardware"] = hardware()
        state["initial_metrics"] = thermal()
        state["verified_inputs"] = pincheck(pins, full=True)
        state["after_hash_metrics"] = thermal()
        write(OUT / "state.json", state)
        launch(["/usr/bin/python3", "-B", str(ROOT / "scripts/research/mac-index-runtime/run_series.py"),
                "--config", str(AREA / "e02-greedy-schedule.json"), "--output-dir", str(RECEIPTS)],
               "series", state, deadline)
        receipts = read(RECEIPTS / "state.json")
        if receipts.get("status") != "completed" or len(receipts.get("runs", [])) != 7:
            raise ValueError("Seven-run series was not fully completed")
        command = ["/usr/bin/python3", "-B", str(ROOT / "scripts/research/mac-index-runtime/analyze_series.py"),
                   "--config", str(AREA / "e02-greedy-schedule.json"), "--receipts", str(RECEIPTS / "state.json"),
                   "--output", str(SUMMARY)]
        for pair in plan["pairs"]:
            command += ["--pair", pair]
        command += ["--drift", plan["drift"]]
        launch(command, "analysis", state, min(deadline, time.monotonic() + 120))
        state["post_input_check"] = pincheck(pins, full=False)
        state["blind_export"] = export_blind(config, cases)
        artifacts = [SUMMARY, RECEIPTS / "state.json"] + sorted(AREA.glob("e02-blind-*.json"))
        artifacts += [Path(r["result"]) for r in config["runs"]]
        artifacts += sorted(RECEIPTS.glob("*.log"))
        write(OUT / "evidence-index.json", dict(schema_version=1, status="completed",
              artifacts=[dict(path=str(p), bytes=p.stat().st_size, sha256=sha(p)) for p in artifacts]),
              exclusive=True)
        state.update(status="completed", phase="complete", finished=time.time(), measured_requests=210,
                     warmups=14, gpu_child_reaped=True, quality_reviews="pending")
    except BaseException as error:
        state.update(status="failed", finished=time.time(), error_type=type(error).__name__, error=str(error))
        write(OUT / "state.json", state)
        raise
    write(OUT / "state.json", state)
    print(json.dumps(dict(status=state["status"], measured_requests=210, gpu_child_reaped=True,
                          quality_reviews="pending")), flush=True)


if __name__ == "__main__":
    def interrupted(signum, frame):
        raise KeyboardInterrupt("signal " + str(signum))
    signal.signal(signal.SIGTERM, interrupted)
    main()
