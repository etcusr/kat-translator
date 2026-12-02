#!/usr/bin/env python3
"""Future root-only E09 app fixture staging. No imports/build/inference/download.
Requires successful scalar bridge v2, accepted actual E05 batch outputs and a new E05 child host.
This mode DOES hash the 18 retained public model files: run only in root's permitted M1 window.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import time

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
PARENT = Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
OLD_APP = BASE / "e05-app-tests-r1"
MODEL = PARENT / "e05-20261201-r1/public-fixtures/opus-big"
E05_PINS = {
    "acceptance.json": "a5d0ccf3ee27f8929168da5c468a3c65078c7e02728a6b11fe9919e84a0dd66d",
    "state.json": "d7d9d528ecb453c5b42acb04520210ce4eb453a396985ba0493464754f12251e",
    "xcresult-summary.json": "27a7da08c927b3642a27b4e45f6cad4e0054aeaeba96d9d9f6358b30d89d884e",
    "app-outputs.json": "4af199ecff48aa87136c261667837cdb9bfa3e07960b25315dfc176ecd291277",
}
BRIDGE_HELPER = dict(path=str(BASE / "e09-scalar-bridge-prep/scalar_bridge.py"),
                     bytes=35442,
                     sha256="32c3079168c338be01f0c571f978a2d9eda063a5e45888b4e26a08efda58e405")
IDS = ["bridge-en-ru", "bridge-en-uk", "bridge-en-be",
       "bridge-ru-en", "bridge-uk-en", "bridge-be-en"]

def require(value, message):
    if not value:
        raise RuntimeError(message)

def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def pin(path):
    path = Path(path).resolve()
    return dict(path=str(path), bytes=path.stat().st_size, sha256=sha(path))

def read(path):
    path = Path(path)
    require(path.stat().st_size <= 64 * 1024 * 1024, "Oversized metadata")
    return json.loads(path.read_text())

def checked(record):
    require(pin(record["path"]) == record, "Pinned file changed: " + record["path"])
    return read(record["path"])

def save(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")

def stage(args):
    require(subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"],
                                    text=True).strip() == "Apple M1 Max", "M1 Max only")
    host = args.host_root.resolve()
    require(host.parent == PARENT and host.name.startswith("e05-e09-"), "Fresh E09 child host")
    app_prep = read(host / "preparation.json")
    require(app_prep["schema"] == "kat.e05.app-host-prepared.v1" and
            app_prep["host_root"] == str(host), "Use exact E05 prepared host")
    freeze = checked(app_prep["freeze"])
    completed = read(args.bridge_completed)
    require(completed["status"] == "completed" and completed["total_scalar_run_requests"] == 220,
            "The actual scalar execution must have completed")
    prepared_pin = completed["prepared"]
    prepared = checked(prepared_pin)
    require(prepared["schema"] == "kat.e09.scalar-bridge-prepared.v2", "Only reviewed bridge v2")
    require(prepared["helper"] == BRIDGE_HELPER and
            pin(BRIDGE_HELPER["path"]) == BRIDGE_HELPER, "Exact reviewed bridge helper required")
    inputs = {Path(x["path"]).name: x for x in prepared["inputs"]}
    for name in ("baseline_opus_gpu.py", "candidate_scalar_ruen_opus_gpu.py"):
        require(pin(inputs[name]["path"]) == inputs[name], "Prepared worker input changed: " + name)
    decision = checked(completed["comparison"])
    operations = checked(completed["operations"])
    require(decision["status"] == "FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED" and
            decision["prepared"] == prepared_pin and decision["operations"] == completed["operations"] and
            decision["confirmation_profile_matches"] == 200 and
            decision["ready_batch_AST_unchanged"] is True and
            decision["ready_batch_executed"] is False, "Exact successful functional bridge")
    require(operations["status"] == "completed" and operations["prepared"] == prepared_pin and
            len(operations["operations"]) == len(decision["variants"]) == 2, "Two actual operations")
    summaries = [checked(record) for record in decision["variants"]]
    for role, summary, operation in zip(("baseline", "candidate"), summaries, operations["operations"]):
        require(summary["status"] == "passed" and summary["variant"] == role and
                summary["prepared"] == prepared_pin and summary["routing_requests"] == 6 and
                summary["confirmation_requests"] == 100 and operation["role"] == role and
                operation["exit_code"] == 0 and operation["timed_out"] is False and
                operation["prepared"] == prepared_pin and operation["pid"] == summary["actual_pid"],
                "Successful matching process exit and summary required")
        expected_argv = [prepared["executable"], "-S", "-B", BRIDGE_HELPER["path"],
            "probe", "--prepared", prepared_pin["path"],
            "--before", summary["before_verification"]["path"], "--variant", role,
            "--output", str(Path(summary["raw"]["path"]).parent)]
        require(operation["argv"] == expected_argv and
                operation["environment"] == prepared["environment"],
                "Actual bridge argv/environment/variant must match the pinned prepared inputs")
        require(pin(operation["log"]["path"]) == operation["log"], "Actual process log changed")
        require(pin(summary["raw"]["path"]) == summary["raw"], "Successful variant raw evidence changed")
        before = checked(summary["before_verification"])
        require(before["status"] == "verified" and before["phase"] == "before" and
                before["prepared"] == prepared_pin, "Actual model/runtime preflight required")
    require(summaries[0]["actual_pid"] != summaries[1]["actual_pid"], "Independent scalar processes")
    after = checked(decision["after_verification"])
    require(after["status"] == "verified" and after["phase"] == "after" and
            after["prepared"] == prepared_pin and
            after["started_unix"] >= max(x["finished_unix"] for x in summaries),
            "Actual postflight must follow both scalar probes")
    candidate = inputs["candidate_scalar_ruen_opus_gpu.py"]
    require(pin(candidate["path"]) == candidate, "Prepared candidate worker changed")
    require(app_prep["source_sha256"]["shared/native/OpusGPU/opus_gpu.py"] == candidate["sha256"] and
            freeze["overlays"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"] == candidate["sha256"],
            "Host does not contain the exact successful candidate worker")
    scalar = []
    raw_pin = summaries[1]["raw"]
    require(pin(raw_pin["path"]) == raw_pin, "Candidate routing evidence changed")
    routes = {}
    # Only routing rows become fixtures. Confirmation100 texts are never emitted or selected here.
    with Path(raw_pin["path"]).open() as stream:
        for line in stream:
            if '"routing"' not in line:
                continue
            row = json.loads(line)
            if row.get("type") == "request" and row.get("category") == "routing":
                require(row["id"] not in routes, "Duplicate route row")
                routes[row["id"]] = row
    require(set(routes) == set(IDS), "Exactly six source-owned routing cards required")
    for identifier in IDS:
        row = routes[identifier]
        item, response = row["input"], row["response"]
        beam = 3 if (item["source"], item["target"]) in {("en", "ru"), ("ru", "en")} else 5
        require(item["id"] == identifier and row["expected_beam"] == beam and
                response.get("code") == 0 and response.get("device") == "mps:0" and
                response.get("precision") == "float16" and response.get("text") and
                len(row["generation"]) == 1, "Successful exact route response")
        generation = row["generation"][0]
        require(generation["profile"] == dict(num_beams=beam, max_new_tokens=512,
                    do_sample=False, same_stopping_object=True) and generation["raw_generated_token_ids"],
                "Actual observed scalar profile required")
        scalar.append(dict(id=identifier, source=item["source"], target=item["target"], text=item["text"],
                           expected=response["text"], beam=beam,
                           tokenIDs=generation["raw_generated_token_ids"]))
    old = {}
    for name, digest in E05_PINS.items():
        require(sha(OLD_APP / name) == digest, "Retained E05 evidence changed")
        old[name] = read(OLD_APP / name)
    acceptance, state, result = old["acceptance.json"], old["state.json"], old["xcresult-summary.json"]
    require(acceptance["status"] == "pass" and
            [acceptance["tests_passed"], acceptance["tests_failed"], acceptance["tests_skipped"]] == [7, 0, 0] and
            state["status"] == "completed" and state["exit_code"] == 0 and
            [result["passedTests"], result["failedTests"], result["skippedTests"]] == [7, 0, 0],
            "Retained E05 actual app acceptance required")
    groups = {x["name"]: x for x in old["app-outputs.json"]}
    items, document = groups["big-scalar-and-ocr"], groups["big-ready-text"]
    require(len(items["sources"]) == len(items["outputs"]) == 8 and
            document["sources"] == ["\n\n".join(items["sources"])] and
            document["outputs"] == ["\n\n".join(items["outputs"])], "Exact retained actual batch8 with beam5 outputs")
    # Bind the reused app fixture tree to the same 18 source model hashes used by the bridge.
    bridge_root = Path(prepared["model_binding"]["model_root"])
    expected = {}
    for item in prepared["model_binding"]["files"]:
        relative = Path(item["path"]).relative_to(bridge_root).as_posix()
        require(relative not in expected, "Duplicate model file")
        expected[relative] = dict(bytes=item["bytes"], sha256=item["sha256"])
    old_files = {Path(x["destination"]).relative_to(MODEL).as_posix(): x["sha256"]
                 for x in acceptance["model_files"] if Path(x["destination"]).is_relative_to(MODEL)}
    require(len(expected) == len(old_files) == 18 and
            old_files == {key: value["sha256"] for key, value in expected.items()}, "Different Big weights")
    actual = {p.relative_to(MODEL).as_posix() for p in MODEL.rglob("*")
              if p.is_file() and p.name != ".DS_Store"}
    require(actual == set(expected), "Actual Big fixture inventory changed")
    verified = []
    for relative, metadata in sorted(expected.items()):
        path = MODEL / relative
        require(not path.is_symlink() and path.resolve() == path and
                path.stat().st_size == metadata["bytes"] and sha(path) == metadata["sha256"],
                "Retained model bytes changed: " + relative)
        verified.append(dict(path=str(path), **metadata))
    output = host / args.output_name
    require(output.parent == host and args.output_name.startswith("e09-") and not output.exists(),
            "Use a fresh direct E09 input directory")
    observer = Path(__file__).with_name("observe_packaged_worker.py")
    output.mkdir()
    target = output / "observe_packaged_worker.py"
    shutil.copy2(observer, target)
    require(sha(target) == sha(observer), "Observer copy changed")
    oracle = dict(schema=1, candidateWorkerSHA256=candidate["sha256"], modelRoot=str(MODEL),
        scalar=scalar, ready=dict(inputs=items["sources"], outputs=items["outputs"],
                                 documentOutput=document["outputs"][0]),
        observer=dict(path=str(target), sha256=sha(target)),
        provenance=dict(bridge_completed=pin(args.bridge_completed), prepared=prepared_pin,
            decision=completed["comparison"], routing_raw=raw_pin,
            retained_E05={name: pin(OLD_APP / name) for name in E05_PINS},
            model_files=verified, model_verification_unix=time.time(),
            scope="Functionality only; app timing admission is a separate root decision"))
    save(output / "oracle.json", oracle)
    save(output / "staging.json", dict(status="staged_verified_not_run", helper=pin(__file__),
        prepared_host=pin(host / "preparation.json"), oracle=pin(output / "oracle.json"),
        observer=pin(target), model_files_verified=18, no_model_copy=True,
        tests_environment=dict(KAT_E09_APP_TEST="1", KAT_E09_APP_ORACLE=str(output / "oracle.json"),
                               KAT_E09_APP_ORACLE_SHA256=sha(output / "oracle.json"))))
    print(json.dumps(dict(output=str(output), oracle_sha256=sha(output / "oracle.json"),
                          scalar_cases=6, retained_batch_items=8, models_verified=18)))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bridge-completed", type=Path, required=True)
    parser.add_argument("--host-root", type=Path, required=True)
    parser.add_argument("--output-name", default="e09-app-inputs-r1")
    stage(parser.parse_args())
