#!/usr/bin/env python3
"""E09 single-factor OPUS beam5 versus3/1. Preparation and explicit execution only.
screen uses known30+fresh8; working uses80; confirmation100 requires a frozen profile.
The launcher never automatically selects a profile or accesses heldout inference.
"""
import argparse
import json
from pathlib import Path
import time
from analyze_series import analyze,validate_run
from ct2_series import *

QUALITY=ROOT/".build/translation-continuation-2026-12-01/quality-corpus-v1"
SCREEN=ROOT/".build/translation-continuation-2026-12-01/e03/combined-screen-corpus.json"

def cohort_review(result,corpus):
    config=Path(result["config"]);receipts=Path(result["receipts"])
    cfg=json.loads(config.read_text());state=json.loads(receipts.read_text());runs=cfg["runs"]
    strict=analyze(config,receipts,[a+":"+b for a,b in result["pairs"]],runs[0]["id"]+":"+runs[-1]["id"])
    raw={x["id"]:validate_run(x,r)[1] for x,r in zip(runs,state["runs"])}
    cases={x["id"]:x for x in corpus["cases"]};cohorts={};differences={}
    for identifier,item in cases.items():cohorts.setdefault(item["cohort"],[]).append(identifier)
    for left,right in result["pairs"]:
        for key,row in raw[left].items():
            candidate=raw[right][key]
            if row["type"]!="result" or candidate["type"]!="result":continue
            if row["output"]!=candidate["output"]:
                record=differences.setdefault(key[1],dict(id=key[1],cohort=cases[key[1]]["cohort"],input=cases[key[1]],observations=[]))
                record["observations"].append(dict(baseline_run=left,candidate_run=right,pass_number=key[0],
                    baseline=row["output"],candidate=candidate["output"]))
    return dict(strict_status=strict["status"],unique_quality_cases=len(cases),cohorts={k:dict(ids=v,
        unique_cases=len(v),changed_unique_cases=sum(x in differences for x in v)) for k,v in cohorts.items()},
        changed=list(differences.values()),quality_decision="Manual semantic review required. Exact-output changes are not a quality score.")

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--phase",choices=("screen","working","confirmation"),default="screen")
    parser.add_argument("--backend",choices=("native","pytorch"),required=True)
    parser.add_argument("--runtime-label",required=True)
    parser.add_argument("--library",type=Path)
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--manifest-base",type=Path,default=ROOT)
    parser.add_argument("--device",choices=("cpu","mps"),required=True)
    parser.add_argument("--compute",choices=("int8_float32","float32","float16"),required=True)
    parser.add_argument("--residency",type=int,choices=(1,2),default=1)
    parser.add_argument("--candidate-beams",type=int,choices=(1,3),nargs="+",default=[3])
    parser.add_argument("--bottleneck-evidence",type=Path,required=True)
    parser.add_argument("--bottleneck-reason",required=True)
    parser.add_argument("--profile-freeze",type=Path)
    args=parser.parse_args()
    if len(set(args.candidate_beams))!=len(args.candidate_beams):parser.error("Duplicate candidate beams")
    if args.backend=="native" and args.library is None:parser.error("Native requires an already selected research library")
    if args.backend=="pytorch" and (args.library or args.device!="mps" or args.compute!="float16" or args.residency!=2):
        parser.error("Current PyTorch route requires MPS float16, residency2 and no native library")
    if args.phase=="confirmation" and args.profile_freeze is None:parser.error("Confirmation requires an explicit frozen finalist profile")
    stage=Stage(args.output_root,"E09")
    try:
        verify_manifest(args.manifest,args.manifest_base)
        runtime=args.library if args.backend=="native" else ROOT/"shared/native/OpusGPU/opus_gpu.py"
        quality_pins=json.loads((QUALITY/"freeze.json").read_text())
        if args.phase=="confirmation":
            profile=json.loads(args.profile_freeze.read_text())
            required=dict(frozen=True,selected_beam=args.candidate_beams[0],runtime_label=args.runtime_label,
                runtime_artifact_sha256=sha(runtime),model_manifest_sha256=sha(args.manifest),
                quality_freeze_sha256=sha(QUALITY/"freeze.json"),working_corpus_sha256=quality_pins["files"]["working.json"])
            if len(args.candidate_beams)!=1 or any(profile.get(k)!=v for k,v in required.items()):
                raise ValueError("Frozen profile does not match the single explicit finalist/runtime/model/corpus")
            if not isinstance(profile.get("decision_review"),str) or not profile["decision_review"].strip():
                raise ValueError("Frozen profile must identify its completed working-set semantic review")
            # This branch is the only one that permits the combined 100/heldout content.
            source=QUALITY/"all.json"
            if sha(source)!=quality_pins["files"]["all.json"]:raise RuntimeError("Frozen 100-case corpus changed")
        elif args.phase=="working":
            source=QUALITY/"working.json"
            if sha(source)!=quality_pins["files"]["working.json"]:raise RuntimeError("Frozen working corpus changed")
        else:source=SCREEN
        corpus=json.loads(source.read_text())
        membership={identifier:cohort for cohort,ids in corpus.get("cohorts",{}).items() for identifier in ids}
        prepared=[]
        for original in corpus["cases"]:
            item=dict(original)
            if "source" not in item:
                lang=next((x for x in ("ru","en") if item["id"].startswith("fresh-"+x+"-")),None)
                if lang is None or item["target"]==lang:raise ValueError("Unresolved source language")
                item["source"]=lang
            item["cohort"]=item.get("cohort") or membership.get(item["id"],"unspecified")
            if item["id"]=="mtp-synthetic_long_ru":item["cohort"]="known-repetitive-stress"
            prepared.append(item)
        if args.phase!="confirmation" and any(x["cohort"]=="heldout" for x in prepared):
            raise ValueError("Heldout cases are forbidden during profile selection")
        expected={"screen":38,"working":80,"confirmation":100}[args.phase]
        if len(prepared)!=expected:raise ValueError("Unexpected corpus size for declared phase")
        frozen=stage.out/"corpus.json"
        corpus=dict(source=artifact(source),phase=args.phase,cases=prepared)
        save(frozen,corpus)
        plan=dict(factor="beam size only",baseline_beam=5,candidate_beams=args.candidate_beams,phase=args.phase,
            bottleneck=dict(evidence=artifact(args.bottleneck_evidence),reason=args.bottleneck_reason),
            runtime_label=args.runtime_label,runtime=artifact(runtime),manifest=artifact(args.manifest),
            device=args.device,compute=args.compute,residency=args.residency,batch=1,token_budget=960,
            max_input_per_item=480,max_output_per_item=512,sampling=False,
            design="Separate three-pair series plus same-seed first/end drift for each candidate beam.",
            quality_policy="Cohorts remain separate; review every new/changed error. No automatic acceptance or heldout scheduling.",
            corpus=artifact(frozen),profile_freeze=artifact(args.profile_freeze) if args.profile_freeze else None,
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_series.py",RESEARCH/"ct2_bench.py",RESEARCH/"ct2_torch_batch.py")])
        save(stage.out/"predeclared-plan.json",plan)
        def variant(beam):
            if args.backend=="native":
                argv=native_argv(args.library,args.model,args.manifest,args.device,args.compute,frozen,
                    residency=args.residency,beam=beam);env=environment()
            else:
                argv=torch_batch_argv(args.model,args.manifest,frozen);env=environment(pytorch=True)
                argv[argv.index("--beam")+1]=str(beam)
            return dict(label=args.runtime_label+"-beam"+str(beam),argv=argv,environment=env)
        def compare(beam):
            name="e09-"+args.phase+"-beam5-vs"+str(beam)
            result=execute_series(stage,name,dict(baseline=variant(5),candidate=variant(beam)),frozen,4900+beam*10)
            target=stage.out/(name+"-cohort-review.json")
            save(target,cohort_review(result,corpus));result["cohort_review"]=str(target)
            return result
        for beam in args.candidate_beams:stage.scenario("beam"+str(beam),lambda beam=beam:compare(beam))
        stage.state["decision"]="No automatic profile promotion; heldout requires a separate explicit confirmation invocation after a frozen decision."
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        if stage.state["status"]!="failed":stage.finish()
if __name__=="__main__":main()
