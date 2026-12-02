#!/usr/bin/env python3
"""Explicit future build only; root reserves the heavy-work window."""
import hashlib,json,os,platform,subprocess
from pathlib import Path
def sha(p):
    h=hashlib.sha256()
    with Path(p).open("rb") as f:
        while b:=f.read(1024*1024):h.update(b)
    return h.hexdigest()
out=Path(__file__).resolve().parent
m=json.loads((out/"manifest.json").read_text())
assert platform.system()=="Darwin" and platform.machine()=="arm64"
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
for row in m["inputs"]+m["generated"]:
    p=Path(row["path"])
    assert p.stat().st_size==row["bytes"] and sha(p)==row["sha256"],str(p)
lib=Path(m["library"]);assert not lib.exists(),"Do not overwrite a retained native bridge"
env=dict(os.environ);env["DEVELOPER_DIR"]=m["developer_dir"]
answer=subprocess.run(m["compile_argv"],env=env,cwd=m["root"])
assert answer.returncode==0,answer.returncode
with (out/"build-receipt.json").open("x") as f:
    json.dump({"status":"compiled","library":str(lib),"sha256":sha(lib),
        "bytes":lib.stat().st_size,"manifest_sha256":sha(out/"manifest.json"),
        "argv":m["compile_argv"]},f,indent=2);f.write("\n")
