"""Execute an already frozen E11 build recipe and preserve its unmodified inputs."""
import argparse, datetime, hashlib, json, os, subprocess, time
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument("--preparation",type=Path,required=True)
a=p.parse_args()
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
preparation=a.preparation.resolve()
config=json.loads(preparation.read_text())
host=Path(config["host_root"])
assert host==preparation.parent and host.name.startswith("KatMLXAcceptance-E11-")
assert config["variant"] in ("b0-reconstruction","bn-reconstruction","selected-combination")
assert config["runtime_input_verified"] is True
argv=config["build_argv"]
assert argv[0]=="xcodebuild" and "build-for-testing" in argv and "-jobs" in argv and argv[argv.index("-jobs")+1]=="4"
assert not any(x in argv for x in ("archive","-exportArchive","-allowProvisioningUpdates"))
source=Path(config["source_root"])
out=host/"root-build-r1"
out.mkdir(exist_ok=False)
def verify_sources():
    mismatches=[]
    for rel, pin in config["sources"].items():
        target=source/rel
        if not target.is_file() or target.stat().st_size!=pin["bytes"] or sha(target)!=pin["sha256"]:
            mismatches.append(rel)
    for rel, expected in config["config_sha256"].items():
        if sha(source/rel)!=expected: mismatches.append(rel)
    if mismatches: raise RuntimeError("Frozen sources/settings changed: "+repr(mismatches))
    return len(config["sources"])
receipt={"schema":"kat.e11.root-build.v1","status":"preflight","host_id":"m1-max","variant":config["variant"],
         "preparation":{"path":str(preparation),"bytes":preparation.stat().st_size,"sha256":sha(preparation)},
         "argv":argv,"command_environment":config["command_environment"],"cwd":str(source),
         "started":datetime.datetime.now().astimezone().isoformat(),
         "scope":"Compile/link/build-for-testing only, no test execution, model inference, installation or publication",
         "operation_helper":{"path":str(Path(__file__).resolve()),"sha256":sha(Path(__file__))}}
def save(): (out/"receipt.json").write_text(json.dumps(receipt,indent=2)+"\n")
save()
try:
    brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
    assert brand=="Apple M1 Max"
    receipt["source_files_verified_before"]=verify_sources()
    receipt["status"]="building";save()
    env=os.environ.copy();env.update(config["command_environment"])
    with (out/"build.log").open("x") as log:
        proc=subprocess.Popen(argv,cwd=source,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
        receipt["build_pid"]=proc.pid;save()
        try: rc=proc.wait(timeout=2400)
        except subprocess.TimeoutExpired:
            import signal
            os.killpg(proc.pid,signal.SIGTERM)
            try: proc.wait(timeout=20)
            except subprocess.TimeoutExpired: os.killpg(proc.pid,signal.SIGKILL);proc.wait()
            receipt["timed_out"]=True
            raise
    receipt["exit_code"]=rc
    receipt["source_files_verified_after"]=verify_sources()
    receipt["status"]="build_passed_not_executed" if rc==0 else "build_failed"
    receipt["finished"]=datetime.datetime.now().astimezone().isoformat()
    receipt["log"]={"path":str(out/"build.log"),"bytes":(out/"build.log").stat().st_size,"sha256":sha(out/"build.log")}
    save()
    print(json.dumps({k:receipt[k] for k in ("status","variant","exit_code","source_files_verified_before","source_files_verified_after")}),flush=True)
    raise SystemExit(rc)
except Exception as error:
    receipt.update(status="failed",error_type=type(error).__name__,error=str(error),
                   finished=datetime.datetime.now().astimezone().isoformat())
    save()
    raise
