"""Build the already frozen E05-schema E09 app host; no test execution."""
import argparse, datetime, hashlib, json, os, signal, subprocess
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument("--preparation",type=Path,required=True)
a=p.parse_args()
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
prepared=a.preparation.resolve()
config=json.loads(prepared.read_text())
host=Path(config["host_root"])
assert config["schema"]=="kat.e05.app-host-prepared.v1"
assert host==prepared.parent and host.name=="e05-e09-20261201-r1"
assert host.parent==Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
source=Path(config["source_root"])
assert source==host/"source"
argv=config["build_argv"]
assert argv[0]=="xcodebuild" and "build-for-testing" in argv and argv[argv.index("-jobs")+1]=="4"
assert not any(x in argv for x in ("archive","-exportArchive","-allowProvisioningUpdates"))
assert config["command_environment"]=={"DEVELOPER_DIR":"/Applications/Xcode.app/Contents/Developer","KAT_MAC_SIGNING_IDENTITY":"-"}
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
out=host/"root-build-r1"
out.mkdir(exist_ok=False)
def verify():
    bad=[name for name,digest in config["source_sha256"].items() if sha(source/name)!=digest]
    for name,pin in config["settings"].items():
        if sha(source/name)!=pin["sha256"]: bad.append(name)
    if bad: raise RuntimeError("Frozen source/settings mismatch: "+repr(bad))
    return len(config["source_sha256"])
r={"schema":"kat.e09.app-build.v1","status":"preflight","host_id":"m1-max",
   "preparation":{"path":str(prepared),"sha256":sha(prepared)},
   "helper":{"path":str(Path(__file__).resolve()),"sha256":sha(Path(__file__))},
   "argv":argv,"command_environment":config["command_environment"],"cwd":str(source),
   "started":datetime.datetime.now().astimezone().isoformat(),
   "scope":"Compile/link frozen current sources only; same existing test-host settings; no app/model tests/install/publication"}
def save(): (out/"receipt.json").write_text(json.dumps(r,indent=2)+"\n")
save()
try:
    r["source_files_verified_before"]=verify();r["status"]="building";save()
    env=os.environ.copy();env.update(config["command_environment"])
    with (out/"build.log").open("x") as log:
        proc=subprocess.Popen(argv,cwd=source,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
        r["pid"]=proc.pid;save()
        try: rc=proc.wait(timeout=2400)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid,signal.SIGTERM)
            try: proc.wait(timeout=10)
            except subprocess.TimeoutExpired: os.killpg(proc.pid,signal.SIGKILL);proc.wait()
            r["timed_out"]=True
            raise
    r["exit_code"]=rc;r["source_files_verified_after"]=verify()
    r["status"]="build_passed_not_executed" if rc==0 else "build_failed"
    r["finished"]=datetime.datetime.now().astimezone().isoformat()
    r["log"]={"path":str(out/"build.log"),"bytes":(out/"build.log").stat().st_size,"sha256":sha(out/"build.log")}
    save();print(json.dumps({k:r[k] for k in ("status","exit_code","source_files_verified_before","source_files_verified_after")}),flush=True)
    raise SystemExit(rc)
except Exception as error:
    r.update(status="failed",error_type=type(error).__name__,error=str(error),finished=datetime.datetime.now().astimezone().isoformat())
    save()
    raise
