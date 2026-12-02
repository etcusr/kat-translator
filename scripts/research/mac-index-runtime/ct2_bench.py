#!/usr/bin/env python3
"""Isolated native CT2 research harness: explicit device/precision, batch and residency.
Pairs must vary one configuration factor. Full texts, per-item EOS/limit status,
actual runtime load counters, wall time and process memory snapshots are retained.
This is an engine harness, not Swift/UI/physical-device/voice acceptance.
"""
import argparse
from collections import OrderedDict
import ctypes as c
import json
import math
from pathlib import Path
import platform
import random
import sys
import time

from opus_bench import Cpu, Metrics, measured, small_artifact, warmups

class ResearchCpu(Cpu):
    def __init__(self,model,library,direction_map,device,compute,expected_compute):
        self.lib=L=c.CDLL(str(library.resolve()))
        ptr,txt,integer=c.c_void_p,c.c_char_p,c.c_int
        signatures={
            "free":([ptr],None),"flag_create":([],ptr),"flag_cancel":([ptr],None),
            "flag_free":([ptr],None),"last_error":([],txt),
            "count":([ptr,txt,txt,txt],integer),"prepare":([ptr,txt,txt,ptr],integer),
            "run":([ptr,txt,txt,txt,ptr,txt,c.c_size_t],integer),
            "count_direction":([ptr,txt,txt,txt],integer),
            "prepare_direction":([ptr,txt,ptr],integer),
            "run_direction":([ptr,txt,txt,txt,ptr,txt,c.c_size_t],integer),
            "research_load":([txt,txt,txt],ptr),"research_info":([ptr],txt),
            "research_unload":([ptr],integer),
            "research_batch":([ptr,c.POINTER(txt),integer,txt,txt,ptr,c.POINTER(txt),
                               c.POINTER(c.c_size_t),c.POINTER(integer),integer,integer],integer),
        }
        for name,(argtypes,restype) in signatures.items():
            fn=getattr(L,"ot_opus_"+name);fn.argtypes=argtypes;fn.restype=restype
        self.context=L.ot_opus_research_load(str(model.resolve()).encode(),device.encode(),compute.encode())
        if not self.context:raise RuntimeError("Explicit CT2 load failed: "+self.error())
        self.direction_map,self.active,self.flag=direction_map,None,None
        self.device,self.compute,self.expected_compute=device,compute,expected_compute
    def route(self,item):
        direction,marker=super().route(item)
        if self.direction_map is None and item["source"]=="en":
            tag={"ru":"rus","uk":"ukr","be":"bel"}.get(item["target"])
            if tag is not None:marker=">>"+tag+"<<"
        return direction,marker
    def info(self):
        value=self.lib.ot_opus_research_info(self.context)
        if not value:raise RuntimeError("Missing native runtime telemetry")
        return json.loads(value)
    def prepare(self,item):
        before=self.info()
        result=super().prepare(item)
        after=self.info()
        if result["code"]==0:
            if after["device"]!=self.device or after["effective_compute_type"]!=self.expected_compute:
                raise RuntimeError("Actual backend/precision differs: "+json.dumps(after))
        result.update(runtime_before=before,runtime_after=after,
                      model_loaded=after["load_count"]>before["load_count"],
                      actual_loads=after["load_count"]-before["load_count"],
                      cache_hit=result["code"]==0 and after["load_count"]==before["load_count"])
        return result
    def batch(self,items,beam,token_budget,capacity=65536):
        direction,marker=self.route(items[0])
        if any(self.route(x)!=(direction,marker) for x in items):
            raise ValueError("A batch must use exactly one direction/marker")
        n=len(items);texts=(c.c_char_p*n)(*(x["text"].encode() for x in items))
        buffers=[c.create_string_buffer(capacity) for _ in items]
        outputs=(c.c_char_p*n)(*(c.cast(x,c.c_char_p) for x in buffers))
        sizes=(c.c_size_t*n)(*(len(x) for x in buffers));codes=(c.c_int*n)()
        code=self.lib.ot_opus_research_batch(self.context,texts,n,direction.encode(),marker.encode(),
                                             self.flag,outputs,sizes,codes,beam,token_budget)
        return dict(code=code,outputs=[dict(id=item["id"],code=codes[i],
                        output=buffers[i].value.decode("utf-8","strict")) for i,item in enumerate(items)],
                    error=self.error() if code<0 else None)
    def unload(self):
        code=self.lib.ot_opus_research_unload(self.context)
        if code:raise RuntimeError("Explicit model unload failed")
        self.active=None

class Pool:
    def __init__(self,args,direction_map):
        self.args=args;self.direction_map=direction_map;self.contexts=OrderedDict()
        self.created_contexts=0;self.evicted_contexts=0;self.closed_model_loads=0
    def key(self,item):
        if self.args.residency==1:return "single"
        if self.direction_map is not None:
            return self.direction_map[item["source"]+"-"+item["target"]]["direction"]
        group=lambda lang:"zle" if lang in ("ru","uk","be") else lang
        return group(item["source"])+"-"+group(item["target"])
    def get(self,item):
        key=self.key(item);created=False
        if key not in self.contexts:
            if len(self.contexts)>=self.args.residency:
                _,old=self.contexts.popitem(last=False)
                self.closed_model_loads+=old.info()["load_count"];old.close();self.evicted_contexts+=1
            self.contexts[key]=ResearchCpu(self.args.model,self.args.library,self.direction_map,
                                           self.args.device,self.args.compute,self.args.expected_compute)
            self.created_contexts+=1;created=True
        self.contexts.move_to_end(key)
        return self.contexts[key],created
    def info(self):
        entries={key:e.info() for key,e in self.contexts.items()}
        return dict(created_contexts=self.created_contexts,evicted_contexts=self.evicted_contexts,
                    live_contexts=len(entries),runtimes=entries,
                    total_actual_loads=self.closed_model_loads+sum(x["load_count"] for x in entries.values()))
    def unload(self):
        for e in self.contexts.values():e.unload()
    def close(self):
        for e in self.contexts.values():
            self.closed_model_loads+=e.info()["load_count"];e.close()
        self.contexts.clear()

def segments(item):
    if "segments" not in item:return [item]
    return [dict(id=part.get("id",item["id"]+"-%02d"%i),text=part["text"],
                 source=item["source"],target=item["target"]) for i,part in enumerate(item["segments"])]

def batches(items,counts,maximum,budget):
    result=[];group=[];tokens=0
    for item,count in zip(items,counts):
        if count>budget:raise ValueError("Individual input exceeds declared token budget")
        if group and (len(group)>=maximum or tokens+count>budget):
            result.append(group);group=[];tokens=0
        group.append(item);tokens+=count
    if group:result.append(group)
    return result

def request(pool,item,args,pre_cancel=False):
    started=time.perf_counter()
    before=pool.info()
    engine,created=pool.get(item)
    items=segments(item)
    engine.begin()
    try:
        count_start=time.perf_counter()
        counts=[engine.count(x) for x in items]
        if any(type(x)!=int or x<1 for x in counts):raise RuntimeError("Invalid native token counts")
        count_time=time.perf_counter()-count_start
        if max(counts)>480:
            return dict(type="skipped",reason="input_limit",code=1,prompt_tokens=max(counts),output="",
                        seconds=time.perf_counter()-started,request_seconds=time.perf_counter()-started,
                        input=item,counts=counts,model_loaded=False)
        plan=batches(items,counts,args.batch_size,args.token_budget)
        prep_start=time.perf_counter()
        if pre_cancel:engine.cancel()
        prepared=engine.prepare(items[0])
        prep_time=time.perf_counter()-prep_start
        if prepared["code"]!=0:
            return dict(type="result",code=prepared["code"],output="",input=item,counts=counts,
                        seconds=time.perf_counter()-started,request_seconds=time.perf_counter()-started,
                        prepare_seconds=prep_time,count_seconds=count_time,runtime=prepared)
        results=[];groups=[];first=None;run_start=time.perf_counter()
        for group in plan:
            tick=time.perf_counter();answer=engine.batch(group,args.beam,args.token_budget)
            group_seconds=time.perf_counter()-tick
            groups.append(dict(ids=[x["id"] for x in group],seconds=group_seconds,**answer))
            if answer["code"]!=0:
                return dict(type="result",code=answer["code"],output="",input=item,groups=groups,
                            seconds=time.perf_counter()-started,request_seconds=time.perf_counter()-started)
            results.extend(answer["outputs"])
            if first is None and any(x["output"] for x in answer["outputs"]):first=time.perf_counter()-started
            if any(x["code"]!=0 or not x["output"] for x in answer["outputs"]):
                return dict(type="result",code=1 if any(x["code"]==1 for x in answer["outputs"]) else -1,
                    output="",input=item,groups=groups,segment_outputs=results,
                    error="An individual item failed EOS/output-capacity validation",
                    seconds=time.perf_counter()-started,request_seconds=time.perf_counter()-started)
        run_time=time.perf_counter()-run_start
        after=pool.info()
        output="\n".join(x["output"] for x in results)
        return dict(type="result",code=0,input=item,output=output,segment_outputs=results,groups=groups,
                    prompt_tokens=sum(counts),per_item_prompt_tokens=counts,
                    seconds=time.perf_counter()-started,request_seconds=time.perf_counter()-started,
                    count_seconds=count_time,prepare_seconds=prep_time,run_seconds=run_time,
                    first_completed_batch_seconds=first,first_token_seconds=None,
                    model_loaded=prepared["model_loaded"],actual_loads=prepared["actual_loads"],
                    cache_hit=prepared["cache_hit"],context_created=created,pool_before=before,pool_after=after,
                    runtime_prepare=prepared)
    finally:
        engine.end()

def ordered(cases,seed,policy):
    if policy=="corpus":return list(cases)
    values=list(cases);random.Random(seed).shuffle(values)
    if policy=="shuffle":return values
    groups=OrderedDict()
    for item in values:groups.setdefault((item["source"],item["target"]),[]).append(item)
    result=[]
    while any(groups.values()):
        for group in groups.values():
            if group:result.append(group.pop())
    return result

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--library",type=Path)
    parser.add_argument("--backend",choices=("native","pytorch"),default="native")
    parser.add_argument("--metrics",type=Path,required=True)
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--corpus",type=Path,required=True)
    parser.add_argument("--output",type=Path,required=True)
    parser.add_argument("--label",required=True)
    parser.add_argument("--direction-map",type=Path)
    parser.add_argument("--device",choices=("cpu","mps"),required=True)
    parser.add_argument("--compute",choices=("float32","float16","int8_float32"),required=True)
    parser.add_argument("--expected-compute",choices=("float32","float16","int8_float32"),required=True)
    parser.add_argument("--batch-size",type=int,choices=(1,2,4,8),default=1)
    parser.add_argument("--token-budget",type=int,default=960)
    parser.add_argument("--beam",type=int,choices=(1,3,5),default=5)
    parser.add_argument("--residency",type=int,choices=(1,2),default=1)
    parser.add_argument("--repeats",type=int,default=1)
    parser.add_argument("--conditioning-passes",type=int,default=0)
    parser.add_argument("--order-seed",type=int,default=4100)
    parser.add_argument("--order",choices=("shuffle","corpus","alternating"),default="shuffle")
    parser.add_argument("--unload-check",action="store_true")
    args=parser.parse_args()
    if args.repeats<1 or args.conditioning_passes<0 or not 480<=args.token_budget<=4096:
        parser.error("Invalid repeats/conditioning/token budget")
    if args.backend=="native" and args.library is None:parser.error("Native backend requires --library")
    if args.backend=="pytorch" and args.library is not None:parser.error("PyTorch backend does not accept a native library")
    corpus=json.loads(args.corpus.read_text());cases=corpus["cases"]
    if not cases or len({x["id"] for x in cases})!=len(cases):raise ValueError("Unique nonempty case IDs required")
    for item in cases:
        for part in segments(item):
            for key in ("id","source","target","text"):
                if not isinstance(part.get(key),str) or not part[key] or "\0" in part[key]:
                    raise ValueError("Invalid corpus field")
    direction_map=json.loads(args.direction_map.read_text()) if args.direction_map else None
    artifacts={key:small_artifact(p) for key,p in {
        "runner":Path(__file__),"engine":Path(__file__).with_name("opus_bench.py"),
        "metrics":args.metrics,"corpus":args.corpus,"manifest":args.manifest}.items()}
    if args.library:artifacts["library"]=small_artifact(args.library)
    if args.backend=="pytorch":
        from ct2_torch_batch import TorchPool
        artifacts["batch_adapter"]=small_artifact(Path(__file__).with_name("ct2_torch_batch.py"))
        artifacts["worker"]=small_artifact(Path(__file__).resolve().parents[3]/"shared/native/OpusGPU/opus_gpu.py")
    if args.direction_map:artifacts["direction_map"]=small_artifact(args.direction_map)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    pool=None
    with args.output.open("x") as stream:
        def save(row):
            stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush()
        try:
            metrics=Metrics(args.metrics)
            save(dict(type="metadata",schema_version=1,label=args.label,engine=("ct2-" if args.backend=="native" else "pytorch-")+args.device,
                model=str(args.model.resolve()),artifacts=artifacts,external_manifest=json.loads(args.manifest.read_text()),
                corpus_cases=len(cases),case_ids=[x["id"] for x in cases],repeats=args.repeats,
                order_seed=args.order_seed,order=args.order,
                measured_orders=[dict(seed=args.order_seed+rep,ids=[x["id"] for x in ordered(cases,args.order_seed+rep,args.order)])
                                 for rep in range(1,args.repeats+1)],
                started=time.time(),python=sys.version,os=platform.system(),machine=platform.machine(),
                settings=dict(backend=args.backend,device=args.device,requested_compute=args.compute,expected_actual_compute=args.expected_compute,
                              threads=4,beam=args.beam,batch_size=args.batch_size,token_budget=args.token_budget,
                              max_input_per_item=480,max_output_per_item=512,residency=args.residency),
                timing_scope="Engine: tokenize + prepare + complete batch(es); no UI, ASR, TTS or document segmentation",
                first_fragment_metric="First complete native batch, not first token, whole voice phrase or audible TTS",
                weights_hashed_by_runner=False,memory_sampling_seconds=.1,
                memory_notes="Process footprint/RSS/Metal are separate, non-additive, sampled peaks may miss transients"))
            pool=(Pool if args.backend=="native" else TorchPool)(args,direction_map)
            warm=warmups([dict(x,text=segments(x)[0]["text"]) for x in cases])
            successful=skipped=0
            passes=[("warmup",warm)]
            passes.extend(("conditioning",ordered(cases,args.order_seed,args.order)) for _ in range(args.conditioning_passes))
            passes.extend(("measurement",ordered(cases,args.order_seed+rep,args.order)) for rep in range(1,args.repeats+1))
            rep=0
            for kind,items in passes:
                if kind=="measurement":rep+=1
                for item in items:
                    result=measured(metrics,lambda:request(pool,item,args))
                    valid=result["thermal_valid"] and (result["type"]=="skipped" or
                          (result["code"]==0 and bool(result["output"].strip())))
                    result.update(id=item["id"],source=item["source"],target=item["target"],pass_number=rep,
                                  warmup=kind!="measurement",phase=kind,
                                  include_in_performance=kind=="measurement" and result["type"]=="result" and valid)
                    save(result)
                    print(args.label,kind,item["id"],round(result["seconds"],4),flush=True)
                    if not valid:raise RuntimeError("Request or thermal validation failed")
                    if kind=="measurement":
                        successful+=result["type"]=="result";skipped+=result["type"]=="skipped"
            for name,cancelled in (("cancel_before_prepare",True),("recovery_after_cancel",False)):
                result=measured(metrics,lambda:request(pool,warm[0],args,pre_cancel=cancelled))
                passed=result["code"]==(2 if cancelled else 0) and result["thermal_valid"]
                result.update(type="validation",name=name,passed=passed,include_in_performance=False)
                save(result)
                if not passed:raise RuntimeError("Functional validation failed: "+name)
            if args.unload_check:
                before=request(pool,warm[0],args)
                info_before=pool.info();memory_before=metrics.snapshot()
                pool.unload()
                info_unloaded=pool.info();memory_unloaded=metrics.snapshot()
                after=request(pool,warm[0],args)
                passed=before["code"]==after["code"]==0 and before["output"]==after["output"] and all(
                    not v["loaded"] for v in info_unloaded["runtimes"].values()) and after["actual_loads"]==1
                save(dict(type="validation",name="unload_reload",passed=passed,include_in_performance=False,
                          before=before,after=after,info_before=info_before,info_unloaded=info_unloaded,
                          memory_before=memory_before,memory_unloaded=memory_unloaded,
                          scope="Explicit runtime unload, not induced OS memory pressure"))
                if not passed:raise RuntimeError("Unload/reload validation failed")
            total_info=pool.info();pool.close();pool=None
            save(dict(type="completed",finished=time.time(),successful_measured_requests=successful,
                skipped_measured_requests=skipped,expected_measured_requests=len(cases)*args.repeats,
                pool_info_before_close=total_info,metrics=metrics.snapshot()))
        except BaseException as error:
            save(dict(type="failed",error_type=type(error).__name__,error=str(error),finished=time.time()))
            raise
        finally:
            if pool is not None:pool.close()

if __name__=="__main__":
    main()
