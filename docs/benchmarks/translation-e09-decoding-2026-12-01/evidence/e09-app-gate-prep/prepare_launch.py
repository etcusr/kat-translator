#!/usr/bin/env python3
"""Prepare a fresh E09 xctestrun from the unchanged E05 seal. Does not launch anything."""
import argparse
import copy
import hashlib
import json
from pathlib import Path
import plistlib
import runpy

ROOT = Path("<REPO>")
PARENT = Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
E06 = ROOT / "scripts/research/mac-index-runtime/e06_app_confirmation.py"
E06_SHA = "9a2f14f0b2dfaee4c1652082903ff1732d543d85267cc368ea955380054293fa"
TESTS = ["MacRuntimeTests/OpusGPUIntegrationTests/" + name for name in (
    "testE09DefaultScalarProfilesAndRecovery",
    "testE09ObservedGenerateProfilesAndTextParity",
    "testE09ReadyBigTextOCRCancellationAndReuse",
    "testRealDirectionsReadyBatchAndScalarParity")]

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def read(path):
    return json.loads(Path(path).read_text())

def pin(path):
    path = Path(path).resolve()
    return dict(path=str(path), bytes=path.stat().st_size, sha256=sha(path))

def checked(record):
    require(pin(record["path"]) == record, "Pinned input changed")
    return read(record["path"])

def prepare(args):
    launch = read(args.sealed_launch)
    require(launch["schema"] == "kat.e05.app-host-launch.v1", "Use unchanged E05 resource seal")
    prepared = checked(launch["prepared"])
    host = Path(prepared["host_root"]).resolve()
    require(host.parent == PARENT and host.name.startswith("e05-e09-"), "Only the new E09 host")
    require(launch["tests"] == prepared["tests"] == TESTS, "Four exact registered app cases")
    require(pin(launch["xctestrun"]["path"]) == launch["xctestrun"], "Original sealed xctestrun changed")
    resources = checked(launch["resource_receipt"])
    staged = read(args.staging)
    require(staged["status"] == "staged_verified_not_run" and
            staged["prepared_host"] == launch["prepared"] and staged["model_files_verified"] == 18,
            "Require exact verified fixture staging")
    oracle = checked(staged["oracle"])
    require(pin(staged["observer"]["path"]) == staged["observer"], "Observer changed")
    require(resources["files"]["Resources/OpusPython/opus_gpu.py"] == oracle["candidateWorkerSHA256"],
            "Resource seal and scalar bridge disagree")
    require(Path(staged["oracle"]["path"]).is_relative_to(host), "Own host oracle required")
    require(sha(E06) == E06_SHA, "Frozen E06 lookup policy changed")
    policy_module = runpy.run_path(str(E06))  # stdlib-only; no E06 schedule/fixture/run entry invoked.
    tree = plistlib.loads(Path(launch["xctestrun"]["path"]).read_bytes())
    target = policy_module["target_of"](tree)
    require(target["OnlyTestIdentifiers"] == [x.split("/", 1)[1] for x in TESTS],
            "Exact test selection changed")
    policy = policy_module["bundled_runtime_policy"](target, launch["resource_receipt"])
    policy_module["apply_bundled_runtime_policy"](target, policy)
    for key in ("EnvironmentVariables", "TestingEnvironmentVariables"):
        target.setdefault(key, {}).update(staged["tests_environment"])
    out = host / args.output_name
    require(out.parent == host and args.output_name.startswith("e09-") and not out.exists(),
            "Use a fresh direct E09 launch directory")
    result = host / args.result_name
    require(result.parent == host and args.result_name.endswith(".xcresult") and not result.exists(),
            "Fresh result path required")
    out.mkdir()
    xctestrun = out / "E09.xctestrun"
    xctestrun.write_bytes(plistlib.dumps(tree))
    argv = copy.deepcopy(launch["argv"])
    argv[argv.index("-xctestrun") + 1] = str(xctestrun)
    argv[argv.index("-resultBundlePath") + 1] = str(result)
    receipt = dict(schema="kat.e09.app-launch.v1", status="prepared_not_run",
        parent_launch=pin(args.sealed_launch), prepared=launch["prepared"],
        resource_receipt=launch["resource_receipt"], staging=pin(args.staging),
        xctestrun=pin(xctestrun), helpers=dict(adapter=pin(__file__), lookup_policy=pin(E06)),
        runtime_lookup_policy=policy, tests=TESTS, expected_tests=4, environment=launch["environment"],
        argv=argv, requirements=[
            "Root separately admitted actual scalar timing before this app gate",
            "Source/settings/resource pins remain unchanged before and after",
            "All four cases pass with zero skips",
            "Six default scalar exact outputs, six observed generation/token profiles, actual batch8 shape",
            "Actual retained E05 batch5 Text/OCR outputs and existing CPU batch2 lifecycle",
            "Cancellation is request-level unless native phase was separately observed",
            "DYLD native evidence uses E09_APP_JSON appPID and verified embedded Opus path",
            "Retained model verification before/after; no aggregate speed claim from smoke"])
    with (out / "launch.json").open("x") as stream:
        json.dump(receipt, stream, ensure_ascii=False, indent=2)
        stream.write("\n")
    print(str(out / "launch.json"))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sealed-launch", type=Path, required=True)
    parser.add_argument("--staging", type=Path, required=True)
    parser.add_argument("--output-name", default="e09-app-launch-r1")
    parser.add_argument("--result-name", default="E09AppAcceptance-r1.xcresult")
    prepare(parser.parse_args())
