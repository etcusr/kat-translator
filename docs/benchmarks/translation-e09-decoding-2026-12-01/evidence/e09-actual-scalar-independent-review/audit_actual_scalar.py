#!/usr/bin/env python3
"""Independent stdlib raw arithmetic/provenance audit. Does not import/run runtime helpers."""
from collections import Counter, defaultdict
from pathlib import Path
import hashlib
import json
import math
import random
import time

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
STAGE = BASE / "e09-actual-scalar-r1"
OUT = BASE / "e09-actual-scalar-independent-review"
NAME = "e09-actual-scalar5-vs-ruen3"
checks = 0
evidence = {}
ledger = []

def need(value, message):
    global checks
    checks += 1
    if not value:
        raise AssertionError(message)

def blob(path):
    path = Path(path).resolve()
    need(path.stat().st_size <= 16 * 1024 * 1024, "Only small evidence/source inputs")
    data = path.read_bytes()
    record = dict(path=str(path), bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    evidence[str(path)] = record
    return data

def pin(path):
    blob(path)
    return evidence[str(Path(path).resolve())]

def read(path):
    return json.loads(blob(path))

def rows(path):
    return [json.loads(line) for line in blob(path).decode().splitlines() if line.strip()]

def checked(record):
    need(pin(record["path"]) == record, "Pinned evidence/source changed: " + record["path"])

def stats(values):
    values = sorted(values)
    need(bool(values) and all(math.isfinite(x) and x >= 0 for x in values), "Finite nonnegative values")
    n = len(values)
    return dict(n=n, sum=math.fsum(values), mean=math.fsum(values)/n,
                p50=values[math.ceil(.5*n)-1], p95=values[math.ceil(.95*n)-1],
                min=values[0], max=values[-1], p95_n_at_least_100=n >= 100,
                quantile_method="nearest rank; even-n p50 not averaged")

def pct(a, b):
    return 100 * (b/a - 1)

def comparison(left, right, key="request_seconds"):
    a, b = stats([x[key] for x in left]), stats([x[key] for x in right])
    need(a["n"] == b["n"], "Equal paired cohort sample count")
    return dict(baseline=a, candidate=b, delta_percent=pct(a["sum"], b["sum"]),
                p50_delta_percent=pct(a["p50"], b["p50"]),
                p95_delta_percent=pct(a["p95"], b["p95"]))

def emit(row, rid, role, phase, ordinal):
    ledger.append(dict(run=rid, role=role, phase=phase, request_ordinal=ordinal,
                       id=row["input"]["id"], input=row["input"], code=row["code"],
                       output=row["output"]))

def main():
    state = read(STAGE/"state.json")
    pins = read(STAGE/"pins.json")
    admission = read(STAGE/"admission.json")
    need(state["status"] == "completed" and state["measured"] == 700, "Completed source stage")
    need(state["hardware"] == dict(cpu="Apple M1 Max", memory_bytes=68719476736), "Required M1 Max64GiB")
    need(len(state["commands"]) == 2 and all(x["exit_code"] == 0 for x in state["commands"]), "Launcher/analysis exits")
    for record in [pins["prepared"], pins["functional"], pins["metrics"], *pins["helpers"]]:
        checked(record)
    checked(admission["schedule"]); checked(admission["corpus"])
    need(admission["prepared"] == pins["prepared"] and admission["functional_bridge"] == pins["functional"], "Admission identity")
    need(admission["profile_frozen"] is True and admission["adoption"] is False, "Fixed comparison only")
    prepared = read(pins["prepared"]["path"])
    need(prepared["schema"] == "kat.e09.scalar-bridge-prepared.v2", "Bridge v2")
    own_inputs = {Path(x["path"]).name:x for x in prepared["inputs"]}
    for record in own_inputs.values():
        checked(record)
    cases = read(own_inputs["cases.json"]["path"])["cases"]
    refs = read(own_inputs["references.json"]["path"])
    case_map = {x["id"]:x for x in cases}
    need(len(cases) == len(case_map) == 100, "100 unique corpus specifications")
    need(Counter(x["cohort"] for x in cases) == Counter({"known":29,"fresh-screen":8,"new-working":43,"heldout":20}), "Known/fresh cohort separation")
    need(all((x["source"],x["target"]) in {("en","ru"),("ru","en")} and not x.get("stress",False) for x in cases), "RUEN ordinary100 only")
    functional = read(pins["functional"]["path"])
    need(functional["status"] == "FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED" and functional["prepared"] == pins["prepared"], "Accepted exact functional input")
    functional_evidence = {}
    for role, summary_pin in zip(("baseline","candidate"),functional["variants"]):
        checked(summary_pin)
        summary = read(summary_pin["path"])
        checked(summary["raw"])
        raw = rows(summary["raw"]["path"])
        corpus = [x for x in raw if x.get("type") == "request" and x.get("category") == "confirmation"]
        need(summary["status"] == "passed" and summary["variant"] == role and len(corpus) == 100, "Functional100 profile")
        functional_evidence[role] = {x["id"]:x for x in corpus}
        need(set(functional_evidence[role]) == set(case_map), "Exact functional IDs")
        for cid, row in functional_evidence[role].items():
            need(row["input"] == case_map[cid] and row["response"]["code"] == 0, "Functional input identity")
            need(row["response"]["text"] == refs[role][cid]["output"] and row["count"] == refs[role][cid]["prompt_tokens"], "Functional reference text/count")
            need(row["generation"][0]["raw_generated_token_ids"] == refs[role][cid]["generated_token_ids"], "Separate functional tokenID proof")
    cfg = read(admission["schedule"]["path"])
    receipts = read(STAGE/(NAME+"-receipts/state.json"))
    need(receipts["status"] == "completed" and receipts["config_sha256"] == admission["schedule"]["sha256"], "Receipts bind exact schedule")
    need(pin(STAGE/(NAME+"-receipts/schedule.json"))["sha256"] == admission["schedule"]["sha256"], "Copied schedule unchanged")
    need(len(cfg["runs"]) == len(receipts["runs"]) == 7, "Exactly seven process blocks")
    need([x["variant"] for x in cfg["runs"]] == ["actual-scalar-"+x for x in ("baseline","candidate","candidate","baseline","baseline","candidate","baseline")], "Predeclared alternating schedule")
    need(admission["pairs"] == [[cfg["runs"][a]["id"],cfg["runs"][b]["id"]] for a,b in [(0,1),(3,2),(4,5)]], "Pairs fixed")
    need(admission["drift"] == [cfg["runs"][0]["id"],cfg["runs"][6]["id"]], "Control fixed")
    before = read(STAGE/"runtime-model-before/verified.json")
    after = read(STAGE/"runtime-model-after/verified.json")
    for phase, receipt in [("before",before),("after",after)]:
        need(receipt["status"] == "verified" and receipt["phase"] == phase and receipt["prepared"] == pins["prepared"], "Runtime/model pre/post receipt identity")
        runtime = receipt["runtime"]
        need(runtime["status"] == "verified" and runtime["receipt"] == prepared["runtime_receipt"] and runtime["observed"] == prepared["runtime_observed"], "Runtime receipt/version identity")
        need(runtime["files"] == 23303 and runtime["bytes"] == 818822520 and not runtime["probe_stderr"], "Runtime inventory count / clean importprobe")
        need(receipt["model_files"]["source_manifest"] == prepared["model_manifest"], "Model manifest binding")
        need(sorted(receipt["model_files"]["artifacts"],key=lambda x:x["path"]) == sorted(prepared["model_binding"]["files"],key=lambda x:x["path"]), "Actual bound18 model records preserved")
    need(before["model_files"] == after["model_files"], "Before/after exact model fingerprints")
    need(before["finished_unix"] <= receipts["runs"][0]["started"] and after["started_unix"] >= receipts["runs"][-1]["finished"], "Hash/import checks outside timed processes")
    need(after["finished_unix"] <= state["finished"], "After verification completed before final marker")
    measured, all_results, run_records, raw_pins = {}, {}, [], []
    actual_pids = []
    total_thermal_wait = 0
    thermal_values = []
    expected_workers = {"baseline":own_inputs["baseline_opus_gpu.py"],"candidate":own_inputs["candidate_scalar_ruen_opus_gpu.py"]}
    for index,(run,receipt) in enumerate(zip(cfg["runs"],receipts["runs"])):
        rid = run["id"]; role = run["variant"].removeprefix("actual-scalar-")
        need(receipt["id"] == rid and receipt["status"] == "completed" and receipt["exit_code"] == 0 and receipt["skipped_results"] == 0 and receipt["measured_results"] == 100, "Actual successful process exit")
        need(receipt["result"] == run["result"] and run["expected_ids"] == [x["id"] for x in cases] and run["expected_passes"] == 1, "Exact declared IDs/pass")
        if index:
            need(receipts["runs"][index-1]["finished"] <= receipt["started"], "Processes did not overlap")
        data = rows(run["result"]); raw_pin = pin(run["result"]); raw_pins.append(raw_pin)
        need(raw_pin["sha256"] == receipt["jsonl_sha256"], "Completed raw byte hash")
        need(len(data) == 207 and data[0]["type"] == "metadata" and data[-1]["type"] == "completed", "Complete raw row shape")
        meta, completed = data[0], data[-1]
        need(meta["actual_pid"] == receipt["pid"] and receipt["started"] <= meta["started"] <= completed["finished"] <= receipt["finished"], "Actual PID and chronological completion")
        actual_pids.append(meta["actual_pid"])
        need(meta["label"] == rid and meta["corpus_cases"] == 100 and meta["case_ids"] == [x["id"] for x in cases], "Metadata identity")
        need(meta["settings"]["beam"] == (5 if role=="baseline" else 3) and meta["settings"]["batch_size"] == 1 and meta["settings"]["residency"] == 2, "Exact sampler/batching/residency")
        gp = meta["generation_profile"]
        need(gp["actual_api"] == "Engine.run" and gp["scalar_ruen_beam"] == meta["settings"]["beam"] and gp["other_supported_scalar_beam"] == gp["ready_beam"] == gp["legacy_adapter_call_guard_beam"] == 5 and gp["ready_executed"] is False and gp["source_and_actual_kwargs_proof"] == pins["functional"], "Actual scalar profile scope")
        need(meta["artifacts"]["worker"] == expected_workers[role] and meta["artifacts"]["corpus"] == own_inputs["cases.json"], "Worker and corpus source pins")
        for artifact in meta["artifacts"].values():
            checked(artifact)
        argv = run["argv"]
        need(argv[:4] == [prepared["executable"],"-S","-B",str(BASE/"e09-scalar-bridge-prep/scalar_bench.py")], "Actual runner argv")
        for flag,value in [("--prepared",pins["prepared"]["path"]),("--functional",pins["functional"]["path"]),("--functional-sha256",pins["functional"]["sha256"]),("--variant",role),("--output",run["result"]),("--label",rid)]:
            need(argv[argv.index(flag)+1] == value, "Argument "+flag)
        need(run["environment"] == prepared["environment"], "Exact child runtime environment")
        seed = int(argv[argv.index("--order-seed")+1])
        need(seed == 6900 + [1,1,2,2,3,3,1][index] and meta["order_seed"] == seed, "Fixed order seed")
        ordinary = [x for x in data if x["type"]=="result"]
        phases = {phase:[x for x in ordinary if x["phase"]==phase] for phase in ("warmup","conditioning","measurement")}
        need([len(phases[x]) for x in ("warmup","conditioning","measurement")] == [2,100,100], "Warm/conditioning/measured counts")
        need([x.get("phase") for x in ordinary] == ["warmup"]*2+["conditioning"]*100+["measurement"]*100, "Phase order")
        for phase in ("conditioning","measurement"):
            expected = list(cases); random.Random(seed+(phase=="measurement")).shuffle(expected)
            need([x["input"] for x in phases[phase]] == expected, "Exact "+phase+" randomized inputs")
        need(meta["measured_orders"] == [dict(seed=seed+1,ids=[x["id"] for x in phases["measurement"]])], "Declared actual order")
        all_results[rid] = ordinary
        measured[rid] = phases["measurement"]
        for ordinal,row in enumerate(ordinary):
            need(row["code"] == 0 and isinstance(row["output"],str) and bool(row["output"]) and row["thermal_valid"] is True, "Successful thermal-valid response")
            need(row["include_in_performance"] == (row["phase"]=="measurement") and row["warmup"] == (row["phase"]!="measurement"), "Scope flags")
            need(row["first_token_seconds"] is None, "No first-token claim")
            need(len(row["groups"]) == len(row["segment_outputs"]) == 1, "Scalar group shape")
            seg = row["segment_outputs"][0]
            need(seg == dict(id=row["id"],code=0,output=row["output"]) and row["groups"][0]["outputs"] == [seg], "Full nested output parity")
            need(row["runtime_prepare"]["runtime_after"]["implementation"] == "production Engine.run" and row["runtime_prepare"]["runtime_after"]["effective_compute_type"]=="float16" and row["runtime_prepare"]["runtime_after"]["device"]=="mps", "Actual backend/profile runtime metadata")
            if row["phase"] != "warmup":
                cid=row["id"]
                need(row["output"] == refs[role][cid]["output"] == functional_evidence[role][cid]["response"]["text"] and row["exact_functional_profile_text"] is True, "Exact all corpus text vs functional and research")
                need(row["prompt_tokens"] == refs[role][cid]["prompt_tokens"], "Exact count")
                need(row["actual_loads"] == 0 and row["cache_hit"] is True and row["model_loaded"] is False, "No measured/conditioning cold load")
            for key in ("request_seconds","count_seconds","prepare_seconds","run_seconds","first_completed_batch_seconds"):
                need(math.isfinite(row[key]) and row[key]>=0, "Finite timing")
            need(row["first_completed_batch_seconds"] <= row["request_seconds"] and row["count_seconds"]+row["prepare_seconds"]+row["run_seconds"] <= row["request_seconds"], "Full request denominator")
            for key in ("memory_before","memory_after","memory_peak"):
                thermal_values.append(row[key]["thermal"])
                need(row[key]["thermal"]==0 and all(row[key][m]>=0 for m in ("footprint","resident","resident_process_peak","metal_allocated")), "Nominal sampled process memory")
            total_thermal_wait += row["thermal_wait_seconds"]
            emit(row,rid,role,row["phase"],ordinal)
        validations=[x for x in data if x["type"]=="validation"]
        need([x["name"] for x in validations] == ["cancel_before_prepare","recovery_after_cancel","unload_reload"] and all(x["passed"] is True and x["include_in_performance"] is False for x in validations), "All lifecycle validations")
        cancel,recovery,unload=validations
        need(cancel["code"]==2 and cancel["output"]=="" and cancel["runtime"]["actual_loads"]==0 and cancel["thermal_valid"] is True, "Empty cancellation before prepare")
        reference=phases["warmup"][0]
        need(recovery["code"]==0 and recovery["input"]==reference["input"] and recovery["output"]==reference["output"] and recovery["actual_loads"]==0, "Same-input recovery")
        need(unload["before"]["input"]==unload["after"]["input"]==reference["input"] and unload["before"]["output"]==unload["after"]["output"]==reference["output"] and unload["after"]["actual_loads"]==1 and not unload["info_unloaded"]["runtimes"]["pytorch"]["loaded"], "Exact logical unload/reload")
        for n,row in enumerate((cancel,recovery,unload["before"],unload["after"]),202):
            emit(row,rid,role,"lifecycle",n)
        need(completed["successful_measured_requests"]==completed["expected_measured_requests"]==100 and completed["skipped_measured_requests"]==0, "Completed counts")
        need(completed["metrics"]["thermal"]==0, "Final thermal")
        run_records.append(dict(id=rid,role=role,pid=receipt["pid"],seed=seed,raw=raw_pin,
            counts=dict(measured=100,conditioning=100,warmup=2,lifecycle_requests=4,validation_rows=3,completed_requests=206),
            request=stats([x["request_seconds"] for x in measured[rid]]),
            after_close_process_memory=completed["metrics"],loaded_before_close=completed["pool_info_before_close"],
            stderr=pin(STAGE/(NAME+"-receipts")/(rid+".stderr.log"))))
    need(len(set(actual_pids))==7, "Seven fresh distinct PIDs")
    need(len(ledger)==1442 and Counter(x["code"] for x in ledger)==Counter({0:1435,2:7}), "Complete output ledger and cancellation count")
    by_id={x["id"]:x for x in run_records}
    pairs=[]
    for left,right in admission["pairs"]:
        need([x["id"] for x in measured[left]]==[x["id"] for x in measured[right]], "Matched pair actual order")
        pairs.append(dict(baseline_run=left,candidate_run=right,**comparison(measured[left],measured[right])))
    drift = comparison(measured[admission["drift"][0]],measured[admission["drift"][1]])
    baseline_rows=[x for l,r in admission["pairs"] for x in measured[l]]
    candidate_rows=[x for l,r in admission["pairs"] for x in measured[r]]
    pooled=comparison(baseline_rows,candidate_rows)
    first_complete=comparison(baseline_rows,candidate_rows,"first_completed_batch_seconds")
    component_stats={key:comparison(baseline_rows,candidate_rows,key) for key in ("count_seconds","prepare_seconds","run_seconds")}
    stable = abs(drift["delta_percent"])<=5 and max(thermal_values)==0
    cohorts={}
    for cohort in ("known","fresh-screen","new-working","heldout"):
        ids={x["id"] for x in cases if x["cohort"]==cohort}
        cohorts[cohort]=dict(unique_inputs=len(ids),pooled=comparison([x for x in baseline_rows if x["id"] in ids],[x for x in candidate_rows if x["id"] in ids]),
            pairs=[comparison([x for x in measured[l] if x["id"] in ids],[x for x in measured[r] if x["id"] in ids]) for l,r in admission["pairs"]],
            drift=comparison([x for x in measured[admission["drift"][0]] if x["id"] in ids],[x for x in measured[admission["drift"][1]] if x["id"] in ids]))
    changed=sorted(cid for cid in case_map if refs["baseline"][cid]["output"]!=refs["candidate"][cid]["output"])
    need(len(changed)==23, "Same previously reviewed changed-output set")
    unstable=[]
    for role in ("baseline","candidate"):
        for cid in case_map:
            outputs={row["output"] for rid,rr in all_results.items() if by_id[rid]["role"]==role for row in rr if row["input"]["id"]==cid}
            if len(outputs)!=1:unstable.append(dict(role=role,id=cid,outputs=sorted(outputs)))
    need(not unstable, "No variant instability or additional conditioning/final-control outputs")
    memory={}
    for metric in ("footprint","resident","resident_process_peak","metal_allocated"):
        a=max(x["memory_peak"][metric] for x in baseline_rows)
        b=max(x["memory_peak"][metric] for x in candidate_rows)
        memory[metric]=dict(baseline_bytes=a,candidate_bytes=b,delta_bytes=b-a,delta_percent=pct(a,b),baseline_mib=a/2**20,candidate_mib=b/2**20,
            scope="maximum of sampled per-request peak over three paired measured blocks; resident_process_peak is lifetime high-water")
    generic=read(STAGE/(NAME+"-summary.json"))
    need(generic["status"]=="verified_completed_series" and len(generic["runs"])==7, "Existing summary complete")
    for a,b in zip(pairs,generic["pairs"]):
        need(abs(a["delta_percent"]-b["ordinary_full"]["delta_percent"])<1e-10,"Independent pair arithmetic agrees")
    need(abs(drift["delta_percent"]-generic["drift"]["ordinary_full"]["delta_percent"])<1e-10,"Independent drift arithmetic agrees")
    full_path=OUT/"full-responses.jsonl"
    with full_path.open("x") as f:
        for record in ledger:f.write(json.dumps(record,ensure_ascii=False,allow_nan=False)+"\n")
    full_pin=pin(full_path)
    result=dict(schema=1,status="RAW_INTEGRITY_SUPPORTED",created_unix=time.time(),stage=str(STAGE),independence="Separate stdlib recomputation of raw; reviewer also authored the adapter. Not independent authorship or a new linguistic quality review.",
        counts=dict(processes=7,measured=700,paired_per_variant=300,conditioning=700,warmups=14,lifecycle_requests=28,validation_rows=21,total_harness_requests=1442,code0=1435,expected_empty_cancellations=7,skipped=0,unique_corpus_inputs=100,unique_warmup_inputs=2),
        actual_pids=actual_pids,runs=run_records,pairs=pairs,drift=drift,pooled=pooled,first_completed_scalar=first_complete,components=component_stats,cohorts=cohorts,
        gates=dict(thermal_nominal=True,absolute_drift_at_most5percent=abs(drift["delta_percent"])<=5,precise_observed_speed_claim_allowed=stable,all_three_pair_deltas_at_most_minus10percent=all(x["delta_percent"]<=-10 for x in pairs),pooled_delta_at_most_minus10percent=pooled["delta_percent"]<=-10,product_adoption=False),
        thermal=dict(max_observed=0,invalid_rows=0,wait_seconds_all_result_rows=total_thermal_wait,wait_scope="before requests, excluded from request latency"),
        output_parity=dict(corpus_responses_compared_with_exact_functional_profile=1400,corpus_mismatches=0,new_unique_variant_outputs_outside_paired_blocks=0,within_variant_instability=unstable,baseline_candidate_changed_unique_inputs=changed,semantic_review="Already reviewed100; no new semantic scoring. Timing has no raw generated IDs; separate pinned functional bridge provides IDs/kwargs proof."),
        process_memory=memory,full_responses=full_pin,raw_sources=raw_pins,
        prepost_verification=dict(before=pin(STAGE/"runtime-model-before/verified.json"),after=pin(STAGE/"runtime-model-after/verified.json"),same_model_records=18,runtime_files=23303,runtime_bytes=818822520,recorded_runtime_versions=before["runtime"]["observed"],live_model_or_runtime_rehash_by_auditor=False),
        field_assertions=checks,evidence_inputs=list(evidence.values()),
        limits=["Full request includes count/prepare/actual Engine.run, not Swift segmentation/queue/wire, Voice ASR/TTS or audible latency.","First completed scalar is not first token; no streaming timing was measured.","Memory columns are non-additive separate Python process samples (100ms) and lifetime peak; no whole-app/Voice/device memory acceptance.","Logical unload/reload does not establish all process RAM returned; after-close values retained per block.","Original100 cases are reused; heldout20 are no longer prospective here. Subset p95 is preliminary when n<100.","Same texts do not imply corrected known translation errors; this audit adds no semantic quality decision.","All three pair<=-10 threshold reported literally; root must decide any about10-percent admission and actual-app gates.","No model/runtime imports, inference, builds, downloads, devices or completed-series edits by this audit."])
    path=OUT/"audit-r1.json"
    with path.open("x") as f:json.dump(result,f,ensure_ascii=False,indent=2,allow_nan=False);f.write("\n")
    print(json.dumps(dict(status=result["status"],audit=pin(path),pairs=[x["delta_percent"] for x in pairs],drift=drift["delta_percent"],pooled=pooled,first_completed_scalar=first_complete,process_memory=memory,checks=checks),ensure_ascii=False))

if __name__=="__main__":
    main()
