#!/usr/bin/env python3
"""Shared strict sequential launcher helpers for isolated CT2 research stages."""
import hashlib
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import time

ROOT=Path(__file__).resolve().parents[3]
RESEARCH=ROOT/"scripts/research/mac-index-runtime"
PREP=ROOT/".build/translation-continuation-2026-12-01/ct2-prep"
OLD=ROOT/".build/translation-experiments-2026-12-01"
PYHOME=ROOT/"Dependencies/build/macos15/StandalonePython/python"
PYTHON=PYHOME/"bin/python3.11"
FROZEN=ROOT/"Dependencies/build/opus-gpu/OpusPython"
CMAKE=OLD/"candidate/build-tools/cmake/data/bin/cmake"
METRICS=ROOT/".build/mac-index-runtime/libmetrics.dylib"

def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda:stream.read(1024*1024),b""):h.update(chunk)
    return h.hexdigest()

def save(path,value):
    path=Path(path);tmp=path.with_suffix(path.suffix+".tmp")
    tmp.write_text(json.dumps(value,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
    tmp.replace(path)

def artifact(path):
    path=Path(path).resolve()
    return dict(path=str(path),bytes=path.stat().st_size,sha256=sha(path))

def guard():
    if platform.system()!="Darwin":raise RuntimeError("Only M1 Max is authorized")
    brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
    if brand!="Apple M1 Max":raise RuntimeError("Only M1 Max is authorized")
    return dict(cpu=brand,memory_bytes=int(subprocess.check_output(["sysctl","-n","hw.memsize"],text=True)))

def environment(pytorch=False):
    return dict(PYTHONHOME=str(PYHOME),PYTHONPATH=str(FROZEN) if pytorch else "",
        PYTHONNOUSERSITE="1",PYTHONDONTWRITEBYTECODE="1",HF_HUB_OFFLINE="1",
        TRANSFORMERS_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1",TOKENIZERS_PARALLELISM="false",
        PYTORCH_ENABLE_MPS_FALLBACK="0",PYTORCH_MPS_FAST_MATH="0",
        DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")

def verify_manifest(manifest,base=None):
    """Rehash all declared artifacts before scheduling. Resolve records explicitly."""
    manifest=Path(manifest);data=json.loads(manifest.read_text())
    records=data.get("artifacts")
    if not isinstance(records,list) or not records:raise ValueError("Nonempty artifact manifest required")
    base=Path(base) if base is not None else ROOT
    checked=[]
    for record in records:
        path=Path(record["path"]);path=path if path.is_absolute() else base/path
        if not path.is_file() or path.stat().st_size!=record["bytes"] or sha(path)!=record["sha256"]:
            raise RuntimeError("Changed model artifact: "+str(path))
        checked.append(artifact(path))
    return dict(source_manifest=artifact(manifest),artifacts=checked)

class Stage:
    def __init__(self,path,name):
        self.hardware=guard()
        self.out=Path(path).resolve();self.out.mkdir(parents=True,exist_ok=False)
        self.state=dict(stage=name,status="preflight",started=time.time(),hardware=self.hardware,commands=[],scenarios={})
        self.persist()
    def persist(self):save(self.out/"state.json",self.state)
    def run(self,name,argv,env=None,timeout=900):
        entry=dict(name=name,argv=list(map(str,argv)),started=time.time(),log=str(self.out/(name+".log")))
        self.state["commands"].append(entry);self.state["status"]="running";self.persist()
        print(json.dumps(dict(event="start",name=name)),flush=True)
        with open(entry["log"],"x") as log:
            proc=subprocess.Popen(entry["argv"],cwd=ROOT,
                env=dict(os.environ,**(env if env is not None else environment())),
                stdin=subprocess.DEVNULL,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
            entry["pid"]=proc.pid;self.persist()
            try:entry["exit_code"]=proc.wait(timeout=timeout)
            except BaseException as error:
                os.killpg(proc.pid,signal.SIGTERM)
                try:proc.wait(timeout=5)
                except subprocess.TimeoutExpired:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
                entry.update(error=str(error),error_type=type(error).__name__,exit_code=proc.returncode)
                entry["finished"]=time.time();self.persist();raise
        entry["finished"]=time.time();self.persist()
        if entry["exit_code"]:raise RuntimeError(name+" exited "+str(entry["exit_code"]))
        print(json.dumps(dict(event="completed",name=name)),flush=True)
    def scenario(self,name,operation):
        record=dict(status="running",started=time.time());self.state["scenarios"][name]=record;self.persist()
        try:
            result=operation()
            record.update(status="completed",finished=time.time(),result=result)
            self.persist();return True
        except Exception as error:
            record.update(status="blocked",finished=time.time(),error=str(error),error_type=type(error).__name__)
            self.persist();print(json.dumps(dict(event="blocked",scenario=name,error=str(error))),flush=True)
            return False
    def finish(self):
        blocked=any(x["status"]!="completed" for x in self.state["scenarios"].values())
        self.state.update(status="completed_with_blockers" if blocked else "completed",finished=time.time())
        self.persist()

def native_argv(library,model,manifest,device,compute,corpus,direction_map=None,
                residency=1,batch_size=1,conditioning=1,repeats=1,order="shuffle",beam=5):
    argv=[str(PYTHON),"-S","-B",str(RESEARCH/"ct2_bench.py"),
          "--model",str(Path(model).resolve()),"--library",str(Path(library).resolve()),
          "--manifest",str(Path(manifest).resolve()),"--metrics",str(METRICS),
          "--corpus",str(Path(corpus).resolve()),"--device",device,"--compute",compute,
          "--expected-compute",compute,"--residency",str(residency),"--batch-size",str(batch_size),
          "--conditioning-passes",str(conditioning),"--repeats",str(repeats),"--order",order,
          "--beam",str(beam),"--token-budget","960","--unload-check"]
    if direction_map:argv+=["--direction-map",str(Path(direction_map).resolve())]
    return argv

def product_argv(engine,model,manifest,corpus,library=None,direction_map=None):
    argv=[str(PYTHON),"-S","-B",str(RESEARCH/"ct2_product_control.py"),
        "--engine",engine,"--model",str(Path(model).resolve()),"--manifest",str(Path(manifest).resolve()),
        "--metrics",str(METRICS),"--corpus",str(Path(corpus).resolve()),"--repeats","1"]
    if library:argv+=["--library",str(Path(library).resolve())]
    if direction_map:argv+=["--direction-map",str(Path(direction_map).resolve())]
    return argv

def schedule(stage,name,variants,corpus,seed=4100,repeats=1,smoke=False,allowed_skips=None):
    """Three alternating same-seed pairs plus exact first/end baseline control."""
    cases=json.loads(Path(corpus).read_text())["cases"];ids=[x["id"] for x in cases]
    sequence=[("baseline",1),("candidate",1)] if smoke else [
        ("baseline",1),("candidate",1),("candidate",2),("baseline",2),
        ("baseline",3),("candidate",3),("baseline",0)]
    runs=[]
    for num,(variant,pair) in enumerate(sequence,1):
        template=variants[variant];rid=name+"-%02d-"%num+variant
        result=stage.out/(rid+".jsonl")
        argv=list(template["argv"])+["--output",str(result),"--label",rid,"--order-seed",str(seed+(pair or 1))]
        run=dict(id=rid,variant=template["label"],argv=argv,result=str(result),
            environment=template.get("environment",environment()),expected_ids=ids,expected_passes=repeats,
            time_key="request_seconds",timeout_seconds=template.get("timeout_seconds",1200))
        if allowed_skips:run["allowed_skips"]=allowed_skips
        runs.append(run)
    path=stage.out/(name+"-schedule.json")
    save(path,dict(cwd=str(ROOT),environment=environment(),runs=runs,
        pairing_scope="Each case ID is one document/turn; repeated runs do not create new quality examples."))
    return path,runs

def execute_series(stage,name,variants,corpus,seed=4100,repeats=1,smoke=False,allowed_skips=None):
    config,runs=schedule(stage,name,variants,corpus,seed,repeats,smoke,allowed_skips)
    receipts=stage.out/(name+"-receipts")
    stage.run(name+"-series",[PYTHON,"-S","-B",RESEARCH/"run_series.py",
        "--config",config,"--output-dir",receipts],timeout=sum(r["timeout_seconds"] for r in runs)+300)
    summary=stage.out/(name+"-summary.json")
    argv=[PYTHON,"-S","-B",RESEARCH/"analyze_series.py","--config",config,
          "--receipts",receipts/"state.json","--output",summary]
    pairs=[(0,1)] if smoke else [(0,1),(3,2),(4,5)]
    for a,b in pairs:argv+=["--pair",runs[a]["id"]+":"+runs[b]["id"]]
    if not smoke:argv+=["--drift",runs[0]["id"]+":"+runs[-1]["id"]]
    stage.run(name+"-analysis",argv,timeout=120)
    return dict(config=str(config),receipts=str(receipts/"state.json"),summary=str(summary),
        result_paths=[r["result"] for r in runs],pairs=[[runs[a]["id"],runs[b]["id"]] for a,b in pairs],
        limits="Drift above 5% makes exact speed gain inconclusive; quality changes require explicit review.")

def torch_batch_argv(model,manifest,corpus,batch_size=1,conditioning=1,repeats=1,order="shuffle"):
    argv=native_argv(Path(__file__),model,manifest,"mps","float16",corpus,
                     residency=2,batch_size=batch_size,conditioning=conditioning,repeats=repeats,order=order)
    pos=argv.index("--library");del argv[pos:pos+2]
    return argv+["--backend","pytorch"]

def build_research(stage,source,version,device):
    """Compile only in the stage's allocated sequential window; never edit a source tree."""
    pins={"4.6.0":"617405f4b050e994e829d527da6caa0e0030afe7","4.9.1":"88e735ac42a2a97c7c10daec4e7ce9db49edf562"}
    source=Path(source).resolve()
    actual=subprocess.check_output(["git","-C",str(source),"rev-parse","HEAD"],text=True).strip()
    if actual!=pins[version]:raise RuntimeError("Explicit selected CT2 source revision differs")
    patch=ROOT/"shared/native/OpusRuntime/mobile-cancel.patch" if version=="4.6.0" else RESEARCH/"ct2_mobile_cancel_4_9_1.patch"
    diff=subprocess.check_output(["git","-C",str(source),"diff"],text=True)
    if diff.strip()!=patch.read_text().strip():raise RuntimeError("Selected CT2 source has an unexpected patch")
    if version=="4.6.0" and device=="mps":raise ValueError("CT2 4.6.0 has no MPS backend")
    generated=stage.out/"research-bridge";build=stage.out/"research-build"
    save(stage.out/"selected-source.json",dict(version=version,revision=actual,path=str(source),
        patch=artifact(patch),diff=diff,prepare_script=artifact(RESEARCH/"ct2_prepare_native.py")))
    stage.run("generate-research-bridge",[PYTHON,"-S","-B",RESEARCH/"ct2_prepare_native.py","--output-dir",generated])
    sdk=subprocess.check_output(["xcrun","--sdk","macosx","--show-sdk-path"],text=True,
        env=dict(os.environ,**environment())).strip()
    stage.run("configure-research",[CMAKE,"-S",generated,"-B",build,"-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_POLICY_VERSION_MINIMUM=3.5","-DCMAKE_OSX_ARCHITECTURES=arm64",
        "-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0","-DCMAKE_OSX_SYSROOT="+sdk,
        "-DCT2_SOURCE="+str(source),"-DSPM_SOURCE="+str(ROOT/"Dependencies/vendor/sentencepiece"),
        "-DWITH_MPS="+("ON" if device=="mps" else "OFF")])
    stage.run("build-research",[CMAKE,"--build",build,"--target","OpusRuntime","--parallel","4"])
    if subprocess.check_output(["git","-C",str(source),"diff"],text=True)!=diff:
        raise RuntimeError("CT2 source changed during isolated build")
    result=build/"OpusRuntime.framework/Versions/A/OpusRuntime"
    save(stage.out/"research-library.json",dict(artifact=artifact(result),source_receipt=artifact(stage.out/"selected-source.json")))
    return result

def execute_single(stage,name,variant,corpus,seed=4400,repeats=1):
    config,runs=schedule(stage,name,dict(baseline=variant,candidate=variant),corpus,seed,repeats,smoke=True)
    data=json.loads(config.read_text());data["runs"]=data["runs"][:1];save(config,data)
    receipts=stage.out/(name+"-receipts")
    stage.run(name+"-series",[PYTHON,"-S","-B",RESEARCH/"run_series.py",
        "--config",config,"--output-dir",receipts],timeout=runs[0]["timeout_seconds"]+300)
    summary=stage.out/(name+"-summary.json")
    stage.run(name+"-analysis",[PYTHON,"-S","-B",RESEARCH/"analyze_series.py","--config",config,
        "--receipts",receipts/"state.json","--output",summary],timeout=120)
    return dict(config=str(config),receipts=str(receipts/"state.json"),summary=str(summary),result_paths=[runs[0]["result"]])
