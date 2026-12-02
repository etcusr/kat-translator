#!/usr/bin/env python3
"""Explicit compilation step; input hashes are verified before invoking clang++."""
import hashlib
import json
import os
import platform
import subprocess
from pathlib import Path

def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

out = Path(__file__).resolve().parent
manifest = json.loads((out / "manifest.json").read_text())
root = Path(manifest["root"])
if platform.system() != "Darwin" or platform.machine() != "arm64":
    raise SystemExit("This recipe is restricted to the verified M1 Max.")
brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
if brand != "Apple M1 Max":
    raise SystemExit("Refusing non-M1-Max build: " + brand)
for row in manifest["inputs"] + manifest["generated"]:
    p = Path(row["path"])
    digest = sha(p)
    if digest != row["sha256"] or p.stat().st_size != row["bytes"]:
        raise SystemExit("Changed build input: " + str(p))
library = Path(manifest["library"])
if library.exists():
    raise SystemExit("Refusing to overwrite an existing research library.")
env = os.environ.copy()
env["DEVELOPER_DIR"] = manifest["developer_dir"]
result = subprocess.run(manifest["compile_argv"], cwd=root, env=env)
if result.returncode:
    raise SystemExit(result.returncode)
digest = sha(library)
receipt = {"library": str(library), "sha256": digest, "bytes": library.stat().st_size,
           "compile_returncode": result.returncode}
with (out / "build-receipt.json").open("x") as h:
    json.dump(receipt, h, indent=2)
    h.write("\n")
print(json.dumps(receipt))
