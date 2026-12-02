#!/usr/bin/env python3
import hashlib,json,os,platform,subprocess
from pathlib import Path
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
out=Path(__file__).resolve().parent;p=json.loads((out/"plan.json").read_text())
assert platform.system()=="Darwin" and subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
for x in p["planner_sources"]:
    assert sha(x["frozen_path"])==x["sha256"],x
binary=Path(p["swift_planner"])
assert not binary.exists(),"Do not overwrite a retained planner"
env=os.environ.copy();env["DEVELOPER_DIR"]="/Applications/Xcode.app/Contents/Developer"
result=subprocess.run(p["planner_compile_argv"],env=env,check=True)
with (out/"planner-build-receipt.json").open("x") as f:
    json.dump(dict(status="compiled",binary=str(binary),sha256=sha(binary),
        source_sha256={x["relative"]:x["sha256"] for x in p["planner_sources"]},
        argv=p["planner_compile_argv"]),f,indent=2);f.write("\n")
