from pathlib import Path
import hashlib,json,os,subprocess,time
root=Path("<REPO>")
host=Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1")
r=json.loads((host/"preparation.json").read_text())
out=root/".build/translation-continuation-2026-12-01/e05-app-build-r1"
out.mkdir()
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
state={"status":"running","started":time.time(),"argv":r["build_argv"],"environment":r["command_environment"],"preparation_sha256":sha(host/"preparation.json")}
def save():(out/"state.json").write_text(json.dumps(state,indent=2)+"\n")
save()
try:
    for name,digest in r["source_sha256"].items():
        assert sha(Path(r["source_root"])/name)==digest,name
    with (out/"build.log").open("x") as log:
        proc=subprocess.Popen(r["build_argv"],cwd=r["source_root"],env=dict(os.environ,**r["command_environment"]),stdout=log,stderr=subprocess.STDOUT)
        state["pid"]=proc.pid;save()
        state["exit_code"]=proc.wait(timeout=1800)
    state["settings_preserved"]={name:sha(Path(r["source_root"])/name)==row["sha256"] for name,row in r["settings"].items()}
    assert all(state["settings_preserved"].values())
    state["status"]="completed" if state["exit_code"]==0 else "failed"
except BaseException as e:
    state.update(status="failed",error=str(e),error_type=type(e).__name__)
    raise
finally:
    state["finished"]=time.time();save()
print(json.dumps({k:v for k,v in state.items() if k not in ["argv","environment"]}))
