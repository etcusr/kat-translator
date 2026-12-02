#!/usr/bin/env python3
"""Read completed E09 files with stdlib only. No runtime/model imports or live weight hashing.
No semantic assessment, profile promotion, heldout scheduling, or raw-result writes.
"""
import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path
import statistics
import time

STRESS = "mtp-synthetic_long_ru"
LIMIT = 32 * 1024 * 1024
MEMORY = ("footprint", "resident", "resident_process_peak", "metal_allocated")
PAIRS = ((0, 1), (3, 2), (4, 5))
CHECKS = 0
READS = {}


def need(condition, label):
    global CHECKS
    CHECKS += 1
    if not condition:
        raise ValueError(label)


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def read(path):
    path = Path(path).resolve()
    if path not in READS:
        need(path.is_file() and path.stat().st_size <= LIMIT, "missing or excessive evidence file: " + str(path))
        raw = path.read_bytes()
        READS[path] = raw
    return READS[path]


def no_constant(value):
    raise ValueError("Nonfinite JSON: " + value)


def decode(raw):
    return json.loads(raw, parse_constant=no_constant)


def load(path):
    return decode(read(path))


def pin(record):
    path = Path(record["path"]).resolve()
    raw = read(path)
    need(len(raw) == record["bytes"] and digest(raw) == record["sha256"],
         "bounded artifact SHA/size: " + str(path))
    return raw


def metric(value, label):
    need(type(value) in (int, float) and math.isfinite(value) and value >= 0, label)
    return value


def close(actual, expected, label):
    need(type(actual) in (int, float) and math.isclose(actual, expected, rel_tol=1e-10, abs_tol=1e-9), label)


def stats(values):
    values = sorted(values)
    n = len(values)
    return dict(n=n, sum=math.fsum(values) if n else None,
                mean=statistics.fmean(values) if n else None,
                p50=values[math.ceil(n * .5)-1] if n else None,
                p95=values[math.ceil(n * .95)-1] if n else None,
                min=values[0] if n else None, max=values[-1] if n else None,
                quantiles="nearest rank; p50 not averaged; p95 descriptive",
                p95_sample_count_at_least_100=n >= 100)


def text_sha(row):
    return digest(row["output"].encode("utf-8"))


def finite_memory(row, label):
    need(row.get("thermal_valid") is True and row.get("memory_samples", 0) >= 2, label + ": sampler")
    for field in ("memory_before", "memory_after", "memory_peak"):
        memory = row[field]
        for name in MEMORY + ("thermal",):
            metric(memory[name], label + ":" + field + ":" + name)
        need(memory["thermal"] < 2, label + ": serious/critical thermal")
    for name in MEMORY + ("thermal",):
        need(row["memory_peak"][name] >= max(row["memory_before"][name], row["memory_after"][name]),
             label + ": peak smaller than endpoint")
    metric(row["thermal_wait_seconds"], label + ": thermal wait")


def success(row, label, sampled=True):
    need(row.get("code") == 0 and type(row.get("code")) is int
         and isinstance(row.get("output"), str) and bool(row["output"].strip()), label + ": complete output")
    if sampled:
        finite_memory(row, label)
    elapsed = metric(row["request_seconds"], label + ": request wall")
    count = metric(row["count_seconds"], label + ": count")
    prepare = metric(row["prepare_seconds"], label + ": prepare")
    run = metric(row["run_seconds"], label + ": run")
    need(count + prepare + run <= elapsed + 1e-6, label + ": component containment")
    first = metric(row["first_completed_batch_seconds"], label + ": first complete batch")
    need(first <= elapsed + 1e-6 and row.get("first_token_seconds") is None, label + ": latency meaning")
    segments = row["segment_outputs"]
    need(isinstance(segments, list) and bool(segments), label + ": segments")
    need("\n".join(x["output"] for x in segments) == row["output"], label + ": full output assembly")
    need([x for group in row["groups"] for x in group["outputs"]] == segments, label + ": group order")
    for group in row["groups"]:
        need(group["code"] == 0 and group["ids"] == [x["id"] for x in group["outputs"]], label + ": group result")
        metric(group["seconds"], label + ": group seconds")
    for segment in segments:
        need(segment["code"] == 0 and bool(segment["output"]) and segment.get("eos_observed") is True,
             label + ": successful EOS segment")
        ids = segment["generated_token_ids"]
        need(isinstance(ids, list) and 1 < len(ids) < 513
             and all(type(x) is int and x >= 0 for x in ids), label + ": retained generated token IDs")
    need(sum(row["per_item_prompt_tokens"]) == row["prompt_tokens"]
         and all(type(x) is int and 0 < x <= 480 for x in row["per_item_prompt_tokens"]), label + ": input tokens")
    need(row["runtime_prepare"]["runtime_after"]["device"] == "mps"
         and row["runtime_prepare"]["runtime_after"]["effective_compute_type"] == "float16", label + ": actual route")
    return dict(output_sha256=text_sha(row),
                segment_ids_sha256=digest(json.dumps([x["generated_token_ids"] for x in segments],
                    separators=(",", ":")).encode()),
                utf8_bytes=len(row["output"].encode("utf-8")),
                generated_tokens_including_decoder_start=sum(len(x["generated_token_ids"]) for x in segments))


def argv_options(argv):
    out = {}
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg.startswith("--"):
            need(arg not in out, "duplicate argv flag " + arg)
            if i + 1 < len(argv) and not argv[i + 1].startswith("--"):
                out[arg] = argv[i + 1]
                i += 1
            else:
                out[arg] = True
        i += 1
    return out


def latency(rows, ids):
    return stats([row["request_seconds"] for row in rows if row["id"] in ids])


def memory(rows):
    return {key: max(row["memory_peak"][key] for row in rows) for key in MEMORY}


def compare(left, right, ids):
    before = math.fsum(left[k]["request_seconds"] for k in sorted(ids))
    after = math.fsum(right[k]["request_seconds"] for k in sorted(ids))
    equal = [k for k in sorted(ids) if left[k]["output"].encode("utf-8") == right[k]["output"].encode("utf-8")]
    changed = [k for k in sorted(ids) if k not in equal]
    return dict(n=len(ids), baseline_seconds=before, candidate_seconds=after,
                delta_percent=100 * (after / before - 1), equal_ids=equal, changed_ids=changed)


def audit(stage):
    state = load(stage / "state.json")
    need(state["stage"] == "E09" and state["status"] == "completed", "E09 not fully completed")
    need(all(x.get("exit_code") == 0 for x in state["commands"]), "stage command failure")
    need(state["hardware"]["cpu"] == "Apple M1 Max" and state["hardware"]["memory_bytes"] == 64 * 1024**3,
         "unexpected declared hardware")
    plan = load(stage / "predeclared-plan.json")
    need(plan["factor"] == "beam size only" and plan["baseline_beam"] == 5, "single beam factor")
    need(plan["device"] == "mps" and plan["compute"] == "float16" and plan["residency"] == 2,
         "auditor scope requires selected PyTorch MPS route")
    need(plan["batch"] == 1 and plan["token_budget"] == 960 and plan["max_input_per_item"] == 480
         and plan["max_output_per_item"] == 512 and plan["sampling"] is False, "fixed generation controls")
    corpus = decode(pin(plan["corpus"]))
    cases = {item["id"]: item for item in corpus["cases"]}
    need(len(cases) == len(corpus["cases"]) == {"screen": 38, "working": 80, "confirmation": 100}[plan["phase"]],
         "unique declared corpus count")
    need(corpus["phase"] == plan["phase"], "corpus phase")
    cohorts = {}
    for case, item in cases.items():
        cohorts.setdefault(item["cohort"], []).append(case)
    if plan["phase"] != "confirmation":
        need("heldout" not in cohorts, "heldout exposed before confirmation")
    if plan["phase"] == "screen":
        need({k: len(v) for k,v in cohorts.items()} == {"known": 29, "fresh": 8, "known-repetitive-stress": 1},
             "screen known/fresh/stress membership")
        need(cohorts["known-repetitive-stress"] == [STRESS], "stress identity")
    pin(plan["bottleneck"]["evidence"])
    need(isinstance(plan["bottleneck"]["reason"], str) and bool(plan["bottleneck"]["reason"].strip()), "bottleneck reason")
    before = load(stage / "source-pins-before.json")
    after = load(stage / "source-pins-after.json")
    need(before == after, "before/after source pins")
    source_hashes = {x["path"]: x["sha256"] for x in before}
    for artifact in plan["artifacts"] + [plan["runtime"]]:
        need(source_hashes.get(artifact["path"]) == artifact["sha256"], "plan/runtime source bound to phase")
    runtime = decode(pin(plan["runtime_input_receipt"]))
    need(runtime["schema"] == 1 and runtime["frozen"] is True and runtime["source_pins"] == before,
         "runtime freeze source identity")
    need(runtime["hardware"] == state["hardware"], "runtime freeze hardware")
    inventory = runtime["inventory"]
    files = [x for x in inventory["files"] if x["kind"] == "file"]
    need(len({(x["root"],x["path"]) for x in inventory["files"]}) == len(inventory["files"]), "runtime inventory uniqueness")
    need(len(files) == inventory["file_count"] and sum(x["bytes"] for x in files) == inventory["bytes"],
         "runtime inventory counts")
    version = runtime["version_probe"]["observed"]
    need(version["machine"] == "arm64" and version["mps_built"] is True and version["mps_available"] is True,
         "recorded actual Python/MPS capability")
    need(set(version["packages"]) == {"torch", "transformers", "tokenizers", "sentencepiece", "numpy", "safetensors"},
         "recorded package set")
    for name in ("before", "after"):
        check = load(stage / ("runtime-check-" + name + ".json"))
        need(check["status"] == "verified" and check["receipt"] == plan["runtime_input_receipt"],
             "runtime " + name + " verified receipt")
        need(check["files"] == inventory["file_count"] and check["bytes"] == inventory["bytes"]
             and check["observed"] == version, "runtime " + name + " counts/versions")
    scenario_names = ["beam" + str(x) for x in plan["candidate_beams"]]
    need(list(state["scenarios"]) == scenario_names, "declared candidate scenario list")
    analyses = []
    ordinary_ids = set(cases) - {STRESS}
    scopes = dict(all=set(cases), ordinary=ordinary_ids, stress=set(cases) & {STRESS})
    scopes.update({"cohort:" + k: set(v) for k, v in cohorts.items()})
    for beam, scenario_name in zip(plan["candidate_beams"], scenario_names):
        scenario = state["scenarios"][scenario_name]
        need(scenario["status"] == "completed", scenario_name + ": blocked scenario")
        result = scenario["result"]
        schedule_path = Path(result["config"])
        cfg = load(schedule_path)
        receipts = load(result["receipts"])
        strict = load(result["summary"])
        runs = cfg["runs"]
        need(len(runs) == 7 and len(receipts["runs"]) == 7, scenario_name + ": seven blocks")
        need(receipts["status"] == "completed" and receipts["config_sha256"] == digest(read(schedule_path)),
             scenario_name + ": receipt schedule SHA")
        need(strict["status"] == "verified_completed_series" and len(strict["runs"]) == 7,
             scenario_name + ": original strict analysis completed")
        need([x["id"] for x in runs] == [x["id"] for x in receipts["runs"]]
             == [x["id"] for x in strict["runs"]], scenario_name + ": run/receipt/strict IDs")
        need(result["result_paths"] == [x["result"] for x in runs], scenario_name + ": raw result paths")
        need(result["pairs"] == [[runs[a]["id"],runs[b]["id"]] for a,b in PAIRS], scenario_name + ": pair identities")
        raw, details, signatures, blocks, actual_order = [], [], [], [], []
        all_thermal = []
        all_validation = []
        warm_count = conditioning_count = functional_calls = 0
        for index, (scheduled, receipt, strict_run) in enumerate(zip(runs, receipts["runs"], strict["runs"])):
            label = scheduled["id"]
            need(receipt["status"] == "completed" and type(receipt["exit_code"]) is int and receipt["exit_code"] == 0,
                 label + ": process completion")
            need(scheduled["result"] == receipt["result"] and scheduled["expected_passes"] == 1
                 and scheduled["time_key"] == "request_seconds" and not scheduled.get("allowed_skips"), label + ": run scope")
            need(scheduled["expected_ids"] == list(cases), label + ": all fixed cases")
            data = read(scheduled["result"])
            need(digest(data) == receipt["jsonl_sha256"], label + ": raw SHA")
            rows = [decode(line) for line in data.splitlines() if line.strip()]
            need(rows[0]["type"] == "metadata" and rows[-1]["type"] == "completed"
                 and sum(x["type"]=="metadata" for x in rows)==1 and sum(x["type"]=="completed" for x in rows)==1
                 and not any(x["type"] in ("failed", "skipped") for x in rows), label + ": complete JSONL")
            metadata, done = rows[0], rows[-1]
            options = argv_options(scheduled["argv"])
            expected_beam = beam if index in (1,2,5) else 5
            need(int(options["--beam"]) == expected_beam and metadata["settings"]["beam"] == expected_beam, label + ": beam")
            fixed = dict(backend="pytorch", device="mps", requested_compute="float16", expected_actual_compute="float16",
                         threads=4, batch_size=1, token_budget=960, max_input_per_item=480, max_output_per_item=512, residency=2)
            need(all(metadata["settings"].get(k)==v for k,v in fixed.items()), label + ": fixed settings")
            need(metadata["engine"] == "pytorch-mps" and metadata["machine"] == "arm64", label + ": actual runner")
            need(metadata["artifacts"]["corpus"]["sha256"] == plan["corpus"]["sha256"]
                 and metadata["artifacts"]["manifest"] == plan["manifest"], label + ": corpus/model manifest identity")
            for key in ("runner","engine","metrics","batch_adapter","worker"):
                artifact=metadata["artifacts"][key]
                need(source_hashes.get(artifact["path"]) == artifact["sha256"], label + ": source " + key)
            need(metadata["case_ids"] == list(cases) and metadata["corpus_cases"] == len(cases)
                 and metadata["repeats"] == 1 and metadata["order"] == "shuffle", label + ": metadata scope")
            need(metadata["order_seed"] == int(options["--order-seed"]), label + ": seed binding")
            benchmark_rows = [x for x in rows if x["type"] == "result"]
            measured = [x for x in benchmark_rows if x["phase"] == "measurement"]
            conditioning = [x for x in benchmark_rows if x["phase"] == "conditioning"]
            warm = [x for x in benchmark_rows if x["phase"] == "warmup"]
            need(len(measured)==len(cases) and len(conditioning)==len(cases), label + ": fixed workload")
            directions=sorted({(x["source"],x["target"]) for x in cases.values()})
            need([x["id"] for x in warm] == ["warm-"+a+"-"+b for a,b in directions], label + ": route warmups")
            need(len(benchmark_rows)==len(measured)+len(conditioning)+len(warm), label + ": unknown phase")
            need(len({x["id"] for x in measured})==len(cases) and {x["id"] for x in measured}==set(cases), label + ": case coverage")
            measured_order = [x["id"] for x in measured]
            need(metadata["measured_orders"] == [dict(seed=metadata["order_seed"]+1,ids=measured_order)], label + ": actual order")
            actual_order.append(measured_order)
            per_case_signature={}
            for row in benchmark_rows:
                sig=success(row,label+":"+row["id"])
                need(type(row["warmup"]) is bool and type(row["pass_number"]) is int, label + ": explicit phase/pass")
                is_measured=row["phase"]=="measurement"
                need(row["warmup"] is (not is_measured) and row["pass_number"] == (1 if is_measured else 0)
                     and row["include_in_performance"] is is_measured, label + ": timing inclusion")
                if row["phase"] != "warmup":
                    need(row["input"] == cases[row["id"]], label + ": exact frozen input")
                if is_measured:
                    need(row["actual_loads"] == 0 and row["cache_hit"] is True, label + ": warm resident comparison")
                    per_case_signature[row["id"]]=sig
                all_thermal.append(row["memory_peak"]["thermal"])
            validations=[x for x in rows if x["type"]=="validation"]
            need([x["name"] for x in validations] == ["cancel_before_prepare","recovery_after_cancel","unload_reload"], label + ": lifecycle list")
            need(all(x["passed"] is True and x["include_in_performance"] is False for x in validations), label + ": lifecycle PASS")
            cancelled,recovery,unload=validations
            finite_memory(cancelled,label+":cancel")
            need(cancelled["code"]==2 and cancelled["output"]=="", label + ": empty cancellation")
            success(recovery,label+":recovery")
            all_thermal.extend(x["memory_peak"]["thermal"] for x in (cancelled,recovery))
            all_thermal.extend([unload["memory_before"]["thermal"],unload["memory_unloaded"]["thermal"],done["metrics"]["thermal"]])
            need(cancelled["input"]==recovery["input"], label + ": same-input recovery")
            success(unload["before"],label+":before-unload",False)
            success(unload["after"],label+":after-reload",False)
            need(unload["before"]["output"]==unload["after"]["output"] and unload["after"]["actual_loads"]==1
                 and all(v["loaded"] is False for v in unload["info_unloaded"]["runtimes"].values()), label + ": actual unload/reload")
            need(done["successful_measured_requests"]==receipt["measured_results"]==len(measured)
                 and done["skipped_measured_requests"]==receipt["skipped_results"]==0
                 and done["expected_measured_requests"]==len(cases),label+":completion counts")
            mapping={x["id"]:x for x in measured};raw.append(mapping);signatures.append(per_case_signature)
            for scope,ids in (("all",set(cases)),("ordinary",ordinary_ids),("stress",set(cases)&{STRESS})):
                actual=latency(measured,ids)
                declared=strict_run["scopes"][scope]
                need(declared["successful_requests"]==actual["n"] and declared["skipped_requests"]==0,label+":strict scope count")
                for key in ("sum","mean","p50","p95","min","max"):
                    if actual[key] is not None: close(declared["latency"][key],actual[key],label+":strict "+scope+" "+key)
            warm_count+=len(warm);conditioning_count+=len(conditioning);functional_calls+=4
            all_validation.extend([dict(run=label,name=x["name"]) for x in validations])
            details.append(dict(id=label,pid=receipt["pid"],beam=expected_beam,exit_code=receipt["exit_code"],
                measured=len(measured),conditioning=len(conditioning),warmup=len(warm),functional_calls=4,
                thermal_max=max(x["memory_peak"]["thermal"] for x in benchmark_rows),
                full_request=latency(measured,set(cases)),memory=memory(measured),
                lifecycle=[x["name"] for x in validations]))
        need(len({x["pid"] for x in details})==7,scenario_name+": seven distinct process IDs")
        for a,b in PAIRS+((0,6),):
            need(actual_order[a]==actual_order[b],scenario_name+": matched pair/control actual order")
            aa=argv_options(runs[a]["argv"]);bb=argv_options(runs[b]["argv"])
            need(aa["--order-seed"]==bb["--order-seed"],scenario_name+": matched pair/control seeds")
            ignored={"--beam","--label","--output"}
            need({k:v for k,v in aa.items() if k not in ignored}=={k:v for k,v in bb.items() if k not in ignored},
                 scenario_name+": beam-only argv factor")
            need(runs[a]["environment"]==runs[b]["environment"],scenario_name+": unchanged environment")
        scope_results={}
        overall_drift=compare(raw[0],raw[6],ordinary_ids)["delta_percent"]
        for scope,ids in scopes.items():
            if not ids: continue
            pairs=[compare(raw[a],raw[b],ids) for a,b in PAIRS]
            drift=compare(raw[0],raw[6],ids)
            baseline_rows=[raw[a][i] for a,_ in PAIRS for i in sorted(ids)]
            candidate_rows=[raw[b][i] for _,b in PAIRS for i in sorted(ids)]
            scope_results[scope]=dict(unique_cases=len(ids),ids=sorted(ids),pairs=pairs,control_drift=drift,
                paired_baseline=stats([x["request_seconds"] for x in baseline_rows]),
                paired_candidate=stats([x["request_seconds"] for x in candidate_rows]),
                first_completed_batch_baseline=stats([x["first_completed_batch_seconds"] for x in baseline_rows]),
                first_completed_batch_candidate=stats([x["first_completed_batch_seconds"] for x in candidate_rows]),
                baseline_memory=memory(baseline_rows),candidate_memory=memory(candidate_rows),
                precise_scope_speed_claim_allowed=abs(overall_drift)<=5 and abs(drift["delta_percent"])<=5 and max(all_thermal)<2,
                observed_all_three_deltas_at_most_minus_10_percent=all(x["delta_percent"]<=-10 for x in pairs),
                semantic_quality="NOT_ASSESSED")
        for i,(a,b) in enumerate(PAIRS):
            actual=scope_results["ordinary"]["pairs"][i];declared=strict["pairs"][i]["ordinary_full"]
            close(declared["baseline_sum_seconds"],actual["baseline_seconds"],"strict ordinary baseline sum")
            close(declared["candidate_sum_seconds"],actual["candidate_seconds"],"strict ordinary candidate sum")
            close(declared["delta_percent"],actual["delta_percent"],"strict ordinary pair delta")
            need(strict["pairs"][i]["outputs"]["ordinary_byte_different"]==len(actual["changed_ids"]),"strict ordinary changed count")
        close(strict["drift"]["ordinary_full"]["delta_percent"],overall_drift,"strict overall drift")
        changes=[]
        instability=[]
        for case in cases:
            bs={signatures[i][case]["output_sha256"] for i in (0,3,4,6)}
            cs={signatures[i][case]["output_sha256"] for i in (1,2,5)}
            changed_pairs=[j+1 for j,(a,b) in enumerate(PAIRS) if signatures[a][case]["output_sha256"]!=signatures[b][case]["output_sha256"]]
            if changed_pairs:changes.append(dict(id=case,cohort=cases[case]["cohort"],changed_pairs=changed_pairs,
                baseline_output_sha256=sorted(bs),candidate_output_sha256=sorted(cs)))
            token_bs={signatures[i][case]["segment_ids_sha256"] for i in (0,3,4,6)}
            token_cs={signatures[i][case]["segment_ids_sha256"] for i in (1,2,5)}
            if len(bs)>1 or len(cs)>1 or len(token_bs)>1 or len(token_cs)>1:
                instability.append(dict(id=case,baseline_text_variants=len(bs),candidate_text_variants=len(cs),
                    baseline_token_variants=len(token_bs),candidate_token_variants=len(token_cs)))
        cohort_review=load(result["cohort_review"])
        need(cohort_review["strict_status"]=="verified_completed_series" and cohort_review["unique_quality_cases"]==len(cases),
             scenario_name+": original cohort review status")
        need({x["id"] for x in cohort_review["changed"]}=={x["id"] for x in changes},scenario_name+": original changed-case set")
        for c in cohort_review["changed"]:
            need(c["cohort"]==cases[c["id"]]["cohort"] and c["input"]==cases[c["id"]],scenario_name+": cohort changed input")
            for ob in c["observations"]:
                ai=[x["id"] for x in runs].index(ob["baseline_run"]);bi=[x["id"] for x in runs].index(ob["candidate_run"])
                need((ai,bi) in PAIRS and ob["pass_number"]==1 and ob["baseline"]==raw[ai][c["id"]]["output"]
                     and ob["candidate"]==raw[bi][c["id"]]["output"],scenario_name+": full changed observation binding")
        measured_count=7*len(cases)
        analyses.append(dict(candidate_beam=beam,strict_source_summary=result["summary"],runs=details,
            counts=dict(measured=measured_count,conditioning=conditioning_count,warmups=warm_count,
                lifecycle_api_calls=functional_calls,total_api_calls=measured_count+conditioning_count+warm_count+functional_calls,
                functional_validation_records=len(all_validation),unique_quality_cases=len(cases)),
            scopes=scope_results,changed=changes,within_variant_instability=instability,
            thermal_max=max(all_thermal),precise_speed_claim_allowed=abs(overall_drift)<=5 and max(all_thermal)<2,
            quality_decision="NOT_ASSESSED; exact-output differences and timing do not determine semantic severity or adoption"))
    return dict(schema=1,status="RAW_INTEGRITY_SUPPORTED",created_unix=time.time(),stage=str(stage),
        phase=plan["phase"],candidate_beams=plan["candidate_beams"],
        unique_cases=len(cases),cohorts={k:dict(ids=v,unique_cases=len(v)) for k,v in cohorts.items()},
        runtime=dict(receipt=plan["runtime_input_receipt"],observed=version,inventory_files=inventory["file_count"],
            inventory_bytes=inventory["bytes"],recorded_pre_post_checks="verified identical; this audit does not rehash runtime/weights"),
        comparisons=analyses,
        limitations=["Read-only standard-library raw/receipt recomputation, no model/runtime execution.",
            "No semantic interpretation, blind-review disclosure, profile selection, heldout scheduling or product promotion.",
            "Current route is a batch1 research generation adapter around the accepted production Engine; inference factor is beam only.",
            "Full request is tokenize + prepare + complete batch; first completed batch is not first token, app/Voice/TTS latency.",
            "Pooled latency excludes the separate final control; known/fresh/stress remain separate and exact-output subset cannot replace full ordinary.",
            "Quantiles use nearest rank; >=100 observations only supports sample count, not quality, thermal, drift or application acceptance.",
            "Recorded thermal sampling is 0.1s plus endpoints; memory is process footprint/RSS/Metal, overlapping and not whole-app memory.",
            "Lifecycle includes pre-prepare cancellation and unload/reload; no active-decode cancellation, UI or OS pressure acceptance here.",
            "Full original saved strings and token IDs remain in source JSONL; this audit reports hashes/locations without judging text."])


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage",required=True,type=Path)
    parser.add_argument("--output",required=True,type=Path)
    args=parser.parse_args()
    need(not args.output.exists(),"refusing to overwrite audit")
    try:
        result=audit(args.stage.resolve())
    except Exception as error:
        result=dict(status="AUDIT_FAILED",error_type=type(error).__name__,error=str(error),
                    stage=str(args.stage.resolve()),semantic_quality="NOT_ASSESSED")
    result["checks_evaluated"]=CHECKS
    result["auditor_sha256"]=digest(Path(__file__).read_bytes())
    result["evidence_inputs"]=[dict(path=str(p),bytes=len(raw),sha256=digest(raw)) for p,raw in sorted(READS.items())]
    args.output.parent.mkdir(parents=True,exist_ok=True)
    with args.output.open("x") as stream:
        stream.write(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
    print(json.dumps(dict(status=result["status"],checks=result["checks_evaluated"],
                         output=str(args.output.resolve()),sha256=digest(args.output.read_bytes()))))
    if result["status"]=="AUDIT_FAILED":raise SystemExit(1)


if __name__=="__main__":
    main()
