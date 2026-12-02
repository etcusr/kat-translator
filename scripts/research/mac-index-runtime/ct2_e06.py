#!/usr/bin/env python3
"""E06: actual CT2 direction loads, then residency1 versus2 on an explicit runtime.
The current PyTorch product already retains both directions and is outside this factor.
"""
import argparse
import json
from pathlib import Path
import time
from ct2_series import *

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--runtime-label",required=True)
    parser.add_argument("--library",type=Path)
    parser.add_argument("--native-source",type=Path)
    parser.add_argument("--runtime-version",choices=("4.6.0","4.9.1"))
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--direction-map",type=Path,help="Optional native package routes; frozen and pinned per experiment.")
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--manifest-base",type=Path,default=ROOT)
    parser.add_argument("--device",choices=("cpu","mps"),required=True)
    parser.add_argument("--compute",choices=("int8_float32","float32","float16"),required=True)
    parser.add_argument("--corpus",type=Path,default=RESEARCH/"ct2_e06_corpus.json")
    parser.add_argument("--loading-share-gate",type=float,default=10.0,
        help="Predeclared minimum loading-prepare fraction; below this, >=10%% total gain is implausible.")
    args=parser.parse_args()
    if (args.library is None)==(args.native_source is None):parser.error("Choose exactly one native library or selected source")
    if args.native_source and not args.runtime_version:parser.error("--native-source requires --runtime-version")
    if not 0<=args.loading_share_gate<=100:parser.error("Invalid gate")
    stage=Stage(args.output_root,"E06")
    try:
        verify_manifest(args.manifest,args.manifest_base)
        corpus=json.loads(args.corpus.read_text());cases=corpus["cases"]
        pairs=[(x["source"],x["target"]) for x in cases]
        if len(set(pairs))!=2 or set(pairs)!={pairs[0],pairs[0][::-1]}:
            raise ValueError("Residency requires one bidirectional language pair")
        if any(pairs[i]==pairs[(i+1)%len(pairs)] for i in range(len(pairs))):
            raise ValueError("Corpus must alternate directions even across repetitions")
        frozen=stage.out/"corpus.json";save(frozen,corpus)
        direction_map=None
        if args.direction_map:
            routes=json.loads(args.direction_map.read_text())
            needed={x["source"]+"-"+x["target"] for x in corpus["cases"]}
            if not isinstance(routes,dict) or any(
                not isinstance(routes.get(key),dict) or not isinstance(routes[key].get("direction"),str) or
                not routes[key]["direction"] or not isinstance(routes[key].get("marker",""),str)
                for key in needed):
                raise ValueError("Direction map must define every corpus route with string direction/marker")
            direction_map=stage.out/"direction-map.json";save(direction_map,routes)
        library=args.library
        if args.native_source:library=build_research(stage,args.native_source,args.runtime_version,args.device)
        save(stage.out/"predeclared-plan.json",dict(runtime=args.runtime_label,library=artifact(library),
            corpus=artifact(frozen),manifest=artifact(args.manifest),
            direction_map=artifact(direction_map) if direction_map else None,
            direction_map_source=artifact(args.direction_map) if args.direction_map else None,
            beam=5,batch=1,token_budget=960,
            factor="one active native translator versus one resident translator per direction",
            pilot="Three passes of four short turns in strict alternating corpus order, actual model load counter.",
            gate=dict(minimum_loading_prepare_fraction_percent=args.loading_share_gate),
            design="If gate passes: 10 passes/block, three alternating paired blocks and first/end control, full corpus conditioning.",
            repeats_are_not_independent_quality_cases=True,unique_quality_cases=len(cases),
            telemetry="Native load_count before/after, per-request cache_hit, all live contexts, process footprint/RSS/Metal separate.",
            unload="Explicit unload/reload and identical recovered output in every process. OS memory pressure and app dispatch remain E11 acceptance.",
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_series.py",RESEARCH/"ct2_bench.py",RESEARCH/"ct2_audit.py")]))
        def variant(residency,repeats):
            return dict(label=args.runtime_label+"-residency"+str(residency),
                argv=native_argv(library,args.model,args.manifest,args.device,args.compute,frozen,
                    direction_map=direction_map,residency=residency,repeats=repeats,order="corpus"))
        pilot={}
        def run_pilot():
            result=execute_single(stage,"e06-loading-pilot",variant(1,3),frozen,4400,repeats=3)
            rows=[json.loads(line) for line in Path(result["result_paths"][0]).read_text().splitlines()]
            measured=[x for x in rows if x.get("type")=="result" and x.get("warmup") is False]
            total=sum(x["request_seconds"] for x in measured)
            loaded_prepare=sum(x["prepare_seconds"] for x in measured if x["actual_loads"])
            loads=sum(x["actual_loads"] for x in measured)
            share=100*loaded_prepare/total
            pilot.update(result=result,actual_model_loads=loads,requests=len(measured),
                loading_prepare_fraction_percent=share,eligible=loads>0 and share>=args.loading_share_gate)
            save(stage.out/"loading-gate.json",pilot);return pilot
        if not stage.scenario("loading-pilot",run_pilot):return
        if not pilot["eligible"]:
            stage.state["decision"]="Residency comparison not launched: measured loading share is below predeclared useful-gain gate."
            stage.persist();return
        def compare():
            result=execute_series(stage,"e06-residency",dict(baseline=variant(1,10),candidate=variant(2,10)),
                frozen,4410,repeats=10)
            target=stage.out/"e06-residency-load-audit.json"
            stage.run("e06-residency-load-audit",[PYTHON,"-S","-B",RESEARCH/"ct2_audit.py",
                "--config",result["config"],"--receipts",result["receipts"],"--corpus",frozen,
                "--kind","residency","--output",target],timeout=120)
            result["load_audit"]=str(target)
            audit=json.loads(target.read_text())
            candidate_ids=[p[1] for p in result["pairs"]]
            for identifier in candidate_ids:
                entry=audit["runs"][identifier]
                if entry["actual_model_loads"]!=0 or entry["cache_hits"]!=entry["measured_requests"] or entry["max_live_contexts"]!=2:
                    raise RuntimeError("Two-resident configuration did not demonstrate actual warm cache hits")
            if not audit["all_segment_outputs_byte_equal"]:
                result["quality_review_required"]=True
            return result
        stage.scenario("residency-comparison",compare)
        stage.state["decision"]="Assess verified speed, RAM delta and E11 memory-pressure/app lifecycle before integrating; no automatic promotion."
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        if stage.state["status"]!="failed":stage.finish()
if __name__=="__main__":main()
