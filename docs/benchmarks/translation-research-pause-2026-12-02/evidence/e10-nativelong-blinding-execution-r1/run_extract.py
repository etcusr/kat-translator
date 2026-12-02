#!/usr/bin/env python3
"""One-shot data extraction receipt; no models/runtime imports or experiment timing."""
import datetime, hashlib, json, os, subprocess
from pathlib import Path
ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
HERE = Path(__file__).resolve().parent
PREP = BASE / "e10-nativelong-blinding-prep-r1"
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
assert not (HERE / "receipt.json").exists(), "Preserve the previous operation"
assert sha(PREP / "blind_documents.py") == "6381a3c1831f63dd0259393bd2fa2f9453758395f28badd9f920810e4934c40c"
assert sha(PREP / "source-manifest.json") == "bea8d59174f44463ccb2ec049d3b408ef81584a0edddb6e32b9155d7fd140ef7"
peer = BASE / "e10-nativelong-blinding-source-review-r1/review.json"
assert sha(peer) == "b97286e86bc4d1e7ebf77d84823a578762b1755053b64979d44591664ce690c9"
argv = ["/usr/bin/python3", "-S", "-B", str(PREP / "blind_documents.py"),
        "--execute-after-completion", "--candidate-operation-receipt",
        str(BASE / "e10-nativelong-screen-operation-r2/receipt.json"),
        "--output", str(BASE / "e10-nativelong-blind-r1")]
state = dict(schema="kat.nativelong.masking-operation.v1", host_id="m1-max",
             status="starting", argv=argv, cwd=str(ROOT),
             helper=pin(PREP / "blind_documents.py"), source_freeze=pin(PREP / "source-manifest.json"),
             peer_review=pin(peer), started=datetime.datetime.now().astimezone().isoformat(),
             scope="Data-only extraction after root completion/GO and independent frozen source review",
             model_or_runtime_execution=False)
save(state)
env = dict(os.environ, PYTHONPATH="", PYTHONNOUSERSITE="1", PYTHONDONTWRITEBYTECODE="1")
env.pop("PYTHONHOME", None)
try:
    with (HERE / "stdout.log").open("xb") as stdout, (HERE / "stderr.log").open("xb") as stderr:
        code = subprocess.run(argv, cwd=ROOT, env=env, stdout=stdout, stderr=stderr, timeout=120).returncode
    state["exit_code"] = code
    state["status"] = "completed" if code == 0 else "failed"
    if code == 0:
        state["public_manifest"] = pin(BASE / "e10-nativelong-blind-r1/packet-manifest.json")
    assert sha(PREP / "blind_documents.py") == state["helper"]["sha256"]
    assert sha(PREP / "source-manifest.json") == state["source_freeze"]["sha256"]
except BaseException as error:
    state["status"] = "failed"
    state["error"] = str(error)
finally:
    state["finished"] = datetime.datetime.now().astimezone().isoformat()
    state["driver"] = pin(__file__)
    state["stdout"] = pin(HERE / "stdout.log") if (HERE / "stdout.log").is_file() else None
    state["stderr"] = pin(HERE / "stderr.log") if (HERE / "stderr.log").is_file() else None
    save(state)
print(json.dumps(dict(status=state["status"], exit_code=state.get("exit_code"),
                      receipt=str(HERE / "receipt.json")), ensure_ascii=False))
raise SystemExit(0 if state["status"] == "completed" else 1)
