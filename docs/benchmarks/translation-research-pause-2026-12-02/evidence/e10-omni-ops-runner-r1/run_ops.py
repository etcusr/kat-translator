#!/usr/bin/env python3
"""Root-only, bounded primitive smoke around the immutable Omni helper; stdlib only."""
import argparse
import datetime
import hashlib
import json
import os
import pathlib
import platform
import signal
import subprocess
import sys
import time
import traceback

ROOT = pathlib.Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
PREP = ROOT / ".build/e10-omni-prep"
SELF = BASE / "e10-omni-ops-runner-r1/run_ops.py"
REVIEW = BASE / "e10-omni-ops-review-r1/source-pins.json"
REVIEW_SHA = "76c6d438c7deade8cbc026b45c4f258dbfc8b0202c54c09b5c8c0d17f52db9c8"
RECEIPT = PREP / "env-native-mps/environment-install.json"
RECEIPT_SHA = "e05be52fac9ba8fffdc045b598a5cdfef57dfdac3e0ef0962314d28f31ab0295"
PLAN = PREP / "environment-plan.json"
PLAN_SHA = "443852a14385f31d5be3eee38bd09cda4ae2a25b3cbe29e979358b4ac0a162ab"
SCOPE = BASE / "e10-omni-scope-decision.json"
SCOPE_SHA = "87a36bdbd063a836d0f43a132d4fecbd01ef63d13f92c65b5bd08c7723364a52"
HELPER = ROOT / "scripts/research/mac-index-runtime/omni_audio_smoke.py"
HELPER_SHA = "5ba6278e83ddaaaf6fda6597dd82fd7ed0dc5cd75e202830df5771900596209a"
PYHOME = ROOT / "Dependencies/build/macos15/StandalonePython/python"
PYTHON = PYHOME / "bin/python3.11"
PYTHON_SHA = "f6098a8ffd3ef8717ed80bb256c319a4b1e70ce8f4d50e472b3a80079f1ddc5c"
SITE = PREP / "env-native-mps/site"
TORCH_INIT = ROOT / "Dependencies/build/opus-gpu/OpusPython/torch/__init__.py"
TRANSFORMERS_INIT = SITE / "transformers/__init__.py"
EXTRA_SOURCE_PINS = {
    str(TORCH_INIT): "bd4a10ff16357ed78f45aaf4b46ce5b771fdc0e8549402206e324d0eb792c672",
    str(TRANSFORMERS_INIT): "2a80bb92259b69439d6d180e7a42f5d49677fab14246f7139797eec1979574da",
}
PERMISSIONS = {
    "allow_environment_setup": False,
    "allow_compatibility_smoke": True,
    "allow_weight_download": False,
    "allow_inference": False,
    "allow_product_integration": False,
    "allow_redistribution": False,
}
MAX_SMALL = 8 * 1024 * 1024
MAX_ADMISSION_AGE = 3600


class Stopped(Exception):
    pass


def need(ok, message):
    if not ok:
        raise RuntimeError(message)


def now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def small(path, expected=None):
    """No model/runtime-tree traversal; bounded source/JSON/RECORD reads only."""
    path = pathlib.Path(path)
    need(path.is_file() and not path.is_symlink(), "Not a regular non-symlink input: " + str(path))
    before = path.stat()
    need(before.st_size <= MAX_SMALL, "Small-input bound exceeded: " + str(path))
    data = path.read_bytes()
    after = path.stat()
    signature = lambda st: (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns)
    need(signature(before) == signature(after), "Input changed during read: " + str(path))
    need(len(data) <= MAX_SMALL, "Input grew beyond bound: " + str(path))
    digest = hashlib.sha256(data).hexdigest()
    if expected is not None:
        need(digest == expected, "Input SHA mismatch: " + str(path))
    return data, {"path": str(path), "resolved_path": str(path.resolve(strict=True)),
                  "bytes": len(data), "sha256": digest}


def json_input(path, expected=None):
    data, pin = small(path, expected)
    return json.loads(data), pin


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def pin_object(value, expected_path, expected_sha):
    need(isinstance(value, dict), "Missing admission pin: " + str(expected_path))
    path = pathlib.Path(value.get("path", ""))
    if not path.is_absolute():
        path = ROOT / path
    need(path.absolute() == expected_path and path.resolve(strict=True) == expected_path.resolve(strict=True),
         "Wrong admission pin path: " + str(expected_path))
    need(value.get("sha256") == expected_sha, "Wrong admission pin SHA: " + str(expected_path))


def load_policy(admission):
    scope, _ = json_input(SCOPE, SCOPE_SHA)
    need(admission.get("schema") == "kat.omni.admission.v1", "Wrong admission schema")
    need(admission.get("host_id") == "m1-max" and admission.get("phase") == "ops-only", "Wrong phase/host")
    need(admission.get("scenario_eligible") is True and admission.get("compute_reserved") is True,
         "Root must freshly reserve the exclusive M1 window")
    need(admission.get("license_resolved") is True and
         admission.get("license_scope") == "isolated_local_research_no_redistribution", "Wrong license scope")
    need(admission.get("license_evidence") == scope["license_evidence"], "License evidence differs from scope decision")
    need(admission.get("model_revision") == scope["model_revision"], "Scope revision changed")
    need({k for k in admission if k.startswith("allow_")} == set(PERMISSIONS), "Unexpected permission field")
    for key, value in PERMISSIONS.items():
        need(admission.get(key) is value, "Incorrect permission: " + key)
    need(isinstance(admission.get("decision_reason"), str) and admission["decision_reason"].strip(),
         "Missing root decision reason")
    created = datetime.datetime.fromisoformat(admission["created"].replace("Z", "+00:00"))
    need(created.tzinfo is not None, "Admission timestamp must include timezone")
    age = (datetime.datetime.now(datetime.timezone.utc) - created).total_seconds()
    need(-60 <= age <= MAX_ADMISSION_AGE, "Admission not fresh; create a new root admission")
    for key, path, digest in (
        ("scope_decision", SCOPE, SCOPE_SHA),
        ("environment_receipt", RECEIPT, RECEIPT_SHA),
        ("helper", HELPER, HELPER_SHA),
    ):
        pin_object(admission.get(key), path, digest)
    self_pin = admission.get("runner", {})
    digest = self_pin.get("sha256", "")
    need(isinstance(digest, str) and len(digest) == 64 and
         all(c in "0123456789abcdef" for c in digest), "Root admission must pin reviewed runner SHA")
    pin_object(self_pin, SELF, digest)
    small(SELF, digest)
    return digest


def source_snapshot(runner_sha):
    records, _ = json_input(REVIEW, REVIEW_SHA)
    need(records.get("schema") == "kat.omni.review-source-pins.v1" and
         records.get("host_id") == "m1-max", "Wrong frozen review source inventory")
    pins = {}
    for entry in records["files"]:
        rel = pathlib.PurePosixPath(entry["path"])
        need(not rel.is_absolute() and ".." not in rel.parts, "Unsafe frozen source path")
        path = ROOT.joinpath(*rel.parts)
        need(str(path) not in pins, "Duplicate frozen source pin")
        _, pins[str(path)] = small(path, entry["sha256"])
    for path, digest in {**EXTRA_SOURCE_PINS, str(SELF): runner_sha}.items():
        _, pins[path] = small(path, digest)
    _, pins[str(REVIEW)] = small(REVIEW, REVIEW_SHA)
    receipt, _ = json_input(RECEIPT, RECEIPT_SHA)
    plan, _ = json_input(PLAN, PLAN_SHA)
    need(receipt.get("schema") == "kat.omni.environment-install.v1" and
         receipt.get("host_id") == "m1-max" and receipt.get("installed") is True and
         receipt.get("exit_code") == 0 and receipt.get("publisher_environment") is False,
         "Environment installation is not the accepted successful local recipe")
    need(receipt.get("plan") == str(PLAN) and receipt.get("plan_sha256") == PLAN_SHA and
         receipt.get("site") == str(SITE) and receipt.get("python_home") == str(PYHOME) and
         receipt.get("python_executable") == str(PYTHON) and
         receipt.get("python_sha256") == PYTHON_SHA, "Environment paths/pins changed")
    need(plan.get("schema") == "kat.omni.environment-plan.v1" and plan.get("host_id") == "m1-max" and
         plan.get("dependency_closure_errors") == [] and len(plan["packages"]) == 58, "Environment plan changed")
    need(SITE.is_dir() and not SITE.is_symlink(), "Owned site was replaced")
    links = {}
    for name, target in sorted(receipt["links"].items()):
        need(pathlib.PurePath(name).name == name and name not in ("", ".", ".."), "Unsafe link name")
        link = SITE / name
        need(link.is_symlink() and os.readlink(link) == target, "Read-only link changed: " + name)
        resolved = str(link.resolve(strict=True))
        need(resolved == str(pathlib.Path(target).resolve(strict=True)), "Read-only target mismatch: " + name)
        links[name] = {"target": target, "resolved": resolved}
    need((SITE / "torch").resolve(strict=True) == TORCH_INIT.parent and
         (SITE / "transformers").resolve(strict=True) == TRANSFORMERS_INIT.parent,
         "Actual package source roots changed")
    # These are metadata files from the pinned recipe, not package binaries or model weights.
    for package in plan["packages"]:
        if package["source"] == "existing_readonly":
            for name, key in (("METADATA", "metadata_sha256"), ("RECORD", "record_sha256")):
                path = pathlib.Path(package["dist_info"]) / name
                _, pins[str(path)] = small(path, package[key])
    # The immutable helper verifies the executable content SHA before ML import.
    # Record its metadata before/after without reading runtime libraries.
    st = PYTHON.stat()
    python_stat = {"path": str(PYTHON.resolve(strict=True)), "bytes": st.st_size,
                   "device": st.st_dev, "inode": st.st_ino, "mtime_ns": st.st_mtime_ns}
    return {"files": pins, "links": links, "site_entries": sorted(p.name for p in SITE.iterdir()),
            "python_executable_stat": python_stat}


def verify_report(report_path, admission_sha):
    report, pin = json_input(report_path)
    for key, value in {
        "schema": "kat.omni.compatibility.v1", "host_id": "m1-max", "mode": "ops-only", "status": "pass",
        "environment_sha256": RECEIPT_SHA, "admission_sha256": admission_sha,
        "autocast": "none", "mps_fallback": "disabled",
    }.items():
        need(report.get(key) == value, "Unexpected report field: " + key)
    for key in ("mps_built", "mps_available"):
        need(report.get(key) is True, "MPS not supported: " + key)
    for key in ("publisher_environment", "live_microphone", "speaker_playback"):
        need(report.get(key) is False, "Unexpected report scope: " + key)
    plan, _ = json_input(PLAN, PLAN_SHA)
    need(report.get("versions") == {r["name"]: r["version"] for r in plan["packages"]}, "Version coverage differs")
    for key, expected in (("torch_file", TORCH_INIT), ("transformers_file", TRANSFORMERS_INIT)):
        need(pathlib.Path(report.get(key, "")).resolve(strict=True) == expected, "Actual imported origin mismatch: " + key)
    expected_rows = [
        {"operation": "conv1d+audio_conv2d+sdpa", "dtype": "torch.float32", "finite": True},
        {"operation": "conv1d+audio_conv2d+sdpa", "dtype": "torch.bfloat16", "finite": True},
        {"operation": "native-torch-GDN-prefill-and-recurrent", "dtype": "torch.bfloat16",
         "state_dtype": "torch.float32", "finite": True},
    ]
    rows = report.get("cases")
    need(isinstance(rows, list) and len(rows) == 3, "Need exactly three primitive result rows")
    for i, (row, expected) in enumerate(zip(rows, expected_rows)):
        need(isinstance(row, dict) and set(row) == set(expected) | {"device"}, "Unexpected primitive fields: " + str(i))
        need(row.get("device") in ("mps", "mps:0"), "Non-MPS primitive: " + str(i))
        need(row.get("finite") is True, "Non-finite primitive: " + str(i))
        need({k: row[k] for k in expected} == expected, "Unexpected primitive result: " + str(i))
    return {"report": pin, "case_count": 3, "expected_origins": True, "exact_dtypes_devices_finite": True,
            "compatibility_only": True, "allow_weight_download": False, "allow_model_inference": False}


def stop_owned_child(proc, events):
    if proc is None or proc.poll() is not None:
        return
    need(os.getpgid(proc.pid) == proc.pid, "Unexpected child process group; refuse a broad kill")
    events.append({"at": now(), "action": "SIGTERM_owned_child_group", "pid": proc.pid})
    os.killpg(proc.pid, signal.SIGTERM)
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        events.append({"at": now(), "action": "SIGKILL_owned_child_group", "pid": proc.pid})
        os.killpg(proc.pid, signal.SIGKILL)
        proc.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--admission", type=pathlib.Path, required=True)
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument("--timeout-seconds", type=int, default=180)
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    need(pathlib.Path(__file__).resolve(strict=True) == SELF, "Runner must use its frozen owned path")
    need(15 <= args.timeout_seconds <= 300, "Child deadline must be between 15 and 300 seconds")
    out = args.out.absolute()
    need(out.parent.resolve(strict=True) == BASE and out.name.startswith("e10-omni-ops-"),
         "Use a fresh direct e10-omni-ops-* child of the continuation directory")
    need(not out.exists() and not out.is_symlink(), "Output exists; preserve and choose a new directory")
    admission_path = args.admission.absolute()
    need(admission_path.parent.resolve(strict=True) == BASE and not admission_path.is_symlink(),
         "Use a separate root admission directly under the continuation directory")
    child_out = out / "ops"
    argv = [str(PYTHON), "-S", "-B", str(HELPER), "--environment", str(RECEIPT),
            "--admission", str(admission_path), "--out", str(child_out), "--ops-only", "--execute"]
    env = {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
        "PYTHONHOME": str(PYHOME), "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1",
        "PYTHONPATH": "", "PYTHONIOENCODING": "utf-8", "PYTORCH_ENABLE_MPS_FALLBACK": "0",
        "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
        "HF_HOME": str(child_out / "cache/hf"), "NUMBA_CACHE_DIR": str(child_out / "cache/numba"),
        "TORCH_HOME": str(child_out / "cache/torch"), "TMPDIR": str(out / "tmp"),
    }
    if not args.execute:
        print(json.dumps({"execute": False, "argv": argv, "env": env, "timeout_seconds": args.timeout_seconds}, indent=2))
        return 0
    need(platform.system() == "Darwin" and platform.machine() == "arm64", "Darwin arm64 only")
    need(platform.node().split(".")[0] == "<HOSTNAME>", "This runner is pinned to the verified M1 host <HOSTNAME>")
    out.mkdir(mode=0o700)
    (out / "tmp").mkdir()
    result = {"schema": "kat.omni.ops-run.v1", "host_id": "m1-max", "status": "running",
              "started": now(), "pid": os.getpid(), "argv": argv, "env": env,
              "environment_inheritance": "none; exact allowlisted child environment",
              "timeout_seconds": args.timeout_seconds, "deadline_scope": "child process; TERM/KILL grace up to 10 seconds",
              "errors": [], "child_pid": None, "child_exit": None, "child_started": False,
              "cleanup_events": [], "product_integration": False, "redistribution": False}
    write_json(out / "run.json", result)
    proc = None
    runner_sha = None
    before = None
    previous_handlers = {}
    def interrupted(signum, frame):
        raise Stopped("Runner interrupted by signal " + str(signum))
    for signum in (signal.SIGINT, signal.SIGTERM):
        previous_handlers[signum] = signal.signal(signum, interrupted)
    try:
        admission, admission_pin = json_input(admission_path)
        result["admission"] = admission_pin
        (out / "admission.json").write_bytes(small(admission_path, admission_pin["sha256"])[0])
        runner_sha = load_policy(admission)
        before = source_snapshot(runner_sha)
        write_json(out / "before.json", before)
        # Read-only hardware identity; not a model or performance operation.
        hardware = subprocess.run(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"],
                                  env={"PATH": env["PATH"]}, capture_output=True, text=True, timeout=5, check=True)
        result["cpu_brand"] = hardware.stdout.strip()
        need(result["cpu_brand"] == "Apple M1 Max", "Require the M1 Max named in root admission")
        write_json(out / "run.json", result)
        with (out / "stdout.log").open("xb") as stdout, (out / "stderr.log").open("xb") as stderr:
            started = time.monotonic()
            proc = subprocess.Popen(argv, cwd=str(ROOT), env=env, stdout=stdout, stderr=stderr, start_new_session=True)
            result.update(child_pid=proc.pid, child_started=True, child_started_at=now())
            write_json(out / "run.json", result)
            try:
                result["child_exit"] = proc.wait(timeout=args.timeout_seconds)
            except subprocess.TimeoutExpired:
                result["timed_out"] = True
                raise RuntimeError("Owned ops child exceeded its fixed deadline")
            finally:
                stop_owned_child(proc, result["cleanup_events"])
                result["child_exit"] = proc.poll()
                result["child_finished_at"] = now()
                result["child_elapsed_seconds"] = time.monotonic() - started
        need(result["child_exit"] == 0, "Ops child did not exit successfully")
        result["acceptance"] = verify_report(child_out / "report.json", admission_pin["sha256"])
    except BaseException as exc:
        result["errors"].append({"type": type(exc).__name__, "message": str(exc), "traceback": traceback.format_exc()})
    finally:
        try:
            stop_owned_child(proc, result["cleanup_events"])
            if proc is not None:
                result["child_exit"] = proc.poll()
        except BaseException as exc:
            result["errors"].append({"stage": "owned_child_cleanup", "type": type(exc).__name__, "message": str(exc)})
        try:
            if runner_sha is not None:
                after = source_snapshot(runner_sha)
                write_json(out / "after.json", after)
                need(before is not None and after == before, "Pinned sources/links/site/executable metadata changed")
                need(small(admission_path)[1] == result["admission"], "Admission changed during execution")
                result["postflight_unchanged"] = True
        except BaseException as exc:
            result["errors"].append({"stage": "postflight", "type": type(exc).__name__, "message": str(exc)})
        for name in ("stdout.log", "stderr.log", "ops/report.json"):
            path = out / name
            if path.exists():
                try:
                    result.setdefault("output_pins", {})[name] = small(path)[1]
                except Exception as exc:
                    result["errors"].append({"stage": "output_pin", "file": name, "message": str(exc)})
        result["finished"] = now()
        result["status"] = "pass" if not result["errors"] else "fail"
        result["scope"] = "Three primitive compatibility rows only; no model, quality, speed or product acceptance"
        write_json(out / "run.json", result)
        write_json(out / ("completed.json" if result["status"] == "pass" else "failed.json"), result)
        for signum, previous in previous_handlers.items():
            signal.signal(signum, previous)
    print(json.dumps({"status": result["status"], "child_pid": result["child_pid"],
                      "child_exit": result["child_exit"], "out": str(out)}, ensure_ascii=False))
    return 0 if result["status"] == "pass" else 1


if __name__ == "__main__":
    raise SystemExit(main())

