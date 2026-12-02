from pathlib import Path
import subprocess,os,json,time,hashlib,signal
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01/ct2-prep"
SRC=BASE/"CTranslate2-4.9.1"
BUILD=BASE/"build-cpu-4.9.1"
CMAKE=ROOT/".build/translation-experiments-2026-12-01/candidate/build-tools/cmake/data/bin/cmake"
STATE=BASE/"build-cpu-candidate-state.json"
env=dict(os.environ,DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
def save(v):
    t=STATE.with_suffix(".tmp");t.write_text(json.dumps(v,indent=2)+"\n");t.replace(STATE)
def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
state={"started":time.time(),"status":"starting","commands":[],"source_pin_sha256":sha(BASE/"candidate-source-pin.json")}
save(state)
try:
    if subprocess.check_output(["git","-C",str(SRC),"rev-parse","HEAD"],text=True).strip()!="88e735ac42a2a97c7c10daec4e7ce9db49edf562":
        raise RuntimeError("CT2 revision mismatch")
    if BUILD.exists():
        raise FileExistsError("Fresh isolated build required")
    sdk=subprocess.check_output(["xcrun","--sdk","macosx","--show-sdk-path"],env=env,text=True).strip()
    commands=[
      [str(CMAKE),"-S",str(ROOT/"shared/native/OpusRuntime"),"-B",str(BUILD),"-DCMAKE_BUILD_TYPE=Release",
       "-DCMAKE_POLICY_VERSION_MINIMUM=3.5","-DCMAKE_OSX_ARCHITECTURES=arm64",
       "-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0","-DCMAKE_OSX_SYSROOT="+sdk,"-DCT2_SOURCE="+str(SRC),
       "-DSPM_SOURCE="+str(ROOT/"Dependencies/vendor/sentencepiece"),"-DWITH_MPS=OFF"],
      [str(CMAKE),"--build",str(BUILD),"--target","OpusRuntime","--parallel","4"]]
    for n,cmd in enumerate(commands):
        entry={"argv":cmd,"started":time.time(),"log":str(BASE/("build-cpu-candidate-%d.log"%n))}
        state["commands"].append(entry);state["status"]="running";save(state)
        print(json.dumps({"event":"start","step":n}),flush=True)
        with open(entry["log"],"x") as log:
            proc=subprocess.Popen(cmd,cwd=ROOT,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
            entry["pid"]=proc.pid;save(state)
            try:
                entry["exit_code"]=proc.wait(timeout=900)
            except BaseException:
                os.killpg(proc.pid,signal.SIGTERM)
                try:proc.wait(timeout=10)
                except subprocess.TimeoutExpired:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
                raise
        entry["finished"]=time.time();save(state)
        if entry["exit_code"]:raise RuntimeError("Build command failed")
        print(json.dumps({"event":"completed","step":n}),flush=True)
    lib=BUILD/"OpusRuntime.framework/Versions/A/OpusRuntime"
    state.update(status="completed",artifact={"path":str(lib),"bytes":lib.stat().st_size,"sha256":sha(lib)})
except BaseException as e:
    state.update(status="failed",error=str(e),error_type=type(e).__name__)
    raise
finally:
    state["finished"]=time.time();save(state)
