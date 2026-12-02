"""Run four sealed E09 actual app gates with before/after input preservation."""
from pathlib import Path
import datetime,hashlib,json,math,os,signal,subprocess,time
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
HOST=Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e09-20261201-r1")
OUT=BASE/"e09-app-tests-r1"
LAUNCH=HOST/"e09-app-launch-r1/launch.json"
APP=HOST/"DerivedData/Build/Products/Release/Kat translator.app"
CONTENTS=APP/"Contents"
def sha(p):
    d=hashlib.sha256()
    with Path(p).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):d.update(b)
    return d.hexdigest()
def pin(p):return {"path":str(p),"bytes":Path(p).stat().st_size,"sha256":sha(p)}
def read(p):return json.loads(Path(p).read_text())
def checked(r):
    assert pin(r["path"])==r,r["path"]
    return read(r["path"])
def save(name,value): (OUT/name).write_text(json.dumps(value,ensure_ascii=False,indent=2)+"\n")
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
r=read(LAUNCH);assert r["schema"]=="kat.e09.app-launch.v1" and r["expected_tests"]==4
prepared=checked(r["prepared"]);resources=checked(r["resource_receipt"]);stage=checked(r["staging"])
assert pin(r["xctestrun"]["path"])==r["xctestrun"]
oracle=checked(stage["oracle"]);assert pin(stage["observer"]["path"])==stage["observer"]
old=read(BASE/"e05-app-tests-r1/acceptance.json")
assert sha(BASE/"e05-app-tests-r1/acceptance.json")=="a5d0ccf3ee27f8929168da5c468a3c65078c7e02728a6b11fe9919e84a0dd66d"
models=old["model_files"];assert len(models)==28
OUT.mkdir(exist_ok=False)
state={"schema":"kat.e09.app-execution.v1","status":"preflight","host_id":"m1-max",
       "launch":pin(LAUNCH),"helper":pin(Path(__file__)),"argv":r["argv"],
       "environment":r["environment"],"tests":r["tests"],
       "started":datetime.datetime.now().astimezone().isoformat(),
       "scope":"Actual app functionality, no speed claim; owned host/data only"}
def persist(): save("state.json",state)
def verify():
    src=Path(prepared["source_root"])
    for rel,digest in prepared["source_sha256"].items(): assert sha(src/rel)==digest,rel
    for rel,row in prepared["settings"].items(): assert sha(src/rel)==row["sha256"],rel
    for rel,digest in resources["files"].items(): assert sha(CONTENTS/rel)==digest,rel
    for row in models: assert sha(row["destination"])==row["sha256"],row["destination"]
    for row in oracle["provenance"]["model_files"]: assert pin(row["path"])==row
    return {"source_files":len(prepared["source_sha256"]),"settings":len(prepared["settings"]),
            "resource_pins":len(resources["files"]),"retained_model_files":len(models)}
def runtime_inventory():
    rows={}
    for prefix in ("Resources/OpusPython","Resources/python"):
        folder=CONTENTS/prefix
        assert folder.is_dir() and not folder.is_symlink()
        for p in sorted(folder.rglob("*")):
            if p.is_file() and p.name!=".DS_Store":
                assert p.resolve().is_relative_to(CONTENTS.resolve()),str(p)
                rows[p.relative_to(CONTENTS).as_posix()]={"bytes":p.stat().st_size,"sha256":sha(p)}
    assert len(rows)>19000
    return rows
persist()
try:
    state["before"]=verify()
    before=runtime_inventory();save("packaged-runtime-before.json",before)
    state["packaged_runtime_before"]=pin(OUT/"packaged-runtime-before.json")
    versions={}
    for name,expected in {"torch":"2.14.1","transformers":"4.57.6","tokenizers":"0.22.2","sentencepiece":"0.2.2","numpy":"2.4.6","safetensors":"0.8.0"}.items():
        paths=list((CONTENTS/"Resources/OpusPython").glob(name+"-*.dist-info/METADATA"))
        assert len(paths)==1,(name,paths)
        lines=paths[0].read_text().splitlines();v=[x[len("Version: "):] for x in lines if x.startswith("Version: ")]
        assert v==[expected],(name,v);versions[name]={"version":v[0],"metadata":pin(paths[0])}
    state["packaged_package_metadata"]=versions
    env=dict(os.environ,**r["environment"])
    state["status"]="running";persist()
    with (OUT/"tests.log").open("x") as log:
        proc=subprocess.Popen(r["argv"],cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
        state["pid"]=proc.pid;persist()
        try: rc=proc.wait(timeout=1200)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid,signal.SIGTERM)
            try: proc.wait(timeout=10)
            except subprocess.TimeoutExpired: os.killpg(proc.pid,signal.SIGKILL);proc.wait()
            state["timed_out"]=True
            raise
    state["exit_code"]=rc;state["after"]=verify()
    after=runtime_inventory();save("packaged-runtime-after.json",after)
    assert before==after,"Actual packaged runtime file inventory changed"
    state["packaged_runtime_after"]=pin(OUT/"packaged-runtime-after.json")
    state["packaged_runtime_files_unchanged"]=len(after)
    result=r["argv"][r["argv"].index("-resultBundlePath")+1]
    command=["/usr/bin/xcrun","xcresulttool","get","test-results","summary","--path",result]
    with (OUT/"xcresult-summary.json").open("x") as out,(OUT/"xcresult-summary.stderr.log").open("x") as err:
        summary_rc=subprocess.run(command,cwd=ROOT,env=env,stdout=out,stderr=err,timeout=60).returncode
    state["xcresult_summary_argv"]=command;state["xcresult_summary_exit"]=summary_rc
    assert summary_rc==0
    summary=read(OUT/"xcresult-summary.json")
    state["test_counts"]={k:summary.get(k) for k in ("totalTestCount","passedTests","failedTests","skippedTests")}
    state["functional_gate_passed"]=rc==0 and state["test_counts"]=={"totalTestCount":4,"passedTests":4,"failedTests":0,"skippedTests":0}
    state["status"]="completed" if state["functional_gate_passed"] else "failed"
    state["remaining"]="Root checks full E09 outputs, observer trace, actual DYLD/AppPID evidence and no skipped gates"
    state["log"]=pin(OUT/"tests.log");state["finished"]=datetime.datetime.now().astimezone().isoformat();persist()
    print(json.dumps({k:state[k] for k in ("status","exit_code","test_counts","packaged_runtime_files_unchanged")}),flush=True)
    raise SystemExit(0 if state["functional_gate_passed"] else 1)
except Exception as error:
    state.update(status="failed",error_type=type(error).__name__,error=str(error),finished=datetime.datetime.now().astimezone().isoformat())
    persist()
    raise
