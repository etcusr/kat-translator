#!/usr/bin/env python3
"""Actual MPS decode-phase cancellation and exact same-input recovery.
Requires a separately compiled diagnostic wrapper; never builds or signs here.
The untimed original and traced MPS libraries run sequentially, with full outputs.
"""
import argparse
import ctypes
import json
from pathlib import Path
import time
from ct2_series import *
from ct2_bench import ResearchCpu
from ct2_e04b import pinned_mps_library, DEFAULT_LIB
from ct2_e04b_shipping import source_guards


def single(engine,item,trace_step=None):
    engine.begin()
    try:
        count=engine.count(item)
        if not isinstance(count,int) or not 1<=count<=480:
            raise RuntimeError("Probe input must fit the normal 480-token limit")
        prepared=engine.prepare(item)
        if prepared["code"]!=0:raise RuntimeError("Probe preparation failed: "+str(prepared))
        before=engine.info()
        if trace_step is not None:
            if engine.lib.ot_opus_trace_inside()!=0:raise RuntimeError("Trace scope leaked before request")
            engine.lib.ot_opus_trace_arm(trace_step)
        started=time.perf_counter()
        result=engine.batch([item],beam=5,token_budget=960)
        result.update(input=item,prompt_tokens=count,seconds=time.perf_counter()-started,
                      prepare=prepared,runtime_before=before,runtime_after=engine.info())
        if trace_step is not None:
            result.update(decoder_steps=engine.lib.ot_opus_trace_steps(),
                          scope_active_after=engine.lib.ot_opus_trace_inside(),cancel_after_step=trace_step)
        return result
    finally:
        engine.end()


def complete(result):
    return result["code"]==0 and len(result["outputs"])==1 and result["outputs"][0]["code"]==0 and bool(
        result["outputs"][0]["output"].strip())


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--library",type=Path,default=DEFAULT_LIB)
    parser.add_argument("--trace-library",type=Path,required=True)
    parser.add_argument("--trace-receipt",type=Path)
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--manifest-base",type=Path,default=ROOT)
    parser.add_argument("--direction-map",type=Path)
    parser.add_argument("--corpus",type=Path,required=True)
    parser.add_argument("--case-id",action="append",required=True,
                        help="Explicit known inputs to probe; repeat for each required direction.")
    parser.add_argument("--cancel-step",type=int,default=3)
    args=parser.parse_args()
    if args.cancel_step<1:parser.error("--cancel-step must be positive")
    if len(set(args.case_id))!=len(args.case_id):parser.error("Duplicate case IDs are not allowed")
    stage=Stage(args.output_root,"E04b-active-MPS-decode-cancellation")
    engine=None
    try:
        source_pin=source_guards(include_cpu=False)
        runtime_pin=pinned_mps_library(args.library)
        trace_receipt=args.trace_receipt or args.trace_library.parent/"receipt.json"
        receipt=json.loads(trace_receipt.read_text())
        if receipt.get("status")!="completed" or not receipt.get("main_library_preserved"):
            raise RuntimeError("Completed trace build with an unchanged timed library is required")
        if sha(args.trace_library)!=receipt["artifact"]["sha256"]:
            raise RuntimeError("Diagnostic library differs from its build receipt")
        if sha(args.library)!=receipt["main_library_before"]["sha256"]:
            raise RuntimeError("Trace and untraced MPS libraries do not share the pinned original")
        for key in ("diagnostic_source","diagnostic_header","diagnostic_exports"):
            pin=receipt[key]
            if sha(Path(pin["path"]))!=pin["sha256"]:raise RuntimeError("Diagnostic build input changed: "+key)
        verification=verify_manifest(args.manifest,args.manifest_base)
        save(stage.out/"model-verification.json",verification)
        data=json.loads(args.corpus.read_text())
        indexed={item["id"]:item for item in data["cases"]}
        if len(indexed)!=len(data["cases"]) or any(key not in indexed for key in args.case_id):
            raise ValueError("Selected IDs must exist in a unique-ID corpus")
        cases=[indexed[key] for key in args.case_id]
        if any("segments" in x or not isinstance(x.get("text"),str) or not x["text"] for x in cases):
            raise ValueError("Probe requires complete explicit source text per selected case")
        mapping=json.loads(args.direction_map.read_text()) if args.direction_map else None
        if mapping is not None and any(x["source"]+"-"+x["target"] not in mapping for x in cases):
            raise ValueError("Direction map does not cover every selected input")
        save(stage.out/"selected-inputs.json",dict(origin=artifact(args.corpus),cases=cases))
        if mapping is not None:save(stage.out/"direction-map.json",mapping)
        save(stage.out/"predeclared-plan.json",dict(
            runtime=runtime_pin,sources=source_pin,trace_library=artifact(args.trace_library),
            trace_receipt=artifact(trace_receipt),model_manifest=artifact(args.manifest),
            corpus=artifact(args.corpus),selected_case_ids=args.case_id,
            direction_map=artifact(args.direction_map) if args.direction_map else None,
            generator=dict(device="mps",compute="float16",beam=5,batch=1,input_limit=480,output_limit=512),
            cancel_step=args.cancel_step,
            proof="Trace RAII covers exactly replica->translate. At step N it sets the ordinary atomic cancellation flag; the unchanged hook throws.",
            required="Real device=mps/effective_compute=float16; complete untraced reference; equal traced reference; code2 and empty output at exact step N; closed trace scope; equal subsequent response to the exact same input without reloading.",
            scope="Untimed native diagnostic only. This does not score translation quality or prove Swift dispatch, external cross-thread cancellation latency, ASR/TTS, OS memory pressure or physical-device behavior.",
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_mps_trace_build.py",
                RESEARCH/"ct2_e04b_shipping.py",RESEARCH/"ct2_bench.py",RESEARCH/"ct2_series.py")]))
        with (stage.out/"probe.jsonl").open("x") as stream:
            def emit(row):
                stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush()
            checks=[]
            def checked(name,item,result,passed):
                row=dict(type="check",name=name,id=item["id"],passed=bool(passed),result=result)
                emit(row);checks.append(dict(name=name,id=item["id"],passed=bool(passed)))
                if not passed:raise RuntimeError("MPS decode probe failed: "+item["id"]+" / "+name)
            emit(dict(type="metadata",plan=artifact(stage.out/"predeclared-plan.json"),started=time.time()))
            try:
                references={}
                engine=ResearchCpu(args.model,args.library,mapping,"mps","float16","float16")
                for item in cases:
                    result=single(engine,item)
                    checked("untraced_mps_reference",item,result,complete(result))
                    references[item["id"]]=result["outputs"][0]["output"]
                engine.close();engine=None
                emit(dict(type="reference_runtime_closed",reason="No concurrent reference/trace weight residency"))
                engine=ResearchCpu(args.model,args.trace_library,mapping,"mps","float16","float16")
                for name,argspec,restype in (
                    ("arm",[ctypes.c_int],None),("steps",[],ctypes.c_int),("inside",[],ctypes.c_int)):
                    fn=getattr(engine.lib,"ot_opus_trace_"+name);fn.argtypes=argspec;fn.restype=restype
                for item in cases:
                    reference=references[item["id"]]
                    traced=single(engine,item,0)
                    checked("traced_reference_equals_untraced",item,traced,
                        complete(traced) and traced["outputs"][0]["output"]==reference and
                        traced["decoder_steps"]>args.cancel_step and traced["scope_active_after"]==0)
                    cancelled=single(engine,item,args.cancel_step)
                    checked("cancel_exact_active_decode_step",item,cancelled,
                        cancelled["code"]==2 and len(cancelled["outputs"])==1 and
                        cancelled["outputs"][0]["code"]==2 and cancelled["outputs"][0]["output"]=="" and
                        cancelled["decoder_steps"]==args.cancel_step and cancelled["scope_active_after"]==0 and
                        cancelled["prepare"]["actual_loads"]==0)
                    recovered=single(engine,item,0)
                    checked("same_input_recovery_without_reload",item,recovered,
                        complete(recovered) and recovered["outputs"][0]["output"]==reference and
                        recovered["decoder_steps"]>args.cancel_step and recovered["scope_active_after"]==0 and
                        recovered["prepare"]["actual_loads"]==0 and
                        recovered["runtime_after"]["load_count"]==cancelled["runtime_after"]["load_count"])
                engine.close();engine=None
                emit(dict(type="completed",checks=len(checks),passed=sum(x["passed"] for x in checks),finished=time.time()))
                stage.state.update(status="completed",checks=checks,raw=artifact(stage.out/"probe.jsonl"),
                    unique_inputs=len(cases),active_decode_phase_verified=True,
                    limits="Diagnostic same-thread hook sets the ordinary flag inside real MPS decode. External cross-thread cancellation and full app/device acceptance remain separate.")
            except BaseException as error:
                emit(dict(type="failed",error=str(error),error_type=type(error).__name__,finished=time.time()))
                raise
        source_guards(include_cpu=False)
        pinned_mps_library(args.library)
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__)
        raise
    finally:
        if engine is not None:engine.close()
        stage.state["finished"]=time.time();stage.persist()


if __name__=="__main__":main()
