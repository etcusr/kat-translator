#!/usr/bin/env python3
"""Independent stdlib audit of completed E08 cache screen; no runtime imports."""
from pathlib import Path
import hashlib
import json
import math
import statistics
import time
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
SRC=BASE/"e08-cache-screen"
OUT=BASE/"e08-review"
sha=lambda p:hashlib.sha256(Path(p).read_bytes()).hexdigest()
digest=lambda x:hashlib.sha256(json.dumps(x,ensure_ascii=False,sort_keys=True,separators=(",",":")).encode()).hexdigest()
checks=[]
def check(value,name):
    if not value:raise AssertionError(name)
    checks.append(name)
def near(a,b,name):check(math.isclose(a,b,abs_tol=1e-10,rel_tol=1e-9),name)
rows=[json.loads(line) for line in (SRC/"results.jsonl").read_text().splitlines() if line.strip()]
summary=json.loads((SRC/"summary.json").read_text())
plan=json.loads((SRC/"predeclared-plan.json").read_text())
inputs=json.loads((SRC/"tokenized-inputs.json").read_text())
smoke=json.loads((BASE/"e08-cache-smoke/summary.json").read_text())
meta=next(r for r in rows if r["type"]=="metadata")
loaded=next(r for r in rows if r["type"]=="loaded")
check(rows[-1]["type"]=="completed" and not any(r["type"]=="failed" for r in rows),"completed_without_failure")
check(meta["helper"]["sha256"]==sha(ROOT/"scripts/research/mac-index-runtime/mlx_prefix_cache.py")==
      smoke["helper_sha256"]=="24ba94003ea0888058ee32c69c73560d9dcfabd3d7d7312c478bcb5920d83190","helper_smoke_current_pin")
check(smoke["status"]=="PASS" and smoke["requests"]==75,"completed_75_request_smoke")
check(digest(meta["identity"])==smoke["identity_sha256"],"model_runtime_identity_matches_smoke")
check(loaded["engine_policy_sha256"]==smoke["engine_policy_sha256"],"actual_policy_env_matches_smoke")
check(sha(SRC/"tokenized-inputs.json")==smoke["tokenized_input_sha256"],"tokenized_corpus_matches_smoke")
check(meta["worker_verification"]["module_origins"]["index_mlx"]["sha256"]==
      "df570e92c066b84de239e2079f28c56957195e1cbb610bc84b593b10c596fe3c","actual_accepted_worker")
measured=[r for r in rows if r["type"]=="result"]
conditioning=[r for r in rows if r["type"]=="conditioning"]
clears=[r for r in rows if r["type"]=="cache_clear"]
check((len(measured),len(conditioning),len(clears))==(28,28,7),"28_measured_28_conditioning_7_clears")
cases={s["id"]:s for s in inputs["cases"]}
known_ids=[x["id"] for x in plan["cases"]]
check(len(known_ids)==4 and len(cases)==8,"four_original_plus_four_state_fixtures")
blocks=["control-begin","pair1-prefix","pair2-prefix","pair2-control","pair3-control","pair3-prefix","control-end"]
check(list(dict.fromkeys(r["block"] for r in measured))==blocks,"alternating_seven_block_order")
check(all(x["held_array_bytes_after"]==0 for x in clears),"all_blocks_start_after_explicit_clear")
thermal=[]
cache_keys={}
outputs=[]
for i,row in enumerate(conditioning+measured):
    label=str(i)+":"+row["id"]
    check(row["code"]==0 and bool(row["output"]),"success:"+label)
    check(row["output"]==smoke["references"][row["id"]]["output"],"full_worker_text_matches_reference:"+label)
    near(row["total_seconds"],row["outer_call_wall_seconds"],"outer_clock:"+label)
    near(row["total_seconds"],row["count_seconds"]+row["run_seconds"],"clock_identity:"+label)
    near(row["total_seconds"]-row["inner_total_seconds"],row["outer_overhead_seconds"],"outer_overhead:"+label)
    check(row["outer_overhead_seconds"]>=0,"return_cleanup_not_subtracted:"+label)
    observations=[row["metrics_before"]["thermal"],row["metrics_after"]["thermal"]]
    thermal+=observations
    check(row["thermal_valid"]==all(x<2 for x in observations),"thermal_flag:"+label)
    if row["variant"]=="cache":
        spec=cases[row["id"]]
        ref=smoke["references"][row["id"]]
        check((row["raw_output"],row["output_token_ids"],row["emitted_token_ids"])==
              (ref["raw_output"],ref["output_token_ids"],ref["emitted_token_ids"]),"full_raw_and_token_ids:"+label)
        check(row["head_history_primed_observed"] and row["mtp_active_observed"],"actual_primed_mtp:"+label)
        check(row["cleanup"]=={"requests":0,"uids":0} and row["host_slot_empty"] and
              row["wrapper_restored"] and row["original_owner_restored"],"request_and_original_worker_state_clean:"+label)
        check(not row["diagnostic_fingerprints"] and not row["state_fingerprints"],"no_tensor_hash_in_timing:"+label)
        check(digest(row["cache_key_payload"])==row["cache_key"],"exact_key_digest:"+label)
        check(row["cache_key_payload"]["prefix_ids"]==spec["prefix_token_ids"],"effective_prefix_key:"+label)
        check(row["stored_entries"]<=4 and row["stored_bytes"]<=256*1024*1024,"bounded_storage:"+label)
        is_hit=row["type"]=="result"
        check(row["cache_hit"]==is_hit,"actual_hit_or_cold_miss:"+label)
        check(row["restored_prefix_tokens"]==(spec["prefix_tokens"] if is_hit else 0),"restored_token_proof:"+label)
        check(row["counters"]["prompt_tokens"]==spec["prompt_tokens"]-1-(spec["prefix_tokens"] if is_hit else 0),
              "actual_saved_prefill_tokens:"+label)
        cache_keys.setdefault(row["id"],set()).add(row["cache_key"])
    outputs.append({k:row[k] for k in ("type","block","variant","id","output")}|{
        k:row[k] for k in ("raw_output","output_token_ids","emitted_token_ids") if k in row})
check(all(len(v)==1 for v in cache_keys.values()),"one_stable_key_per_case")
check(len(set(next(iter(v)) for v in cache_keys.values()))==3,"three_actual_exact_prefix_keys")
begin={r["id"]:r for r in measured if r["block"]=="control-begin"}
end={r["id"]:r for r in measured if r["block"]=="control-end"}
begin_sum=sum(r["total_seconds"] for r in begin.values());end_sum=sum(r["total_seconds"] for r in end.values())
drift=(end_sum-begin_sum)/begin_sum
near(drift,summary["control_drift"],"global_drift_recomputed")
thermal_ok=all(t<2 for t in thermal)
pairs=[]
for pair in (1,2,3):
    a=[r for r in measured if r["pair"]==pair and r["variant"]=="shipping"]
    c=[r for r in measured if r["pair"]==pair and r["variant"]=="cache"]
    check(len(a)==len(c)==4 and [r["id"] for r in a]==[r["id"] for r in c],"pair_order:"+str(pair))
    av=sum(r["total_seconds"] for r in a);cv=sum(r["total_seconds"] for r in c)
    delta=(cv-av)/av
    near(delta,next(x for x in summary["pairs"] if x["pair"]==pair)["delta"],"pair_delta:"+str(pair))
    pairs.append(dict(pair=pair,shipping_seconds=av,warm_hit_seconds=cv,delta=delta))
per_case=[]
for key in known_ids:
    a=[r["total_seconds"] for r in measured if r["id"]==key and r["variant"]=="shipping" and r["pair"]!=0]
    c=[r["total_seconds"] for r in measured if r["id"]==key and r["variant"]=="cache"]
    b=[r["total_seconds"] for r in conditioning if r["id"]==key and r["variant"]=="cache"]
    check((len(a),len(b),len(c))==(3,3,3),"three_A_B_C_observations:"+key)
    am,bm,cm=map(statistics.median,(a,b,c))
    case_drift=(end[key]["total_seconds"]-begin[key]["total_seconds"])/begin[key]["total_seconds"]
    hits=math.ceil(max(0.,bm-am)/(am-cm)) if am>cm else None
    hit_fraction=max(0.,(bm-am)/(bm-cm)) if bm>cm else None
    saved=next(x for x in summary["per_case"] if x["id"]==key)
    for value,field in [(am,"shipping_median_seconds"),(bm,"cold_miss_median_seconds"),(cm,"warm_hit_median_seconds"),(case_drift,"control_drift")]:
        near(value,saved[field],"per_case_"+field+":"+key)
    check(hits==saved["additional_hits_to_amortize_cold"],"break_even_hits:"+key)
    per_case.append(dict(id=key,cache_key=next(iter(cache_keys[key])),shipping_median_seconds=am,
                         cold_miss_median_seconds=bm,warm_hit_median_seconds=cm,
                         cold_penalty_seconds=bm-am,cold_penalty_percent=100*(bm/am-1),
                         warm_delta_percent=100*(cm/am-1),control_drift_percent=100*case_drift,
                         estimated_additional_hits_to_amortize_cold=hits,
                         estimated_total_uses_to_amortize_cold=None if hits is None else hits+1,
                         estimated_minimum_hit_fraction=hit_fraction,
                         exact_case_claim_allowed=abs(drift)<=.05 and abs(case_drift)<=.05 and thermal_ok,
                         median_estimates_are_not_guaranteed_per_request=True))
def pooled(variant):
    values=[r["total_seconds"] for r in measured if r["variant"]==variant and r["pair"]!=0]
    ordered=sorted(values)
    subset=[r for r in measured if r["variant"]==variant and r["pair"]!=0]
    memory={name:max(r[side][name] for r in subset for side in ("metrics_before","metrics_after"))
            for name in ("footprint","resident","resident_process_peak","metal_allocated")}
    return dict(n=len(values),sum_seconds=sum(values),p50_seconds=statistics.median(values),
                preliminary_p95_nearest_rank_seconds=ordered[math.ceil(.95*len(values))-1],
                boundary_memory_maxima=memory)
report=dict(schema="kat-e08-cache-independent-screen-v1",status="PASS",generated=time.time(),
            auditor_sha256=sha(__file__),checks=checks,
            counts=dict(measured=28,conditioning=28,completed=56,paired_requests_per_variant=12,final_control=4,
                        actual_measured_warm_hits=12,actual_timed_cold_misses=12,unique_measured_inputs=4,unique_exact_keys=3),
            aggregate_control_drift_percent=100*drift,thermal_values=sorted(set(thermal)),pairs=pairs,per_case=per_case,
            precise_overall_speed_claim_allowed=abs(drift)<=.05 and thermal_ok,
            pooled=dict(shipping=pooled("shipping"),warm_hit=pooled("cache")),
            held_candidate_array_bytes=sorted({r["stored_bytes"] for r in measured if r["variant"]=="cache"}),
            held_candidate_entry_counts=sorted({r["stored_entries"] for r in measured if r["variant"]=="cache"}),
            cache_clear_observations=clears,full_outputs=outputs,
            post_engine_close_metrics=rows[-1]["metrics"],
            sources=[dict(path=str(SRC/name),bytes=(SRC/name).stat().st_size,sha256=sha(SRC/name))
                     for name in ("results.jsonl","summary.json","predeclared-plan.json","tokenized-inputs.json")],
            limitations=[
                "Independent arithmetic recomputation; author also wrote the prototype. Quality review is not blinded.",
                "A is the accepted worker, B real cold misses, C actual warm coupled-state hits; speed uses full outer completion wall.",
                "Twelve paired observations per variant are a small screen; p95 is preliminary and not an acceptance gate.",
                "Cold penalty/break-even use medians of this fixed schedule; actual glossary-key hit rate is not established.",
                "Memory values are request-boundary snapshots in a resident-model harness, not sampled peaks or whole-app/Voice/device RAM.",
                "Cache arrays, process footprint/RSS, lifetime RSS peak and Metal allocation are separate, non-additive counters.",
                "A cache/product policy is not accepted by this integrity audit; root assesses significance, noise and subsequent confirmation.",
            ],no_runtime_model_or_large_weight_hash=True)
with (OUT/"cache-screen-independent.json").open("x") as stream:
    json.dump(report,stream,ensure_ascii=False,indent=2);stream.write("\n")
print(json.dumps(dict(status=report["status"],checks=len(checks),counts=report["counts"],
                     drift_percent=100*drift,pairs=pairs,per_case=per_case,
                     held_bytes=report["held_candidate_array_bytes"],
                     memory=report["pooled"]),ensure_ascii=False,indent=2))
