#!/usr/bin/env python3
"""Data-only working80 analysis/extraction. Never print analysis values or private mappings."""
import datetime, hashlib, json, os, subprocess
from pathlib import Path
ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
HERE = Path(__file__).resolve().parent
PLAN = BASE / "e10-hy30-finalist-working80-r1/plan.json"
MASKER = BASE / "e10-hy30-finalist-blinding-prep-r1/blind_finalist.py"
SOURCE_FREEZE = MASKER.parent / "source-manifest-r2.json"
PACKETS = BASE / "e10-hy30-finalist-working80-blind-r1"
EXPECTED = {
 str(PLAN): "acb0a784e542a679e1bfd7355495b01e72da8aaff3aab5654a1d47b6456f4d03",
 str(PLAN.parent / "schedule.json"): "734f61da3044e923934ec5bdaac7c533390c10ace21c559032415f1077c2585f",
 str(ROOT / "scripts/research/mac-index-runtime/analyze_series.py"): "f9c8685c7ea7d8d9c4108f36bc42cda49761b6a0623aceb93b288de2956a4448",
 str(MASKER): "07bec79a43df16b0a538453ce3d79fd88944f47f8afc6a0c9811c31ea81c7335",
 str(SOURCE_FREEZE): "03c2554e6d32657248ca4154a81bd893890a2aaf37d330faee15985292362d09",
}
def sha(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def pin(path):
    path = Path(path)
    return dict(path=str(path), bytes=path.stat().st_size, sha256=sha(path))
def save(value):
    temporary = HERE / "receipt.tmp"
    with temporary.open("x") as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")
    temporary.replace(HERE / "receipt.json")
def verify():
    for path, digest in EXPECTED.items():
        assert sha(path) == digest, "Changed frozen source/plan: " + path
assert not (HERE / "receipt.json").exists(), "Preserve previous attempt"
verify()
plan = json.loads(PLAN.read_bytes())
assert plan["phase"] == "working80" and plan["count"] == 80
commands = plan["commands"]
assert commands["cwd"] == str(ROOT)
analysis_argv = commands["analyze"]
assert analysis_argv[3] == plan["analyzer"]["path"] and "--output" in analysis_argv
analysis_output = Path(analysis_argv[analysis_argv.index("--output") + 1])
assert analysis_output == PLAN.parent / "analysis.json" and not analysis_output.exists()
assert not PACKETS.exists()
mask_argv = ["/usr/bin/python3", "-S", "-B", str(MASKER),
            "--phase", "working80", "--plan", str(PLAN),
            "--plan-sha256", EXPECTED[str(PLAN)],
            "--source-manifest-sha256", EXPECTED[str(SOURCE_FREEZE)],
            "--output", str(PACKETS), "--execute-after-completion"]
state = dict(schema="kat.hy30.working80-data-operation.v1", host_id="m1-max",
             status="starting", phase="working80", started=datetime.datetime.now().astimezone().isoformat(),
             inputs=[pin(path) for path in EXPECTED], stages=[],
             root_source_review_sha256="eb41de85bd62d69c01c473c47d93ba08e2ce86ada644f17136122f27b800b881",
             source_review_provenance="Root provided frozen PASS in task before execution.",
             scope="Pure JSON analyzer then frozen phase masker; no model/runtime generation, no semantic interpretation.",
             numerical_summary_or_private_mapping_displayed=False,
             final100_or_new20_opened=False)
save(state)
try:
    for name, argv, overlay in (
        ("analysis", analysis_argv, commands["environment"]),
        ("blinding", mask_argv, {"PYTHONPATH":"", "PYTHONNOUSERSITE":"1", "PYTHONDONTWRITEBYTECODE":"1"}),
    ):
        step = dict(name=name, argv=argv, cwd=commands["cwd"], environment_overlay=overlay,
                    started=datetime.datetime.now().astimezone().isoformat(), status="running")
        state["stages"].append(step); save(state)
        env = dict(os.environ, **overlay)
        if name == "blinding":
            env.pop("PYTHONHOME", None)
        stdout_path = HERE / (name + ".stdout" + (".private" if name == "analysis" else "") + ".log")
        stderr_path = HERE / (name + ".stderr.private.log")
        with stdout_path.open("xb") as stdout, stderr_path.open("xb") as stderr:
            code = subprocess.run(argv, cwd=commands["cwd"], env=env, stdout=stdout, stderr=stderr, timeout=120).returncode
        stdout_path.chmod(0o400 if name == "analysis" else 0o444)
        stderr_path.chmod(0o400)
        step.update(exit_code=code, status="completed" if code == 0 else "failed",
                    finished=datetime.datetime.now().astimezone().isoformat(),
                    stdout=pin(stdout_path), stderr=pin(stderr_path))
        save(state)
        assert code == 0, "Data operation failed: " + name
        if name == "analysis":
            state["analysis_file"] = pin(analysis_output)
    verify()
    state["public_manifest"] = pin(PACKETS / "packet-manifest.json")
    state["status"] = "completed"
except BaseException as error:
    state["status"] = "failed"
    state["error"] = str(error)
finally:
    state["finished"] = datetime.datetime.now().astimezone().isoformat()
    state["driver"] = pin(__file__)
    save(state)
print(json.dumps(dict(status=state["status"],
                      stages=[dict(name=x["name"], status=x["status"], exit_code=x.get("exit_code")) for x in state["stages"]],
                      receipt=str(HERE / "receipt.json")), ensure_ascii=False))
raise SystemExit(0 if state["status"] == "completed" else 1)
