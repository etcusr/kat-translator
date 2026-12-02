#!/usr/bin/env python3
"""Future explicit test-only append. Never builds or runs tests; preserves exact registered prefix."""
import argparse
import hashlib
import json
from pathlib import Path
import os
import subprocess

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01/e09-app-gate-prep"
REGISTERED = ROOT / "apps/macos/tests/runtime/OpusGPUIntegrationTests.swift"
PREFIX_BYTES = 34166
PREFIX_SHA256 = "32eb8a5d37bc9ef1221a6083a6d088aefdb231bb0c1f10c6ab6312633a8136f4"
APPEND_SHA256 = "0af9dc48b45f45d9c8214ef0457cff6f2f83978917d48dccdef7a6ae1a642eff"
METHODS = [
    "testE09DefaultScalarProfilesAndRecovery",
    "testE09ObservedGenerateProfilesAndTextParity",
    "testE09ReadyBigTextOCRCancellationAndReuse",
]

def require(value, message):
    if not value:
        raise RuntimeError(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

def save(path, data):
    with path.open("xb") as stream:
        stream.write(data)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["check", "apply"])
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    require(subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"],
                                   text=True).strip() == "Apple M1 Max", "M1 Max only")
    original = REGISTERED.read_bytes()
    addition = (BASE / "e09_app_tests_append.swift").read_bytes()
    require(len(original) == PREFIX_BYTES and sha(original) == PREFIX_SHA256,
            "Registered prefix changed; review ownership and make a new preparation, never overwrite")
    require(sha(addition) == APPEND_SHA256, "Reviewed append changed")
    for method in METHODS:
        require(method.encode() not in original and addition.count(("func " + method).encode()) == 1,
                "Unexpected method presence")
    proposed = original + b"\n" + addition
    require(proposed[:PREFIX_BYTES] == original, "Prefix must remain byte-identical")
    receipt = dict(schema=1, mode=args.mode, registered=str(REGISTERED),
                   before=dict(bytes=len(original), sha256=sha(original)),
                   append=dict(path=str(BASE / "e09_app_tests_append.swift"),
                               bytes=len(addition), sha256=sha(addition)),
                   after=dict(bytes=len(proposed), sha256=sha(proposed)),
                   methods=METHODS, project_settings_modified=False,
                   runtime_build_tests_executed=False,
                   scope="Only exact registered test append; production worker admission is external")
    if args.mode == "apply":
        require(args.output is not None, "A fresh local receipt directory is required")
        output = args.output.resolve()
        require(output.parent == BASE and output.name.startswith("registered-append-") and
                not output.exists(), "Use a fresh direct owned receipt directory")
        output.mkdir()
        save(output / "OpusGPUIntegrationTests.before.swift", original)
        staged = output / "OpusGPUIntegrationTests.after.swift"
        save(staged, proposed)
        os.chmod(staged, REGISTERED.stat().st_mode & 0o777)
        # Recheck ownership boundary immediately before the only source mutation.
        require(REGISTERED.read_bytes() == original, "Registered source changed during preparation")
        temporary = output / "registered-replacement.swift"
        save(temporary, proposed)
        os.chmod(temporary, REGISTERED.stat().st_mode & 0o777)
        os.replace(temporary, REGISTERED)
        require(REGISTERED.read_bytes() == proposed, "Written test source differs")
        save(output / "receipt.json", (json.dumps(receipt, ensure_ascii=False, indent=2) + "\n").encode())
    print(json.dumps(receipt, ensure_ascii=False))

if __name__ == "__main__":
    main()
