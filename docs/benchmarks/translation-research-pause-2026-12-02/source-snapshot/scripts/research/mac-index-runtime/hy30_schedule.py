#!/usr/bin/env python3
"""Freeze E10 Hy30 product2048 schedules after actual native smoke.
This prepares commands only. Execute one schedule at a time in a quiet M1 window.
The readme4096 context/output experiment requires a separate gate and corpus.
"""
import argparse,hashlib,json,platform,subprocess,time
from pathlib import Path
import hy30_profile as profile
ROOT=Path(__file__).resolve().parents[3];HERE=Path(__file__).resolve().parent
AREA=ROOT/".build/translation-continuation-2026-12-01"
PYHOME=ROOT/"Dependencies/build/macos15/StandalonePython/python";PY=PYHOME/"bin/python3.11"
def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def save(path,data):
    with path.open("x") as f:json.dump(data,f,ensure_ascii=False,indent=2);f.write("\n")
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--admission-json",type=Path,required=True)
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--model-manifest",type=Path,required=True)
    parser.add_argument("--prepared-root",type=Path,required=True)
    parser.add_argument("--native-smoke",type=Path,required=True)
    parser.add_argument("--bn-manifest",type=Path,required=True,help="Fresh verified accepted-control input record")
    parser.add_argument("--bn-runtime",type=Path,default=ROOT/"Dependencies/build/index-mlx/IndexPython")
    parser.add_argument("--bn-model",type=Path,default=ROOT/"model-store/research/index9b-mlx-60fdfb")
    parser.add_argument("--metrics",type=Path,default=ROOT/".build/mac-index-runtime/libmetrics.dylib")
    parser.add_argument("--known-corpus",type=Path,default=ROOT/"scripts/research/index-quantization/corpus.json")
    parser.add_argument("--fresh-corpus",type=Path,default=AREA/"e10-prep/hy30-fresh-corpus.json")
    a=parser.parse_args()
    if platform.system()!="Darwin" or subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()!="Apple M1 Max":
        parser.error("Designated M1 Max required")
    admission=json.loads(a.admission_json.read_text())
    if admission.get("eligible") is not True or not str(admission.get("reason","")).strip():
        parser.error("Unmet E10 gate")
    prepared=json.loads((a.prepared_root/"manifest.json").read_text())
    if prepared["budget"]["name"]!="product2048":parser.error("Long-budget experiments require a separate explicit design")
    library=Path(prepared["library"]);control=Path(prepared["native_control_library"]["path"])
    built=json.loads((a.prepared_root/"build-receipt.json").read_text())
    if sha(library)!=built["sha256"] or sha(control)!=prepared["native_control_library"]["sha256"]:
        parser.error("Runtime hash mismatch")
    rows=[json.loads(line) for line in a.native_smoke.read_text().splitlines()]
    meta=next((x for x in rows if x.get("type")=="metadata"),{})
    if not rows or rows[-1].get("type")!="completed" or any(x.get("passed") is False for x in rows):
        parser.error("Actual native functional smoke did not complete successfully")
    if rows[-1].get("two_engine_check") is not True:
        parser.error("The standard schedule requires the completed two-engine configuration check")
    if meta.get("model",{}).get("sha256_actual")!=profile.GGUF_SHA256 or meta.get("library_sha256")!=sha(library):
        parser.error("Native smoke belongs to different inputs")
    profile.verify_model_file(a.model)
    model_manifest=json.loads(a.model_manifest.read_text())
    if not model_manifest.get("full_sha_verified") or model_manifest.get("revision")!=profile.GGUF_REVISION:
        parser.error("Pinned original model verification missing")
    bn=json.loads(a.bn_manifest.read_text())
    if bn.get("status")!="PASS":parser.error("Bn verification is not PASS")
    files={x.get("path"):x for x in bn.get("files",[])}
    small=["shared/native/IndexMLX/index_mlx.py","Dependencies/index-mlx.lock.json","scripts/research/mac-index-runtime/bench.py"]
    for rel in small:
        if rel not in files or files[rel].get("sha256")!=sha(ROOT/rel):
            parser.error("Accepted Bn/harness changed; refresh its verification: "+rel)
    if not a.bn_runtime.is_dir() or not a.bn_model.is_dir():parser.error("Missing accepted control paths")
    out=a.output_root.resolve();out.relative_to((ROOT/".build").resolve());out.mkdir(parents=True,exist_ok=False)
    known=json.loads(a.known_corpus.read_text());fresh=json.loads(a.fresh_corpus.read_text())
    ids=[x["id"] for x in known["cases"]+fresh["cases"]]
    if len(set(ids))!=len(ids):raise ValueError("Known/fresh cohort IDs overlap")
    save(out/"known-corpus.json",known);save(out/"fresh-corpus.json",fresh)
    combined=dict(cohorts=dict(known=[x["id"] for x in known["cases"]],fresh=[x["id"] for x in fresh["cases"]]),
                  cases=known["cases"]+fresh["cases"])
    save(out/"profile-screen-corpus.json",combined)
    environment=dict(PYTHONHOME=str(PYHOME),PYTHONNOUSERSITE="1",PYTHONDONTWRITEBYTECODE="1",
        HF_HUB_OFFLINE="1",TRANSFORMERS_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1",TOKENIZERS_PARALLELISM="false")
    def run(rid,variant,corpus,seed,sampling_seed=2301):
        result=out/(rid+".jsonl")
        common=["--label",rid,"--output",str(result),"--metrics",str(a.metrics.resolve()),
                "--corpus",str(corpus),"--repeats","1","--order-seed",str(seed)]
        if variant=="bn":
            argv=[str(PY),"-S","-B",str(HERE/"bench.py"),"--engine","mlx","--model",str(a.bn_model.resolve()),
                  "--python-path",str(a.bn_runtime.resolve()),"--manifest",str(a.bn_manifest.resolve()),*common]
            label="accepted-bn-index9b-mlx-mtp2"
        else:
            native=variant=="production";mode="readme" if variant=="sampled" else "greedy"
            stop="hf30" if variant in ("greedy-hf","sampled") else "native"
            argv=[str(PY),"-S","-B",str(HERE/"hy30_bench.py"),"--model",str(a.model.resolve()),
                  "--library",str(control if native else library),"--manifest",str(a.model_manifest.resolve()),
                  "--sampler-mode",mode,"--sampling-seed",str(sampling_seed),"--stop-profile",stop,
                  "--budget-profile","product2048",*common]
            if native:argv+=["--native-control"]
            label="hy30-"+variant+("-seed"+str(sampling_seed) if variant=="sampled" else "")
        return dict(id=rid,variant=label,argv=argv,environment={"PYTHONPATH":""},result=str(result),
            expected_ids=[x["id"] for x in json.loads(corpus.read_text())["cases"]],
            expected_passes=1,time_key="total_seconds",timeout_seconds=1800)
    primary=[];sequence=[("bn",1),("production",1),("production",2),("bn",2),("bn",3),("production",3),("bn",1)]
    for i,(variant,pair) in enumerate(sequence,1):
        primary.append(run("e10-hy30-%02d-"%i+variant,variant,out/"known-corpus.json",10010+pair))
    fresh_runs=[run("e10-hy30-fresh-"+v,v,out/"fresh-corpus.json",10021) for v in ("bn","production")]
    profiles=[run("e10-hy30-profiles-bn-start","bn",out/"profile-screen-corpus.json",10031)]
    for v in ("greedy-native","greedy-hf"):
        profiles.append(run("e10-hy30-"+v,v,out/"profile-screen-corpus.json",10031))
    for seed in (2301,2302,2303):
        profiles.append(run("e10-hy30-sampled-"+str(seed),"sampled",out/"profile-screen-corpus.json",10031,seed))
    profiles.append(run("e10-hy30-profiles-bn-end","bn",out/"profile-screen-corpus.json",10031))
    schedules={}
    for name,runs in [("greedy",primary),("fresh",fresh_runs),("profiles",profiles)]:
        path=out/(name+"-schedule.json");save(path,dict(cwd=str(ROOT),environment=environment,runs=runs));schedules[name]=path
    plan=dict(schema=1,created_unix=time.time(),entry_gate=admission,admission_sha256=sha(a.admission_json),
        hypothesis="A separate Mac quality profile is useful only if important remaining errors decrease across obligatory directions and heldout/seed checks.",
        budget=prepared["budget"],comparison="Model plus its actual supported runtime; greedy/native and sampler/stop changes kept separate.",
        native_smoke_sha256=sha(a.native_smoke),model_manifest_sha256=sha(a.model_manifest),
        bn_manifest_sha256=sha(a.bn_manifest),control_description=bn.get("Bn"),
        criteria=dict(speed_percent=10,absolute_drift_percent=5,critical_regressions=0),
        quality=dict(known_ordinary=sum(x["id"]!="mtp-synthetic_long_ru" for x in known["cases"]),
            known_stress=sum(x["id"]=="mtp-synthetic_long_ru" for x in known["cases"]),fresh=len(fresh["cases"]),
            finalists_unique=100,heldout=20,sampled_seeds=[2301,2302,2303],
            no_best_of_seed=True,finalist_run="Separate confirmation after profile selection; never automatically open heldout cases"),
        sequence=["greedy","fresh","profiles"],commands=[],
        evidence_policy="Keep original raw outputs, all failed attempts, exact corpus/command/runtime pins; masking precedes identity/timing disclosure")
    for name,path in schedules.items():
        plan["commands"].append([str(PY),"-S","-B",str(HERE/"run_series.py"),"--config",str(path),"--output-dir",str(out/(name+"-receipts"))])
    analysis=[str(PY),"-S","-B",str(HERE/"analyze_series.py"),"--config",str(schedules["greedy"]),
        "--receipts",str(out/"greedy-receipts/state.json"),"--output",str(out/"greedy-summary.json"),
        "--drift",primary[0]["id"]+":"+primary[-1]["id"]]
    for b,candidate in ((0,1),(3,2),(4,5)):analysis+=["--pair",primary[b]["id"]+":"+primary[candidate]["id"]]
    plan["analysis_argv"]=analysis
    plan["profile_drift_argv"]=[str(PY),"-S","-B",str(HERE/"analyze_series.py"),"--config",str(schedules["profiles"]),
        "--receipts",str(out/"profiles-receipts/state.json"),"--output",str(out/"profiles-summary.json"),
        "--drift",profiles[0]["id"]+":"+profiles[-1]["id"]]
    plan["harness_inputs"]=[dict(path=str(HERE/name),sha256=sha(HERE/name)) for name in
        ["bench.py","hy30_profile.py","hy30_bench.py","hy30_native_smoke.py","run_series.py","analyze_series.py"]]
    plan["corpus_inputs"]=[dict(path=str(out/name),sha256=sha(out/name)) for name in
        ["known-corpus.json","fresh-corpus.json","profile-screen-corpus.json"]]
    plan["script_sha256"]=sha(__file__);save(out/"predeclared-plan.json",plan)
    print(json.dumps(dict(status="prepared_not_executed",out=str(out),schedules={k:str(v) for k,v in schedules.items()})))
if __name__=="__main__":main()
