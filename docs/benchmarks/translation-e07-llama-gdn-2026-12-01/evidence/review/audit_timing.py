#!/usr/bin/env python3
"""Independent stdlib recomputation of completed E07 timing JSONL. Never imports a native/model runtime."""
import argparse, collections, hashlib, json, math, pathlib, random, time
P=pathlib.Path
ROOT=P("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
PAIRS=((0,1),(3,2),(4,5))
VARIANTS=("baseline","candidate","candidate","baseline","baseline","candidate","baseline")
SEEDS=(8701,8701,8702,8702,8703,8703,8701)
STRESS="mtp-synthetic_long_ru"
MEMORY=("footprint","resident","resident_process_peak","metal_allocated")
inputs={}
checks=0

def require(ok,message):
    global checks
    checks+=1
    if not ok:raise ValueError(message)
def read(path,sha=None):
    p=P(path).resolve();require(p.is_file() and p.stat().st_size<=16*1024*1024,"Bounded text evidence only")
    data=p.read_bytes();r=dict(path=str(p),bytes=len(data),sha256=hashlib.sha256(data).hexdigest())
    if sha:require(r["sha256"]==sha,"Evidence SHA mismatch: "+str(p))
    if str(p) in inputs:require(inputs[str(p)]==r,"Evidence changed during audit")
    inputs[str(p)]=r
    return data
def jr(path,sha=None):return json.loads(read(path,sha))
def pct(values,p):
    s=sorted(values);require(bool(s),"Empty percentile")
    return s[max(0,math.ceil(len(s)*p)-1)]
def describe(rows):
    t=[r["total_seconds"] for r in rows];f=[r["first_token_seconds"] for r in rows]
    return dict(n=len(t),sum_seconds=sum(t),mean_seconds=sum(t)/len(t),p50_seconds=pct(t,.5),
                p95_seconds=pct(t,.95),p95_sample_gate_100_met=len(t)>=100,
                native_first_token_p50_seconds=pct(f,.5),native_first_token_p95_seconds=pct(f,.95),
                native_first_token_sum_seconds=sum(f),first_useful_seconds=None)
def memory(rows):return {k:max(r["memory_peak"][k] for r in rows) for k in MEMORY}
def delta(a,b):return 100*(b/a-1)
def sumtime(rows):return sum(r["total_seconds"] for r in rows)
def save(p,v):
    with p.open("x") as f:f.write(json.dumps(v,ensure_ascii=False,indent=2,allow_nan=False)+"\n")

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--experiment",type=P,default=BASE/"e07")
    parser.add_argument("--output",type=P,default=BASE/"e07-review/timing-independent.json")
    a=parser.parse_args();out=a.experiment
    receipt=jr(out/"timing-receipts/state.json")
    require(receipt["status"]=="completed","Seven-block timing series must finish before audit")
    schedule=jr(out/"timing-schedule.json",receipt["config_sha256"])
    pins=jr(out/"input-pins.json");pin_sha=inputs[str((out/"input-pins.json").resolve())]["sha256"]
    runtime=jr(out/"runtime-pins.json")
    corpus=jr(pins["corpus"]["path"],pins["corpus"]["sha256"]);cases=corpus["cases"]
    ids=[c["id"] for c in cases];ordinary_ids=[i for i in ids if i!=STRESS]
    require(len(ids)==30 and len(ordinary_ids)==29 and STRESS in ids,"Expected 29 ordinary plus one stress input")
    require(len(schedule["runs"])==len(receipt["runs"])==7,"Expected seven timing blocks")
    benchmark_pin=next(x for x in pins["source_artifacts"] if P(x["path"]).name=="bench.py")
    runner_pin=next(x for x in pins["source_artifacts"] if P(x["path"]).name=="run_series.py")
    require(receipt["runner_sha256"]==runner_pin["sha256"],"Series runner metadata pin mismatch")
    read(benchmark_pin["path"],benchmark_pin["sha256"]);read(runner_pin["path"],runner_pin["sha256"])
    chains=runtime["toolchains"];keys=("sdk","architecture","deployment","compiler","configuration")
    require(all(chains["baseline"][k]==chains["candidate"][k] for k in keys),"Compiler/SDK/configuration mismatch")
    require(runtime["toolchain_matched"] is True,"Toolchain flag mismatch")
    require(runtime["baseline"]["inputs"]==runtime["candidate"]["inputs"],"Native wrapper input pins differ")
    for variant in ("baseline","candidate"):
        r=runtime[variant]["receipt"];read(r["path"],r["sha256"])
    blocks=[];all_answers=collections.defaultdict(dict);warm_answers=collections.defaultdict(dict)
    for position,(spec,rec,variant,seed) in enumerate(zip(schedule["runs"],receipt["runs"],VARIANTS,SEEDS),1):
        require(spec["id"]==rec["id"]=="e07-%02d-"%position+variant,"Block order/identity changed")
        require(rec["status"]=="completed" and rec["exit_code"]==0 and rec["measured_results"]==30 and rec["skipped_results"]==0,
                "Incomplete/failed/skipped timing block")
        data=read(spec["result"],rec["jsonl_sha256"]);rows=[json.loads(line) for line in data.decode().splitlines() if line.strip()]
        require(collections.Counter(r["type"] for r in rows)=={"metadata":1,"loaded":1,"result":32,"completed":1},"Unexpected timing row coverage")
        require(rows[0]["type"]=="metadata" and rows[-1]["type"]=="completed","Missing completed timing state")
        meta=rows[0];load=next(r for r in rows if r["type"]=="loaded");end=rows[-1]
        require(meta["label"]==spec["id"] and meta["engine"]=="gguf" and meta["prompt_profile"]=="index","Unexpected runtime/profile")
        require(meta["prompt_spec"]["gguf_output_policy"]=="legacy UTF-8 replacement and strip","Saved-output policy changed")
        require(meta["manifest"]==pins and meta["manifest_sha256"]==pin_sha,"Embedded input pins changed")
        require(meta["library_sha256"]==runtime[variant]["artifacts"]["libTranslationRuntime-mtp.dylib"]["sha256"],"Actual ordinary MTP library metadata pin mismatch")
        require(meta["script_sha256"]==benchmark_pin["sha256"] and meta["metrics_sha256"]==pins["metrics"]["sha256"]
                and meta["corpus_sha256"]==pins["corpus"]["sha256"] and meta["model_bytes"]==pins["model"]["bytes"],"Script/metrics/corpus/model metadata pin mismatch")
        require(meta["repeats"]==1 and meta["case_ids"]==ids and meta["corpus_cases"]==meta["corpus_total_cases"]==30,"Timing corpus coverage changed")
        require(meta["partial_delivery"] is False,"Unexpected partial delivery profile")
        require(meta["manifest"]["host"]["cpu"]=="Apple M1 Max","Wrong measured host metadata")
        expected=list(ids);random.Random(seed).shuffle(expected)
        require(meta["measured_orders"]==[dict(seed=seed,ids=expected)],"Frozen order/seed mismatch")
        result=[r for r in rows if r["type"]=="result"];warm=[r for r in result if r["warmup"]];measured=[r for r in result if not r["warmup"]]
        require([r["id"] for r in warm]==["warm-ru-en","warm-en-ru"] and [r["pass_number"] for r in warm]==[0,0],"Warmup order/count mismatch")
        require([r["id"] for r in measured]==expected and all(r["pass_number"]==1 for r in measured),"Measured request order/count mismatch")
        for r in result:
            require(r["code"]==0 and isinstance(r["output"],str) and bool(r["output"].strip()),"Incomplete saved response")
            require(hashlib.sha256(r["output"].encode()).hexdigest()==r["output_sha256"] and len(r["output"])==r["output_chars"],"Full saved-output SHA/length mismatch")
            require(math.isfinite(r["total_seconds"]) and r["total_seconds"]>0 and r["count_seconds"]>=0 and
                    r["run_seconds"]==r["seconds"] and math.isclose(r["total_seconds"],r["count_seconds"]+r["run_seconds"],abs_tol=1e-8),
                    "Request time identity mismatch")
            require(0<=r["first_token_seconds"]<=r["run_seconds"]+1e-3,"Invalid native first-token timing")
            require(r["first_useful_seconds"] is None and r["partial_count"]==0,"Unexpected first-useful/partial timing")
            require(r["thermal_valid"] is True and r["thermal_wait_seconds"]==0 and r["memory_peak"]["thermal"]==0,"Timing thermal/wait guard failed")
            for key in MEMORY:
                require(r["memory_peak"][key]>=max(r["metrics_before"][key],r["metrics_after"][key]),"Peak below boundary sample")
            bank=warm_answers if r["warmup"] else all_answers
            bank[r["id"]][spec["id"]]=r["output"]
        ordinary=[r for r in measured if r["id"]!=STRESS];stress=[r for r in measured if r["id"]==STRESS]
        require(len(ordinary)==29 and len(stress)==1,"Ordinary/stress split mismatch")
        blocks.append(dict(id=spec["id"],variant=variant,pid=rec["pid"],seed=seed,
                           ordinary=ordinary,stress=stress,measured=measured,
                           ordinary_stats=describe(ordinary),stress_stats=describe(stress),
                           ordinary_memory=memory(ordinary),all_measured_memory=memory(measured),
                           load=load,completed=end,result_receipt=inputs[str(P(spec["result"]).resolve())]))
    require(len({b["pid"] for b in blocks})==7,"Timing process reused")
    pairs=[];pooled={"baseline":[],"candidate":[]};pooled_all={"baseline":[],"candidate":[]}
    for number,(bi,ci) in enumerate(PAIRS,1):
        b,c=blocks[bi],blocks[ci]
        require(b["variant"]=="baseline" and c["variant"]=="candidate" and b["seed"]==c["seed"],"Pair/order mismatch")
        bm,cm=b["ordinary_memory"],c["ordinary_memory"]
        pairs.append(dict(pair=number,baseline=b["id"],candidate=c["id"],
                          ordinary_total_delta_percent=delta(sumtime(b["ordinary"]),sumtime(c["ordinary"])),
                          stress_total_delta_percent=delta(sumtime(b["stress"]),sumtime(c["stress"])),
                          all_measured_total_delta_percent=delta(sumtime(b["measured"]),sumtime(c["measured"])),
                          ordinary_sampled_memory_delta_percent={k:delta(bm[k],cm[k]) for k in MEMORY},
                          all_measured_sampled_memory_delta_percent={k:delta(b["all_measured_memory"][k],c["all_measured_memory"][k]) for k in MEMORY}))
        for label,block in (("baseline",b),("candidate",c)):
            pooled[label]+=block["ordinary"];pooled_all[label]+=block["measured"]
    drift=delta(sumtime(blocks[0]["ordinary"]),sumtime(blocks[6]["ordinary"]))
    case_drift={case:delta(next(r["total_seconds"] for r in blocks[0]["measured"] if r["id"]==case),
                           next(r["total_seconds"] for r in blocks[6]["measured"] if r["id"]==case)) for case in ids}
    answer_reviews=[];changed=[]
    for case in cases:
        bank=all_answers[case["id"]]
        old=sorted({v for k,v in bank.items() if k.endswith("baseline")});new=sorted({v for k,v in bank.items() if k.endswith("candidate")})
        r=dict(input=case,outputs_by_run=bank,baseline_distinct_outputs=old,candidate_distinct_outputs=new,
               baseline_stable=len(old)==1,candidate_stable=len(new)==1,cross_variant_equal=old==new,
               control_drift_percent=case_drift[case["id"]],
               precise_individual_speed_claim_allowed=abs(drift)<=5 and abs(case_drift[case["id"]])<=5)
        answer_reviews.append(r)
        if old!=new or len(old)!=1 or len(new)!=1:changed.append(r)
    original_summary=out/"timing-summary.json"
    if original_summary.exists():
        published=jr(original_summary)
        require(math.isclose(published["drift"]["ordinary_full"]["delta_percent"],drift,abs_tol=1e-9),"Controller drift disagrees")
        require(all(math.isclose(x["ordinary_full"]["delta_percent"],y["ordinary_total_delta_percent"],abs_tol=1e-9)
                    for x,y in zip(published["pairs"],pairs)) and len(published["pairs"])==3,"Controller pair arithmetic disagrees")
    pooled_memory={v:memory(rows) for v,rows in pooled.items()};pooled_memory_all={v:memory(rows) for v,rows in pooled_all.items()}
    for b in blocks:
        for key in ("ordinary","stress","measured"):del b[key]
    for r in list(inputs.values()):read(r["path"],r["sha256"])
    result=dict(schema="kat.e07.timing-independent-recomputation.v1",status="PASS",generated_unix=time.time(),
                source_sha256=hashlib.sha256(P(__file__).read_bytes()).hexdigest(),checks=checks,
                inputs=list(inputs.values()),toolchains=chains,toolchain_matched=True,
                metadata_runtime_pins=runtime,
                counts=dict(processes=7,measured=210,ordinary=203,stress=7,warmups=14,total_completed=224,
                            paired_ordinary_per_variant=87,paired_stress_per_variant=3,paired_all_per_variant=90,drift_control_ordinary=29,
                            unique_known_ordinary_inputs=29,unique_known_stress_inputs=1),
                blocks=blocks,pairs=pairs,ordinary_control_drift_percent=drift,
                precise_overall_speed_claim_permitted=abs(drift)<=5,
                pooled_ordinary={v:describe(rows) for v,rows in pooled.items()},
                pooled_ordinary_memory=pooled_memory,pooled_all_measured_memory=pooled_memory_all,
                pooled_ordinary_memory_delta_percent={k:delta(pooled_memory["baseline"][k],pooled_memory["candidate"][k]) for k in MEMORY},
                pooled_all_memory_delta_percent={k:delta(pooled_memory_all["baseline"][k],pooled_memory_all["candidate"][k]) for k in MEMORY},
                changed_outputs=changed,all_known_outputs=answer_reviews,warmup_outputs=dict(warm_answers),
                p95_scope="Preliminary screening only:87 paired ordinary requests per variant, below the100-request acceptance target; no confidence or product-latency claim.",
                output_scope="Exact equality refers to complete saved timing text after legacy UTF-8 replacement and strip, not raw C-buffer bytes. Strict UTF-8 functional comparisons are separate.",
                memory_scope="Sampled harness-process footprint, RSS, lifetime RSS peak and Metal allocation are separate; no whole-app/physical-iPhone memory acceptance.",
                decision_scope="Arithmetic and evidence integrity only; root assesses observed speed/memory and actual integration need.",
                no_model_binary_hash_or_runtime_load=True)
    require(not a.output.exists(),"Preserve prior independent audit")
    save(a.output,result)
    print(json.dumps(dict(status=result["status"],counts=result["counts"],pairs=[p["ordinary_total_delta_percent"] for p in pairs],
                          drift=drift,pooled_ordinary_memory=result["pooled_ordinary_memory"],
                          pooled_memory_delta_percent=result["pooled_ordinary_memory_delta_percent"],
                          changed_output_ids=[x["input"]["id"] for x in changed],output=str(a.output)),ensure_ascii=False))

if __name__=="__main__":main()
