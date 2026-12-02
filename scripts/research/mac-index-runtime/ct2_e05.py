#!/usr/bin/env python3
"""E05: fixed explicitly selected runtime, batch1/2/4, batch8 only after measured use.
Native CPU/MPS or the existing PyTorch MPS runtime; no production edits/promotion.
"""
import argparse
import json
from pathlib import Path
import time
from ct2_series import *

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--backend",choices=("native","pytorch"),required=True)
    parser.add_argument("--runtime-label",required=True)
    parser.add_argument("--library",type=Path)
    parser.add_argument("--native-source",type=Path,help="Alternatively build a new research bridge around this selected source.")
    parser.add_argument("--runtime-version",choices=("4.6.0","4.9.1"))
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--direction-map",type=Path,help="Optional native package routes; frozen and pinned per experiment.")
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--manifest-base",type=Path,default=ROOT)
    parser.add_argument("--device",choices=("cpu","mps"),required=True)
    parser.add_argument("--compute",choices=("int8_float32","float32","float16"),required=True)
    parser.add_argument("--corpus",type=Path,default=RESEARCH/"ct2_e05_corpus.json")
    parser.add_argument("--batch8-if-useful",action="store_true")
    args=parser.parse_args()
    if args.backend=="native" and ((args.library is None)==(args.native_source is None)):
        parser.error("Native requires exactly one of --library and --native-source")
    if args.native_source and not args.runtime_version:parser.error("--native-source requires --runtime-version")
    if args.backend=="pytorch" and (args.library or args.native_source or args.direction_map or args.device!="mps" or args.compute!="float16"):
        parser.error("PyTorch requires MPS float16 and no native source/library/direction-map")
    stage=Stage(args.output_root,"E05")
    try:
        verify_manifest(args.manifest,args.manifest_base)
        corpus=json.loads(args.corpus.read_text())
        frozen=stage.out/"corpus.json";save(frozen,corpus)
        if any(len(x.get("segments",[]))<4 for x in corpus["cases"]):raise ValueError("Batch corpus requires at least four explicit segments/document")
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
        pinfiles=[Path(__file__),RESEARCH/"ct2_bench.py",RESEARCH/"ct2_torch_batch.py",RESEARCH/"ct2_audit.py",RESEARCH/"ct2_series.py",args.manifest]
        if library:pinfiles.append(library)
        if args.direction_map:pinfiles.append(args.direction_map)
        save(stage.out/"predeclared-plan.json",dict(runtime=args.runtime_label,backend=args.backend,device=args.device,
            compute=args.compute,beam=5,batches=[1,2,4],token_budget=960,input_limit_per_item=480,output_limit_per_item=512,
            design="Batch1 vs2 and batch1 vs4 separately; each has three alternating pairs plus first/end baseline drift.",
            corpus=artifact(frozen),direction_map=artifact(direction_map) if direction_map else None,
            known_corpus=False,unique_documents=len(corpus["cases"]),
            independent_quality_unit="document, with nested segment-level order/completeness/parity audit",
            first_fragment="First completed batch only; the engine does not wait for absent segments. UI/TTS/Voice acceptance remains separate.",
            batch8_gate="Enabled explicitly, batch4 >=10% aggregate improvement in all three pairs, <=5% absolute drift, unchanged outputs. Use derived eight-segment documents fixed before inference.",
            artifacts=[artifact(p) for p in pinfiles]))
        # Freeze the potential batch8 corpus now, before observing any candidate output.
        grouped={}
        for case in corpus["cases"]:grouped.setdefault((case["source"],case["target"]),[]).append(case)
        long_cases=[]
        for pair,values in grouped.items():
            for i in range(0,len(values)-1,2):
                group=values[i:i+2]
                long_cases.append(dict(id="joined-"+group[0]["id"]+"-"+group[1]["id"],source=pair[0],target=pair[1],
                    segments=[part for case in group for part in case["segments"]],source_document_ids=[x["id"] for x in group]))
        longcorpus=stage.out/"batch8-derived-corpus.json"
        save(longcorpus,dict(origin="Frozen concatenation of same-direction E05 documents; no new independent quality examples",cases=long_cases))
        def variant(size,corpus_path):
            if args.backend=="native":
                argv=native_argv(library,args.model,args.manifest,args.device,args.compute,corpus_path,
                    direction_map=direction_map,batch_size=size)
                env=environment()
            else:
                argv=torch_batch_argv(args.model,args.manifest,corpus_path,batch_size=size)
                env=environment(pytorch=True)
            return dict(label=args.runtime_label+"-batch"+str(size),argv=argv,environment=env)
        outcomes={}
        def compare(size,corpus_path,baseline=1):
            name="e05-batch"+str(baseline)+"-vs"+str(size)
            result=execute_series(stage,name,dict(baseline=variant(baseline,corpus_path),candidate=variant(size,corpus_path)),
                corpus_path,4300+size*10)
            audit_path=stage.out/(name+"-nested-audit.json")
            stage.run(name+"-nested-audit",[PYTHON,"-S","-B",RESEARCH/"ct2_audit.py",
                "--config",result["config"],"--receipts",result["receipts"],"--corpus",corpus_path,
                "--kind","batch","--output",audit_path],timeout=120)
            result["nested_audit"]=str(audit_path);outcomes[size]=result;return result
        for size in (2,4):stage.scenario("batch"+str(size),lambda size=size:compare(size,frozen))
        eligible=False;reason="batch4 series did not complete"
        if 4 in outcomes:
            summary=json.loads(Path(outcomes[4]["summary"]).read_text())
            audit=json.loads(Path(outcomes[4]["nested_audit"]).read_text())
            deltas=[x["ordinary_full"].get("delta_percent") for x in summary["pairs"]]
            drift=summary["drift"]["ordinary_full"].get("delta_percent")
            eligible=(len(deltas)==3 and all(type(x) in (float,int) and x<=-10 for x in deltas)
                and type(drift) in (float,int) and abs(drift)<=5 and audit["all_segment_outputs_byte_equal"])
            reason="measured throughput, drift and exact-output gate passed" if eligible else "batch4 did not satisfy every predeclared throughput/drift/output criterion"
        gate=dict(eligible=eligible,requested=args.batch8_if_useful,reason=reason,derived_corpus=artifact(longcorpus))
        save(stage.out/"batch8-gate.json",gate)
        if eligible and args.batch8_if_useful:stage.scenario("batch8",lambda:compare(8,longcorpus,baseline=4))
        stage.state["decision"]="Review quality, progress/cancel behavior and app acceptance before integrating; no automatic promotion."
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        if stage.state["status"]!="failed":stage.finish()
if __name__=="__main__":main()
