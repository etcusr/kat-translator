#!/usr/bin/env python3
"""Conditional E04b follow-up using the unchanged shipping INT8 weight artifacts.
Prepare an explicit reason/evidence gate, then smoke and fresh paired series.
No downloads, conversions, builds, production edits or automatic promotion.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import time
from ct2_series import *
from ct2_e04b import pinned_mps_library, DEFAULT_LIB, CORPUS, DIR_CORPUS, DIR_MAP

E04A=ROOT/".build/translation-continuation-2026-12-01/e04a-cpu"
REVISIONS={"baseline":"617405f4b050e994e829d527da6caa0e0030afe7",
           "candidate":"88e735ac42a2a97c7c10daec4e7ce9db49edf562"}


def source_guards(include_cpu=True):
    inputs={"candidate":(PREP/"CTranslate2-4.9.1",RESEARCH/"ct2_mobile_cancel_4_9_1.patch")}
    if include_cpu:
        inputs["baseline"]=(ROOT/"Dependencies/vendor/CTranslate2",
                            ROOT/"shared/native/OpusRuntime/mobile-cancel.patch")
    result={}
    for name,(source,patch) in inputs.items():
        revision=subprocess.check_output(["git","-C",str(source),"rev-parse","HEAD"],text=True).strip()
        diff=subprocess.check_output(["git","-C",str(source),"diff"],text=True)
        if revision!=REVISIONS[name] or diff.strip()!=patch.read_text().strip():
            raise RuntimeError("Unexpected CT2 revision/patch: "+name)
        result[name]=dict(path=str(source),revision=revision,patch=artifact(patch),
                         diff_sha256=hashlib.sha256(diff.encode()).hexdigest())
    return result


def selected_cpu(path,e04a):
    state=json.loads((e04a/"state.json").read_text())
    plan=json.loads((e04a/"predeclared-plan.json").read_text())
    pins=json.loads((e04a/"runtime-pins.json").read_text())
    if state.get("status")!="completed" or plan["versions"]["baseline"]!=REVISIONS["baseline"]:
        raise RuntimeError("A completed E04a 4.6.0 CPU control is required")
    if sha(path)!=pins["baseline"]["sha256"]:
        raise RuntimeError("Selected CPU control differs from the E04a baseline artifact")
    return dict(binary=artifact(path),pins=artifact(e04a/"runtime-pins.json"),
                stage=artifact(e04a/"state.json"),version="4.6.0")


def smoke_cases(corpus,per_direction):
    found={}
    for item in corpus["cases"]:
        key=(item["source"],item["target"])
        found.setdefault(key,[])
        if len(found[key])<per_direction:found[key].append(item)
    return [item for group in found.values() for item in group]


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--scope",choices=("directions","big","both"),required=True)
    parser.add_argument("--eligibility-evidence",type=Path,action="append",required=True,
                        help="Existing evidence for the explicitly selected promising route; repeatable.")
    parser.add_argument("--eligibility-reason",required=True)
    parser.add_argument("--candidate-library",type=Path,default=DEFAULT_LIB)
    parser.add_argument("--int8-library",type=Path,required=True)
    parser.add_argument("--e04a-root",type=Path,default=E04A)
    args=parser.parse_args()
    if not args.eligibility_reason.strip():parser.error("Nonempty eligibility reason required")
    if any(not p.is_file() or p.stat().st_size==0 for p in args.eligibility_evidence):
        parser.error("Every eligibility evidence path must be an existing nonempty file")
    stage=Stage(args.output_root,"E04b-shipping-INT8")
    try:
        sources=source_guards()
        candidate=pinned_mps_library(args.candidate_library)
        control=selected_cpu(args.int8_library,args.e04a_root)
        save(stage.out/"runtime-pins.json",dict(candidate=candidate,selected_cpu=control,sources=sources))
        manifest=stage.out/"shipping-model-pins.json"
        save(manifest,json.loads((args.e04a_root/"model-pins.json").read_text()))
        checked=verify_manifest(manifest)
        save(stage.out/"shipping-artifact-verification.json",checked)
        scopes=("directions","big") if args.scope=="both" else (args.scope,)
        configurations={}
        for scope in scopes:
            source_corpus=DIR_CORPUS if scope=="directions" else CORPUS
            data=json.loads(source_corpus.read_text())
            corpus=stage.out/(scope+"-known-corpus.json");save(corpus,data)
            smoke=stage.out/(scope+"-smoke-corpus.json")
            save(smoke,dict(origin="Known subset fixed before inference; functionality only",
                            cases=smoke_cases(data,1 if scope=="directions" else 2)))
            mapping=None
            if scope=="directions":
                mapping=stage.out/"direction-map.json";save(mapping,json.loads(DIR_MAP.read_text()))
            configurations[scope]=dict(
                model=OLD/"models/opus-directions" if scope=="directions" else ROOT/"model-store/downloads/opus-big",
                corpus=corpus,smoke=smoke,direction_map=mapping,
                source_corpus=artifact(source_corpus))
        pytorch_manifest=stage.out/"pytorch-model-pins.json"
        def prepare_pytorch():
            original=OLD/"opus-model-manifest.json"
            records=[x for x in json.loads(original.read_text())["artifacts"]
                     if x["path"].startswith("model-store/research/opus-gpu-pinned/")]
            save(pytorch_manifest,dict(origin=artifact(original),artifacts=records))
            return verify_manifest(pytorch_manifest)
        pytorch_ready=("big" in scopes and stage.scenario("pin-pytorch-product-control",prepare_pytorch))
        save(stage.out/"predeclared-plan.json",dict(
            eligibility=dict(scope=args.scope,reason=args.eligibility_reason.strip(),
                             evidence=[artifact(p) for p in args.eligibility_evidence]),
            comparison_scopes=[
                "Within CT2 4.9.1: same shipping INT8 artifact, CPU int8_float32 versus MPS float16; backend and compute change.",
                "Adjacent selected CPU product: CT2 4.6.0 INT8 versus 4.9.1 MPS float16 from exactly the same saved INT8 artifact.",
                "Big only: current PyTorch MPS residency2 versus shipping-weight CT2 MPS residency1; weights/precision/residency may differ."],
            generator=dict(beam=5,sampling=False,batch=1,residency=1,threads=4,input_limit=480,output_limit=512),
            model_serialization="Existing shipping INT8; expanding into float16 does not restore original precision.",
            model_manifest=artifact(manifest),
            protocol="Each route: paired functionality smoke, then separate three-pair series with first/end drift. One warmup/direction plus one full unmeasured conditioning pass.",
            speed_acceptance_percent=10,absolute_drift_limit_percent=5,critical_regressions_allowed=0,
            corpus_policy="Known cases; stress reported separately; repeats do not create independent quality cases.",
            quality="Every changed answer requires full review; no automatic acceptance.",
            application_boundary="Whole-text native corpus only. Actual app sentence segmentation and discovered condition/terminology cases require separate acceptance.",
            routes={s:dict(model=str(c["model"]),corpus=artifact(c["corpus"]),smoke=artifact(c["smoke"]),
                           direction_map=artifact(c["direction_map"]) if c["direction_map"] else None,
                           source_corpus=c["source_corpus"]) for s,c in configurations.items()},
            active_decode_cancellation="A separate actual-MPS decode-phase probe is required before backend adoption; ordinary harness checks pre-cancel/recovery/unload only.",
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_e04b.py",RESEARCH/"ct2_series.py",
                RESEARCH/"ct2_bench.py",RESEARCH/"ct2_product_control.py")]))
        def blocked(name,reason):
            stage.state["scenarios"][name]=dict(status="not_launched",reason=reason)
            stage.persist()
        for index,(scope,config) in enumerate(configurations.items()):
            prefix="e04b-shipping-"+scope;seed=4600+index*100
            model=config["model"];mapping=config["direction_map"];corpus=config["corpus"]
            def variants(corpus_path):
                return dict(
                    baseline=dict(label="ct2-4.9.1-cpu-int8-same-shipping",
                        argv=native_argv(args.candidate_library,model,manifest,"cpu","int8_float32",corpus_path,mapping)),
                    candidate=dict(label="ct2-4.9.1-mps-float16-from-shipping-int8",
                        argv=native_argv(args.candidate_library,model,manifest,"mps","float16",corpus_path,mapping)))
            smoke_ok=stage.scenario(scope+"-smoke",lambda:
                execute_series(stage,prefix+"-smoke",variants(config["smoke"]),config["smoke"],seed,smoke=True))
            if not smoke_ok:
                blocked(scope+"-same-version","Actual route smoke failed; see retained runtime errors.")
                blocked(scope+"-selected-cpu-adjacent","Route smoke failed; no full comparison launched.")
                if scope=="big":blocked("big-pytorch-adjacent","Big route smoke failed.")
                continue
            full_ok=stage.scenario(scope+"-same-version",lambda:
                execute_series(stage,prefix+"-same-version",variants(corpus),corpus,seed+10))
            if not full_ok:
                blocked(scope+"-selected-cpu-adjacent","Full same-version route series failed; candidate is not operational across this corpus.")
                if scope=="big":blocked("big-pytorch-adjacent","Full Big same-version series failed.")
                continue
            chosen=variants(corpus)["candidate"]
            cpu=dict(label="selected-product-ct2-4.6.0-int8",
                     argv=product_argv("cpu",model,manifest,corpus,args.int8_library,mapping))
            stage.scenario(scope+"-selected-cpu-adjacent",lambda:
                execute_series(stage,prefix+"-selected-cpu",dict(baseline=cpu,candidate=chosen),corpus,seed+20))
            if scope=="big":
                if pytorch_ready:
                    pt=dict(label="current-pytorch-mps-float16-residency2",
                        argv=product_argv("mps",ROOT/"model-store/research/opus-gpu-pinned",pytorch_manifest,corpus),
                        environment=environment(pytorch=True))
                    stage.scenario("big-pytorch-adjacent",lambda:
                        execute_series(stage,prefix+"-pytorch",dict(baseline=pt,candidate=chosen),corpus,seed+30))
                else:blocked("big-pytorch-adjacent","Pinned existing PyTorch control was unavailable; Big product replacement cannot be accepted.")
        source_guards()
        pinned_mps_library(args.candidate_library)
        selected_cpu(args.int8_library,args.e04a_root)
        stage.state["decision"]="Review route-specific quality, drift, active MPS cancellation and app acceptance. No production promotion."
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        if stage.state["status"]!="failed":stage.finish()


if __name__=="__main__":main()
