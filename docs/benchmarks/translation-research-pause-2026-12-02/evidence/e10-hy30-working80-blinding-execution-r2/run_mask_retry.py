#!/usr/bin/env python3
"""One root-approved working80 masking retry; analyzer is never called."""
import datetime, hashlib, json, os, subprocess
from pathlib import Path
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
HERE=Path(__file__).resolve().parent
REV=BASE/"e10-hy30-finalist-blinding-schema-r2"
PLAN=BASE/"e10-hy30-finalist-working80-r1/plan.json"
PACKETS=BASE/"e10-hy30-finalist-working80-blind-r2"
OLD=BASE/"e10-hy30-working80-blinding-execution-r1"
EXPECTED={
 str(REV/"blind_finalist.py"):"4f0c9da1ccb5499ab63fb1f06777f0e0a8c9ecded0d22c0090695b2ac02e2b31",
 str(REV/"source-manifest.json"):"25e2523900a7e74345bdb4439139feb492334ffb06b77d5f95d5d81cc373b716",
 str(PLAN):"acb0a784e542a679e1bfd7355495b01e72da8aaff3aab5654a1d47b6456f4d03",
 str(OLD/"freeze-manifest.json"):"6969dce5aecf6535913cafeb43e2e76a8e5d94aded9aac9ca10cdfb5f692be5d",
 str(PLAN.parent/"analysis.json"):"254790a03cfe8a55c512237c1d46a5647915c40a33a2ce4f2307e18de8168258"}
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def rec(path):
    path=Path(path);return dict(path=str(path),bytes=path.stat().st_size,sha256=sha(path))
def verify():
    for path,digest in EXPECTED.items():assert sha(path)==digest,"Pinned input changed: "+path
def save(value):
    tmp=HERE/"receipt.tmp"
    with tmp.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2);f.write("\n")
    tmp.replace(HERE/"receipt.json")
assert not (HERE/"receipt.json").exists() and not PACKETS.exists()
verify()
argv=["/usr/bin/python3","-S","-B",str(REV/"blind_finalist.py"),
      "--phase","working80","--plan",str(PLAN),"--plan-sha256",EXPECTED[str(PLAN)],
      "--source-manifest-sha256",EXPECTED[str(REV/"source-manifest.json")],
      "--output",str(PACKETS),"--execute-after-completion"]
state=dict(schema="kat.hy30.working80-mask-retry.v1",host_id="m1-max",status="starting",
    argv=argv,cwd=str(ROOT),input_pins=[rec(path) for path in EXPECTED],
    started=datetime.datetime.now().astimezone().isoformat(),
    root_approved_diff_sha256="fe8a0da65b88400a699f42294b3343fbe3b62edc28dfe7ec1dd1e4acba8289a7",
    root_approval="Explicit source diff approval and one retry authorization before execution",
    analyzer_rerun=False,analysis_contents_read=False,final100_new20_opened=False,
    model_runtime_generation=False,private_mapping_or_timing_displayed=False)
save(state)
env=dict(os.environ,PYTHONPATH="",PYTHONNOUSERSITE="1",PYTHONDONTWRITEBYTECODE="1")
env.pop("PYTHONHOME",None)
try:
    with (HERE/"stdout.log").open("xb") as stdout,(HERE/"stderr.private.log").open("xb") as stderr:
        code=subprocess.run(argv,cwd=ROOT,env=env,stdout=stdout,stderr=stderr,timeout=120).returncode
    state["exit_code"]=code
    state["status"]="completed" if code==0 else "failed"
    if code==0:state["public_manifest"]=rec(PACKETS/"packet-manifest.json")
    verify()
except BaseException as e:
    state["status"]="failed";state["error"]=str(e)
finally:
    state["finished"]=datetime.datetime.now().astimezone().isoformat()
    state["driver"]=rec(__file__)
    state["stdout"]=rec(HERE/"stdout.log") if (HERE/"stdout.log").is_file() else None
    state["stderr"]=rec(HERE/"stderr.private.log") if (HERE/"stderr.private.log").is_file() else None
    save(state)
print(json.dumps(dict(status=state["status"],exit_code=state.get("exit_code"),receipt=str(HERE/"receipt.json"))))
raise SystemExit(0 if state["status"]=="completed" else 1)
