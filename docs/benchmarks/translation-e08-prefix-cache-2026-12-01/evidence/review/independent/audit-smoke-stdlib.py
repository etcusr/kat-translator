from pathlib import Path
import collections, hashlib, json, math, re
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
SRC=BASE/"e08-cache-smoke"
OUT=BASE/"e08-independent-review"
def digest(x):
    return hashlib.sha256(json.dumps(x,ensure_ascii=False,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def pin(p):
    b=p.read_bytes()
    return {"path":str(p.relative_to(ROOT)),"bytes":len(b),"sha256":hashlib.sha256(b).hexdigest()}
rows=[json.loads(l) for l in (SRC/"results.jsonl").open()]
summary=json.loads((SRC/"summary.json").read_text())
inputs=json.loads((SRC/"tokenized-inputs.json").read_text())
specs={s["id"]:s for s in inputs["cases"]}
requests=[r for r in rows if "code" in r]
checks=collections.Counter()
failures=[]
def check(ok,category,detail):
    checks[category]+=1
    if not ok: failures.append({"category":category,"detail":detail})
check(len(requests)==75,"coverage","Expected75 requests")
check(collections.Counter(r["code"] for r in requests)=={0:67,2:6,1:2},"coverage","Unexpected request result counts")
check(summary["requests"]==75 and summary["status"]=="PASS","coverage","Summary")
check(rows[-1]["type"]=="completed" and not any(r["type"]=="failed" for r in rows),"coverage","Completion")
check(summary["helper_sha256"]==rows[0]["helper"]["sha256"]=="24ba94003ea0888058ee32c69c73560d9dcfabd3d7d7312c478bcb5920d83190","provenance","Final helper")
check(summary["identity_sha256"]==digest(rows[0]["identity"]),"provenance","Identity")
check(summary["tokenized_input_sha256"]==pin(SRC/"tokenized-inputs.json")["sha256"],"provenance","Tokenized receipt")
check(summary["engine_policy_sha256"]==rows[1]["engine_policy_sha256"],"provenance","Policy")
check(rows[0]["runtime_verification"]["verified"] and rows[0]["runtime_verification"]["file_count"]==6574,"provenance","Recorded full runtime verification")
check(rows[0]["identity"]["versions"]=={"mlx":"0.32.5","mlx-metal":"0.32.5"},"provenance","MLX pair")
check(len(specs)==8 and len({s["text"] for s in specs.values()})==7,"coverage","Unique text/spec counts")
refs={}
for sid,spec in specs.items():
    for kind in ("shipping_anchor","full_token_control","cold","warm"):
        check(sum(r["type"]==kind and r["id"]==sid for r in requests)==1,"coverage",sid+"/"+kind)
    f=next(r for r in requests if r["type"]=="full_token_control" and r["id"]==sid)
    refs[sid]={k:f[k] for k in ("output","raw_output","output_token_ids","emitted_token_ids")}
    check(summary["references"][sid]==refs[sid],"parity",sid+" summary reference")
    check(digest(spec["full_token_ids"])==spec["full_token_sha256"],"inputs",sid+" token hash")
    check(spec["full_token_ids"][:spec["prefix_tokens"]]==spec["prefix_token_ids"],"inputs",sid+" exact prefix")
    check(spec["prompt_tokens"]==len(spec["full_token_ids"]),"inputs",sid+" N")
success=[r for r in requests if r["code"]==0]
full_ids=[]
for r in success:
    sid=r["id"];ref=refs[sid]
    check(r["output"]==ref["output"],"parity",r["type"]+"/"+sid+" output")
    check(bool(r["output"]) and "\ufffd" not in r["output"],"parity",sid+" complete UTF8")
    check(r["prompt_tokens"]==specs[sid]["prompt_tokens"],"inputs",sid+" original full budget")
    check(r["output_sha256"]==hashlib.sha256(r["output"].encode()).hexdigest(),"hashes",sid+" output SHA")
    if "output_token_ids" in r:
        full_ids.append(r)
        check(all(r[k]==ref[k] for k in ("raw_output","output_token_ids","emitted_token_ids")),"parity",r["type"]+"/"+sid+" full raw/IDs")
        check(r["emitted_token_ids"][-1] in inputs["eos_token_ids"] and
              [t for t in r["emitted_token_ids"] if t not in inputs["eos_token_ids"]]==r["output_token_ids"],"parity",sid+" EOS sequence")
        check(r["finish_reason"]=="stop","parity",sid+" natural stop")
    if "raw_output_sha256" in r:
        check(r["raw_output_sha256"]==hashlib.sha256(r["raw_output"].encode()).hexdigest(),"hashes",sid+" raw SHA")
prototype=[r for r in requests if "state_proof" in r]
fp_records=0;array_occurrences=0;pair_counts=collections.Counter()
def arrays(v):
    if isinstance(v,dict):
        if v.get("array") is True:yield v
        else:
            for x in v.values():yield from arrays(x)
    elif isinstance(v,list):
        for x in v:yield from arrays(x)
def validate_tree(tree,C,label):
    backbone=tree["backbone"]["values"]
    check(len(backbone)==32,"state",label+" 32 layers")
    kinds=collections.Counter(x["cache_type"] for x in backbone)
    check(kinds=={"ArraysCache":24,"KVCache":8},"state",label+" hybrid layers")
    for x in backbone:
        a=x["attributes"]
        if x["cache_type"]=="KVCache":
            check(a["offset"]==C and a["keys"]["shape"]==[1,4,C,256] and a["values"]["shape"]==[1,4,C,256],"state",label+" attention frontier")
        else:
            c=a["cache"]["values"]
            check(a["left_padding"] is None and a["lengths"] is None and len(c)==2 and
                  c[0]["shape"]==[1,3,8192] and c[0]["dtype"]=="mlx.core.bfloat16" and
                  c[1]["shape"]==[1,32,128,128] and c[1]["dtype"]=="mlx.core.float32","state",label+" full conv/SSM")
    head=tree["head"]
    check(head["boundary_tokens"]==C and head["pending_hidden"]["shape"]==[1,1,4096],"state",label+" pending")
    for h in head["mtp_cache"]["values"]:
        check(h["cache_type"]=="KVCache" and h["attributes"]["offset"]==C-1,"state",label+" MTP head frontier")
entry_fingerprints={}
for i,r in enumerate(prototype):
    label=str(i)+"/"+r["type"]+"/"+r["id"];C=r["prefix_tokens"];f=r["state_fingerprints"]
    check(r["diagnostic_fingerprints"] and r["immutable_snapshot_verified"] and bool(f),"state",label+" evidence present")
    for name,value in f.items():
        fp_records+=1
        check(value["sha256"]==digest(value["structure"]),"fingerprints",label+"/"+name+" structure digest")
        for a in arrays(value["structure"]):
            array_occurrences+=1
            width={"mlx.core.bfloat16":2,"mlx.core.float32":4}.get(a["dtype"])
            check(width is not None and a["bytes"]==math.prod(a["shape"])*width and
                  re.fullmatch("[0-9a-f]{64}",a["sha256"]) is not None,"fingerprints",label+"/"+name+" typed array")
    pairs=[("backbone_stored","backbone_restored"),("head_stored","head_restored"),
           ("cold_snapshot_before","cold_snapshot_after"),("warm_entry_before","warm_entry_after")]
    for left,right in pairs:
        if left in f or right in f:
            pair_counts[left+"/"+right]+=1
            check(left in f and right in f and f[left]==f[right],"fingerprints",label+"/"+left+" immutable equality")
    key="warm_entry_before" if r["cache_hit"] else "cold_snapshot_before"
    tree=f[key]["structure"];validate_tree(tree,C,label)
    entry_fingerprints.setdefault(r["id"],[]).append(f[key]["sha256"])
    proof=r["state_proof"]
    check(proof["expected_offset"]==C and proof["head_offset"]==C-1 and
          proof["pending_hidden_shape"]==[1,1,4096] and proof["backbone"]["attention_offset"]==C,"state",label+" recorded frontier")
    check(r["cleanup"]=={"requests":0,"uids":0} and r["host_slot_empty"] and
          r["wrapper_restored"] and r["original_owner_restored"],"cleanup",label)
    check(digest(r["cache_key_payload"])==r["cache_key"],"key",label+" digest")
    payload=r["cache_key_payload"];s=specs[r["id"]]
    check(payload["prefix_ids"]==s["prefix_token_ids"] and payload["target"]==s["target"] and
          payload["declared_glossary"]==s["glossary"] and payload["effective_prefix"]==s["effective_prefix"],"key",label+" exact inputs")
    if r["code"]==0:
        check(r["mtp_active_observed"] and r["head_history_primed_observed"],"state",label+" actual primed activation")
        expected=r["prompt_tokens"]-1-(C if r["cache_hit"] else 0)
        check(r["counters"]["prompt_tokens"]==expected,"state",label+" actual saved token count")
    if r["cache_hit"]:
        check(r["restored_prefix_tokens"]==C and proof["sidecar_restore_calls"]==1,"state",label+" actual restoration")
    else:
        check(proof["sidecar_store_calls"]==1,"state",label+" exact first publish")
# Replay every retained event snapshot independently (hits need not be logged to prove entry counts/bytes).
for r in [x for x in rows if "cache_events" in x]:
    live={}
    for ev in r["cache_events"]:
        kind=ev["kind"]
        if kind=="clear":
            check(ev["entries"]==len(live) and ev["bytes"]==sum(live.values()),"store",r["type"]+" clear snapshot")
            live.clear()
        elif kind=="commit":
            live[ev["key"]]=ev["bytes"]
            check(ev["total_bytes"]==sum(live.values()),"store",r["type"]+" commit bytes")
        elif kind in ("evict","reject"):
            check(ev["key"] in live,"store",r["type"]+" "+kind+" known key")
            if kind=="evict":check(live.get(ev["key"])==ev["bytes"],"store",r["type"]+" eviction bytes")
            live.pop(ev["key"],None)
        else:check(False,"store","Unknown event "+kind)
        check(len(live)<=4 and sum(live.values())<=256*1024*1024,"store",r["type"]+" bounds")
    if "cache_counters" in r:
        c=r["cache_counters"]
        check(c["entries"]==len(live) and c["held_array_bytes"]==sum(live.values()),"store",r["type"]+" final recorded counts")
        check(c["evictions"]==sum(e["kind"]=="evict" for e in r["cache_events"]),"store",r["type"]+" eviction counter")
    if "stored_entries" in r:check(r["stored_entries"]==len(live) and r["stored_bytes"]==sum(live.values()),"store",r["type"]+" returned bounds")
fills=[r for r in requests if r["type"]=="lru_fill"]
touch=next(r for r in requests if r["type"]=="lru_touch")
fifth=next(r for r in requests if r["type"]=="lru_fifth_key")
evicted=next(r for r in requests if r["type"]=="lru_evicted_recovery")
delta=fifth["cache_events"][len(touch["cache_events"]):]
check(len({r["cache_key"] for r in fills+[fifth]})==5,"LRU","Five exact keys")
check(touch["cache_key"]==fills[0]["cache_key"] and touch["cache_hit"],"LRU","Touch first key")
check([e["key"] for e in delta if e["kind"]=="evict"]==[fills[1]["cache_key"]],"LRU","Fifth evicts second, not touched first")
check(fifth["cache_counters"]["evictions"]==touch["cache_counters"]["evictions"]+1,"LRU","Exactly one new eviction")
check(not evicted["cache_hit"] and evicted["cache_key"]==fills[1]["cache_key"],"LRU","Evicted key fresh recovery")
# Cancellation/limit outputs and no commit during aborted request.
for i,r in enumerate(requests):
    if r["code"] not in (1,2):continue
    check(r["output"]=="" and r.get("raw_output","")=="" and not r.get("output_token_ids") and not r.get("emitted_token_ids"),"cancel_limits",r["type"]+" public empty")
    prior=requests[i-1]["cache_events"] if i else []
    delta=r["cache_events"][len(prior):]
    check(not any(e["kind"]=="commit" for e in delta),"cancel_limits",r["type"]+" no abort publication")
    if r["type"]=="cold_pending_cancel":check(r["stored_entries"]==0 and r["stored_bytes"]==0,"cancel_limits","Cold pending discarded")
    if "observed_output_token_ids_before_non_success" in r:
        ids=r["observed_output_token_ids_before_non_success"]
        ref=refs[r["id"]]
        check(ids==ref["output_token_ids"][:len(ids)],"cancel_limits",r["type"]+" observed partial prefix")
        check(ref["raw_output"].startswith(r["observed_raw_output_before_non_success"]),"cancel_limits",r["type"]+" raw partial prefix")
    if r["code"]==2:
        if r["phase"]=="pre":check(not r["cache_lookup_performed"],"cancel_limits","Precancel before lookup")
        else:check(bool(r["cancellation_phase"]),"cancel_limits","Observed phase")
        following=requests[i+1:i+3]
        kind="cold_cancel_recovery" if r["type"]=="cold_pending_cancel" else "cancel_recovery"
        check([x["type"] for x in following]==[kind,kind] and
              [x["id"] for x in following]==["cache-new-en-ru-other-source","prefix-new-en-ru-short"] and
              all(x["code"]==0 for x in following),"recovery",r["type"]+"/"+r["phase"]+" different then same input")
        if r["phase"]=="postdecode":
            check(r["finish_reason"]=="stop" and r["observed_emitted_token_ids_before_non_success"]==refs[r["id"]]["emitted_token_ids"],"cancel_limits","Cancel after natural EOS before commit")
outlimit=next(r for r in requests if r["type"]=="output_limit")
inlimit=next(r for r in requests if r["type"]=="input_limit")
check(outlimit["finish_reason"]=="length" and len(outlimit["observed_output_token_ids_before_non_success"])==4,"cancel_limits","Four-token output guard")
check(inlimit["prompt_tokens"]==1981 and inlimit["prompt_tokens"]>1536 and not inlimit["cache_lookup_performed"],"cancel_limits","Input admission guard")
for kind in ("stale_head_fallback","stale_backbone_fallback","mismatch_key_fallback","short_head_offset_fallback"):
    r=next(r for r in requests if r["type"]==kind)
    check(r["code"]==0 and not r["cache_hit"] and bool(r["cache_miss_reason"]),"stale",kind+" uncached fallback")
unload=next(r for r in rows if r["type"]=="unloaded")
reload_miss=next(r for r in requests if r["type"]=="reload_miss")
reload_hit=next(r for r in requests if r["type"]=="reload_hit")
old=next(r for r in reversed(requests) if r["type"]=="short_head_offset_fallback")
check(unload["cache_entries"]==0 and unload["cache_events"][-1]["kind"]=="clear","cleanup","Explicit unload")
check(not reload_miss["cache_hit"] and reload_hit["cache_hit"],"cleanup","Reload miss then hit")
check(old["cache_key_payload"]["identity"]["engine_epoch"]!=reload_miss["cache_key_payload"]["identity"]["engine_epoch"],"cleanup","New Engine epoch")
summary_difference=[k for k in set(summary)|set(rows[-1]["summary"]) if summary.get(k)!=rows[-1]["summary"].get(k)]
check(summary_difference==["cache_events"] and rows[-1]["summary"]["cache_events"]==summary["cache_events"]+[{"kind":"clear","reason":"final close","entries":1,"bytes":53256192}],"summary","Only expected later final-clear append")
check(all(r["thermal_valid"] and r["metrics_before"]["thermal"]==0 and r["metrics_after"]["thermal"]==0 for r in requests),"thermal","Nominal all request boundaries")
d={"schema":1,"status":"PASS" if not failures else "FAIL","scope":"Independent stdlib audit of completed functional-smoke artifacts; no model/MLX execution","inputs":[pin(SRC/n) for n in ("results.jsonl","summary.json","tokenized-inputs.json","predeclared-plan.json")],"checks":dict(checks),"checks_total":sum(checks.values()),"failures":failures,"counts":{"requests":75,"complete":len(success),"expected_cancelled":6,"expected_limits":2,"exact_text_comparisons":len(success),"exact_full_raw_output_and_emitted_id_comparisons":len(full_ids),"shipping_text_only_anchors":8,"prototype_success_with_primed_head":51,"prototype_requests_with_full_state_and_cleanup_evidence":len(prototype),"actual_restore_hits_including_cancelled":sum(r.get("cache_hit",False) for r in requests),"fingerprint_records_checked":fp_records,"typed_array_fingerprint_occurrences":array_occurrences,"fingerprint_equal_pairs":dict(pair_counts),"case_specifications":8,"profile_cases":4,"new_state_scenarios":4,"unique_source_texts":7,"new_unique_source_texts":3},"cache":{"maximum_entries":max(r["cache_counters"]["entries"] for r in requests),"maximum_recorded_held_array_bytes":max(r["cache_counters"]["held_array_bytes"] for r in requests),"byte_bound":256*1024*1024,"fifth_key_new_evictions":1,"fifth_key_victim_case":fills[1]["id"],"normal_snapshot_bytes":53256192,"recorded_frontier_prefix_lengths":sorted({r["prefix_tokens"] for r in prototype}),"layers":{"attention":8,"GDN_conv_SSM_pairs":24},"pending_shape":[1,1,4096]},"cancel":{"phases":dict(collections.Counter(r.get("cancellation_phase") for r in requests if r["code"]==2)),"different_then_same_recoveries":12,"decode_observed_partial":"П","output_limit_observed_partial":"Пожалуйста","input_limit_tokens":1981,"input_limit":1536,"output_guard_tokens":4},"memory":{"loaded":rows[1]["metrics"],"after_explicit_unload":unload["metrics"],"after_final_close":rows[-1]["metrics"],"scope":"Request-boundary process/device observations; held cache bytes are not process memory. RSS/footprint remain high after close despite metal_allocated=1703936; no claim that all RAM was returned, reason not measured."},"nonblocking_evidence_note":{"summary_vs_completed_difference":summary_difference,"explanation":"summary.json is written before final close. completed.summary references the same mutable cache_events list and includes the subsequent final-clear event. Other summary fields match. Keep both raw snapshots; this does not change request/state/parity results."},"limits":["GPU array bytes were hashed by the running harness; this independent offline audit recomputes structure hashes and compares every persisted typed fingerprint, not original GPU buffers.","Functional diagnostic fingerprints materially affect latency; no speed estimate is derived from these75requests.","Injected cancellation at observed scheduler boundaries; no interruption inside a Metal kernel or application/UI callback acceptance.","Four-token output guard and1981-token input rejection do not test physical context exhaustion.","No app/device/memory-pressure/p95/production adoption claim. Larger known/fresh confirmation remains independent."]}
q=OUT/"smoke-audit-computed.json"
with q.open("x") as f:json.dump(d,f,ensure_ascii=False,indent=2);f.write("\n")
print(json.dumps({"status":d["status"],"checks":d["checks_total"],"failures":failures,"counts":d["counts"],"cache":d["cache"],"output_sha256":pin(q)["sha256"]},ensure_ascii=False))
