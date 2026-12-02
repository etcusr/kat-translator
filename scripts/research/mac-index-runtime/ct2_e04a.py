#!/usr/bin/env python3
"""E04a: isolated, matching-toolchain CT2 CPU version comparison.
Builds 4.6.0 into a fresh output directory, reuses the separately built 4.9.1
candidate, runs real lifecycle probes and two seven-block A/B series.
No product, installed app, signing, model, prior evidence or Git writes.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import signal
import subprocess
import time

ROOT=Path(__file__).resolve().parents[3]
OLD="617405f4b050e994e829d527da6caa0e0030afe7"
NEW="88e735ac42a2a97c7c10daec4e7ce9db49edf562"
OLD_EVIDENCE=ROOT/".build/translation-experiments-2026-12-01"
PREP=ROOT/".build/translation-continuation-2026-12-01/ct2-prep"
RESEARCH=ROOT/"scripts/research/mac-index-runtime"
PYHOME=ROOT/"Dependencies/build/macos15/StandalonePython/python"
PYTHON=PYHOME/"bin/python3.11"
CMAKE=OLD_EVIDENCE/"candidate/build-tools/cmake/data/bin/cmake"
METRICS=ROOT/".build/mac-index-runtime/libmetrics.dylib"

def sha(p):
    h=hashlib.sha256()
    with Path(p).open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):h.update(chunk)
    return h.hexdigest()
def save(p,v):
    t=p.with_suffix(p.suffix+".tmp")
    t.write_text(json.dumps(v,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
    t.replace(p)
def git(src,*args):
    return subprocess.check_output(["git","-C",str(src),*args],text=True).strip()

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--candidate-build",type=Path,default=PREP/"build-cpu-4.9.1")
    parser.add_argument("--mobile-build",action="store_true",help="After CPU measurements, compile 4.9.1 for generic iOS arm64 without signing.")
    args=parser.parse_args()
    out=args.output_root.resolve()
    out.mkdir(parents=True,exist_ok=False)
    state=dict(status="preflight",started=time.time(),commands=[])
    save(out/"state.json",state)
    baseenv=dict(os.environ,DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
    def run(name,argv,env=None,timeout=900):
        entry=dict(name=name,argv=list(map(str,argv)),started=time.time(),log=str(out/(name+".log")))
        state["commands"].append(entry);state["status"]="running";save(out/"state.json",state)
        print(json.dumps(dict(event="start",name=name)),flush=True)
        with open(entry["log"],"x") as log:
            proc=subprocess.Popen(entry["argv"],cwd=ROOT,env=env or baseenv,stdin=subprocess.DEVNULL,
                                  stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
            entry["pid"]=proc.pid;save(out/"state.json",state)
            try:entry["exit_code"]=proc.wait(timeout=timeout)
            except BaseException:
                os.killpg(proc.pid,signal.SIGTERM)
                try:proc.wait(timeout=5)
                except subprocess.TimeoutExpired:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
                raise
        entry["finished"]=time.time();save(out/"state.json",state)
        if entry["exit_code"]:raise RuntimeError(name+" exited "+str(entry["exit_code"]))
        print(json.dumps(dict(event="completed",name=name)),flush=True)
    try:
        brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
        if platform.system()!="Darwin" or brand!="Apple M1 Max":
            raise RuntimeError("Only the designated M1 Max may execute this experiment")
        sources=dict(baseline=ROOT/"Dependencies/vendor/CTranslate2",candidate=PREP/"CTranslate2-4.9.1")
        for key,pin in (("baseline",OLD),("candidate",NEW)):
            if git(sources[key],"rev-parse","HEAD")!=pin:raise RuntimeError(key+" CT2 revision changed")
        candidate=args.candidate_build.resolve()/"OpusRuntime.framework/Versions/A/OpusRuntime"
        build_receipt=json.loads((PREP/"build-cpu-candidate-state.json").read_text())
        if build_receipt.get("status")!="completed" or sha(candidate)!=build_receipt["artifact"]["sha256"]:
            raise RuntimeError("Candidate build receipt is missing or stale")
        candidate_pin=PREP/"candidate-source-pin.json"
        if sha(candidate_pin)!=build_receipt["source_pin_sha256"]:
            raise RuntimeError("Candidate source manifest differs from the build receipt")
        for path,expected in json.loads(candidate_pin.read_text())["files"].items():
            if sha(ROOT/path)!=expected:raise RuntimeError("Candidate source input changed: "+path)
        if git(sources["baseline"],"diff")!=(ROOT/"shared/native/OpusRuntime/mobile-cancel.patch").read_text().strip():
            raise RuntimeError("Baseline differs from its single allowed cancellation/deployment patch")
        models=json.loads((OLD_EVIDENCE/"local-existing-model-manifest.json").read_text())
        included=[r for r in models["artifacts"] if "/opus-big/" in r["path"] or "/opus-pairs/" in r["path"]]
        for r in included:
            p=ROOT/r["path"]
            if p.stat().st_size!=r["bytes"] or sha(p)!=r["sha256"]:raise RuntimeError("Pinned model changed: "+r["path"])
        model_manifest=dict(scope="Freshly rehashed inherited OPUS model artifacts, no conversions",artifacts=included)
        save(out/"model-pins.json",model_manifest)
        sourcepins={key:dict(revision=git(p,"rev-parse","HEAD"),diff=git(p,"diff"),
                            submodules=git(p,"submodule","status","--recursive")) for key,p in sources.items()}
        for key,p in sources.items():
            save(out/(key+"-source.json"),sourcepins[key])
        small=[RESEARCH/"ct2_e04a.py",RESEARCH/"ct2_lifecycle.py",RESEARCH/"ct2_trace_build.py",RESEARCH/"opus_bench.py",
               RESEARCH/"run_series.py",RESEARCH/"analyze_series.py",
               ROOT/"shared/native/OpusRuntime/OpusRuntime.cpp",ROOT/"shared/native/OpusRuntime/CMakeLists.txt"]
        save(out/"predeclared-plan.json",dict(
            hypothesis="Changing only CT2 version may reduce beam5 INT8 CPU request time without output/cancellation regressions.",
            versions=dict(baseline=OLD,candidate=NEW),weights="existing identical INT8 packages",
            beam=5,threads=4,input_limit=480,output_limit=512,
            design="one warmup per language direction, three alternating paired blocks, same-seed first/end control",
            primary_metric="request_seconds: token count + prepare/direction loading + full translation",
            acceptance=dict(speed_improvement_percent=10,drift_max_absolute_percent=5,
                            critical_regressions=0),
            known_corpus=True,quality_policy="Review every changed output; repeats are not independent quality cases.",
            fresh_baseline_reason="same compiler/SDK as candidate, unchanged production bridge and old CT2 source",
            files=[dict(path=str(p.relative_to(ROOT)),bytes=p.stat().st_size,sha256=sha(p)) for p in small],
            source_pins={k:dict(revision=v["revision"],diff_sha256=hashlib.sha256(v["diff"].encode()).hexdigest()) for k,v in sourcepins.items()},
            hardware=dict(cpu=brand,memory_bytes=int(subprocess.check_output(["sysctl","-n","hw.memsize"],text=True))),
            mobile_acceptance="compile only if requested, physical-device behavior separate"))
        sdk=subprocess.check_output(["xcrun","--sdk","macosx","--show-sdk-path"],env=baseenv,text=True).strip()
        build=out/"build-4.6.0"
        run("baseline-configure",[CMAKE,"-S",ROOT/"shared/native/OpusRuntime","-B",build,
             "-DCMAKE_BUILD_TYPE=Release","-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
             "-DCMAKE_OSX_ARCHITECTURES=arm64","-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0",
             "-DCMAKE_OSX_SYSROOT="+sdk,"-DCT2_SOURCE="+str(sources["baseline"]),
             "-DSPM_SOURCE="+str(ROOT/"Dependencies/vendor/sentencepiece"),"-DWITH_MPS=OFF"])
        run("baseline-build",[CMAKE,"--build",build,"--target","OpusRuntime","--parallel","4"])
        baseline=build/"OpusRuntime.framework/Versions/A/OpusRuntime"
        libs=dict(baseline=baseline,candidate=candidate)
        save(out/"runtime-pins.json",{k:dict(path=str(p),bytes=p.stat().st_size,sha256=sha(p)) for k,p in libs.items()})
        env=dict(baseenv,PYTHONHOME=str(PYHOME),PYTHONPATH="",PYTHONNOUSERSITE="1",
                 PYTHONDONTWRITEBYTECODE="1",HF_HUB_OFFLINE="1",TRANSFORMERS_OFFLINE="1",
                 HF_HUB_DISABLE_TELEMETRY="1",TOKENIZERS_PARALLELISM="false")
        trace_libs={}
        for variant,compiled in (("baseline",build),("candidate",args.candidate_build.resolve())):
            trace_out=out/("trace-"+variant)
            run("trace-build-"+variant,[PYTHON,"-S","-B",RESEARCH/"ct2_trace_build.py",
                "--build-dir",compiled,"--output-dir",trace_out],env,180)
            trace_libs[variant]=trace_out/"libOpusTrace.dylib"
        for variant,lib in libs.items():
            run("lifecycle-"+variant,[PYTHON,"-S","-B",RESEARCH/"ct2_lifecycle.py","--library",lib,
                "--model",ROOT/"model-store/downloads/opus-big","--metrics",METRICS,
                "--output",out/("lifecycle-"+variant+".jsonl"),"--label","e04a-"+variant,
                "--trace-library",trace_libs[variant]],env)
        oldschedule=json.loads((OLD_EVIDENCE/"e00-baseline-schedule.json").read_text())
        for scenario,old_id in (("legacy-big","e00-opus-legacy-cpu-block1"),("directions","e00-opus-directions-cpu-block1")):
            template=next(r for r in oldschedule["runs"] if r["id"]==old_id)
            runs=[];pairs=[]
            sequence=[("baseline",1),("candidate",1),("candidate",2),("baseline",2),
                      ("baseline",3),("candidate",3),("baseline",0)]
            for num,(variant,pair) in enumerate(sequence,1):
                rid="e04a-"+scenario+"-%02d-"%num+variant
                argv=list(template["argv"]);result=out/(rid+".jsonl")
                for flag,value in (("--library",libs[variant]),("--output",result),("--label",rid),
                                   ("--order-seed",4000+(pair or 1)),("--manifest",out/"model-pins.json")):
                    argv[argv.index(flag)+1]=str(value)
                runs.append(dict(id=rid,variant="ct2-"+("4.6.0" if variant=="baseline" else "4.9.1"),
                    argv=argv,environment={"PYTHONPATH":""},result=str(result),
                    expected_ids=template["expected_ids"],expected_passes=1,time_key="request_seconds",timeout_seconds=900))
            for a,b in [(0,1),(3,2),(4,5)]:pairs.append(runs[a]["id"]+":"+runs[b]["id"])
            schedule=out/(scenario+"-schedule.json")
            save(schedule,dict(cwd=str(ROOT),environment={k:env[k] for k in ("PYTHONHOME","PYTHONPATH","PYTHONNOUSERSITE",
                "PYTHONDONTWRITEBYTECODE","HF_HUB_OFFLINE","TRANSFORMERS_OFFLINE","HF_HUB_DISABLE_TELEMETRY","TOKENIZERS_PARALLELISM")},runs=runs))
            receipts=out/(scenario+"-receipts")
            run("series-"+scenario,[PYTHON,"-S","-B",RESEARCH/"run_series.py","--config",schedule,"--output-dir",receipts],env,7200)
            analysis=[PYTHON,"-S","-B",RESEARCH/"analyze_series.py","--config",schedule,"--receipts",receipts/"state.json",
                      "--output",out/(scenario+"-summary.json"),"--drift",runs[0]["id"]+":"+runs[-1]["id"]]
            for pair in pairs:analysis.extend(["--pair",pair])
            run("analysis-"+scenario,analysis,env,120)
        if args.mobile_build:
            ios_sdk=subprocess.check_output(["xcrun","--sdk","iphoneos","--show-sdk-path"],env=baseenv,text=True).strip()
            mobile=out/"build-ios-4.9.1"
            run("ios-configure",[CMAKE,"-S",ROOT/"shared/native/OpusRuntime","-B",mobile,
                "-DCMAKE_BUILD_TYPE=Release","-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
                "-DCMAKE_SYSTEM_NAME=iOS","-DCMAKE_OSX_ARCHITECTURES=arm64",
                "-DCMAKE_OSX_DEPLOYMENT_TARGET=18.0","-DCMAKE_OSX_SYSROOT="+ios_sdk,
                "-DCT2_SOURCE="+str(sources["candidate"]),"-DSPM_SOURCE="+str(ROOT/"Dependencies/vendor/sentencepiece"),
                "-DWITH_MPS=OFF"])
            run("ios-build",[CMAKE,"--build",mobile,"--target","OpusRuntime","--parallel","4"])
        for k,p in sources.items():
            if git(p,"diff")!=sourcepins[k]["diff"]:raise RuntimeError("Source changed during experiment: "+k)
        state["status"]="completed"
    except BaseException as error:
        state.update(status="failed",error=str(error),error_type=type(error).__name__)
        raise
    finally:
        state["finished"]=time.time();save(out/"state.json",state)

if __name__=="__main__":
    main()
