from pathlib import Path
import hashlib,json,os,subprocess,time
root=Path("<REPO>")
host=Path("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-20261201-r1")
r=json.loads((host/"e05-run/launch.json").read_text())
out=root/".build/translation-continuation-2026-12-01/e05-app-tests-r1";out.mkdir()
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
for key in ("prepared","resource_receipt","xctestrun"):
    assert sha(r[key]["path"])==r[key]["sha256"],key
state={"status":"running","started":time.time(),"argv":r["argv"],"environment":r["environment"],"tests":r["tests"],"launch_sha256":sha(host/"e05-run/launch.json")}
def save():(out/"state.json").write_text(json.dumps(state,indent=2)+"\n")
save()
try:
    with (out/"tests.log").open("x") as log:
        proc=subprocess.Popen(r["argv"],cwd=root,env=dict(os.environ,**r["environment"]),stdout=log,stderr=subprocess.STDOUT)
        state["pid"]=proc.pid;save()
        state["exit_code"]=proc.wait(timeout=1200)
    state["status"]="completed" if state["exit_code"]==0 else "failed"
except BaseException as e:
    state.update(status="failed",error=str(e),error_type=type(e).__name__);raise
finally:
    state["finished"]=time.time();save()
print(json.dumps({k:v for k,v in state.items() if k not in ["argv","environment"]}))
