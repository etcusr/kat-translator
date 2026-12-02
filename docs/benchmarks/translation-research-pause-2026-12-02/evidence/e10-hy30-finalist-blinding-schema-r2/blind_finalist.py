#!/usr/bin/env python3
"""Narrow working80/final100 adapter around the frozen Hy30 screen masker.
Source-only preparation does not call this helper. Actual packets require all
seven completed runs and an explicit root phase admission. Never loads a model.
"""
import argparse, collections, hashlib, json, math, pathlib, platform, subprocess, types
P=pathlib.Path
ROOT=P("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
HERE=BASE/"e10-hy30-finalist-blinding-prep-r1"
REVISION=BASE/"e10-hy30-finalist-blinding-schema-r2"
INPUT_SHA="4ada666b98f5ae1e38b002962dbd5514457f5af8f14824728843d4fff758c3cd"
COHORTS=("known29","fresh_screen8","new_working43","new_heldout20","supplemental_warm")
def need(ok,message):
    if not ok:raise ValueError(message)
def digest(data):return hashlib.sha256(data).hexdigest()
def load_frozen(path,source,name):
    module=types.ModuleType(name);module.__file__=str(path)
    exec(compile(source,str(path),"exec"),module.__dict__)
    return module
def frozen_criteria(raw):
    """Preserve optional annotations exactly; full frozen source is authoritative."""
    need(isinstance(raw,dict),"Corpus case must be an object")
    for field in ("id","source","target","text","cohort"):
        need(isinstance(raw.get(field),str) and raw[field].strip(),
             "Missing/empty/invalid required source field: "+field)
    need(raw["source"] in ("ru","en") and raw["target"] in ("ru","en") and
         raw["source"]!=raw["target"],"Unsupported source/target pair")
    fields=("kind","essential_meaning","reference")
    presence={field:field in raw for field in fields}
    for field in fields:
        if not presence[field]:continue
        value=raw[field]
        need((field=="reference" and value is None) or
             (isinstance(value,str) and bool(value.strip())),
             "Empty/unexpected optional criterion: "+field)
    result={field:raw[field] for field in fields if presence[field]}
    result.update(criteria_available=any(
        isinstance(raw.get(field),str) and bool(raw[field].strip())
        for field in ("essential_meaning","reference")),
        criteria_presence=presence,
        source="exact frozen corpus; absent annotations remain absent; assess full source; no new gold")
    return result
def build(a):
    need(P(__file__).resolve()==REVISION/"blind_finalist.py","Use the frozen versioned adapter path")
    manifest_path=REVISION/"source-manifest.json"
    manifest_bytes=manifest_path.read_bytes()
    need(digest(manifest_bytes)==a.source_manifest_sha256,"Wrong masker source freeze")
    manifest=json.loads(manifest_bytes)
    need(digest(P(__file__).read_bytes())==manifest["helper_sha256"],"Masker source changed")
    descriptor_bytes=(HERE/"input-pins.json").read_bytes()
    need(digest(descriptor_bytes)==INPUT_SHA==manifest["descriptor_sha256"],"Descriptor changed")
    descriptor=json.loads(descriptor_bytes);pins=descriptor["pins"]
    base_path=P(pins["base_masker"]["path"]);base_bytes=base_path.read_bytes()
    need(digest(base_bytes)==pins["base_masker"]["sha256"],"Reviewed base masker changed")
    old=load_frozen(base_path,base_bytes,"hy30_frozen_masker_library")
    inputs=old.Inputs()
    inputs.read(manifest_path,expected=a.source_manifest_sha256)
    inputs.read(__file__,expected=manifest["helper_sha256"])
    inputs.read(HERE/"input-pins.json",expected=INPUT_SHA)
    for pin in pins.values():
        data=inputs.read(pin["path"],expected=pin["sha256"]);need(len(data)==pin["bytes"],"Source size mismatch")
    builder_path=P(pins["builder"]["path"])
    builder=load_frozen(builder_path,inputs.read(builder_path),"hy30_frozen_finalist_schedule")
    parents_record,parents=builder.parent_inputs() # Metadata/source only; never model_and_smoke().
    for pin in parents_record["parents"].values():
        inputs.read(pin["path"],expected=pin["sha256"]);inputs.read(pin["snapshot"],expected=pin["sha256"])
    for pin in parents_record["helpers"].values():inputs.read(pin["path"],expected=pin["sha256"])
    plan_path=a.plan.resolve()
    need(plan_path.parent.parent==BASE and plan_path.parent.name.startswith("e10-hy30-finalist-"+a.phase+"-"),
         "Wrong phase plan root")
    plan=inputs.json(plan_path,expected=a.plan_sha256)
    need(plan["schema"]=="kat.hy30.finalist-plan.v1" and plan["status"]=="PREPARED_NOT_EXECUTED" and
         plan["phase"]==a.phase and plan["builder"]["sha256"]==pins["builder"]["sha256"] and
         plan["parent_inputs"]["sha256"]==pins["parent_inputs"]["sha256"],"Plan source/phase identity changed")
    bn_template,candidates,contract,fingerprint=builder.profile_contract(plan["profile"]["profile"],parents)
    need(plan["profile"]==contract and plan["profile_fingerprint_sha256"]==fingerprint and
         plan["corpus_manifest_sha256"]==pins["corpus_manifest"]["sha256"],"Profile/corpus changed")
    # Verify the full schedule and every final process receipt before opening corpus/results.
    need(P(plan["schedule"]["path"]).resolve()==plan_path.parent/"schedule.json" and
         P(plan["corpus"]["path"]).resolve()==plan_path.parent/"corpus.json",
         "Schedule/corpus paths escaped the exact phase preparation")
    schedule=inputs.json(plan["schedule"]["path"],expected=plan["schedule"]["sha256"])
    state_path=plan_path.parent/"receipts/state.json";state=inputs.json(state_path)
    copied=inputs.json(plan_path.parent/"receipts/schedule.json")
    count=80 if a.phase=="working80" else 100
    need(copied==schedule and state.get("status")=="completed" and
         state.get("config_sha256")==plan["schedule"]["sha256"] and
         state.get("runner_sha256")==plan["runner"]["sha256"] and
         plan["runner"]==parents_record["helpers"]["scripts/research/mac-index-runtime/run_series.py"],
         "Whole series is not the unchanged completed runner configuration")
    need(len(schedule["runs"])==len(state.get("runs",[]))==7 and
         [x["id"] for x in schedule["runs"]]==[x["id"] for x in state["runs"]] and
         len({x.get("pid") for x in state["runs"]})==7 and
         all(type(x.get("pid")) is int and x["pid"]>0 for x in state["runs"]),"Seven fresh process receipts required")
    need(plan["pairs"]==[[1,2],[4,3],[5,6]] and plan["drift"]==[1,7] and plan["count"]==count and
         schedule["cwd"]==parents["screen-greedy-schedule"]["cwd"], "Pair/drift/cwd coverage changed")
    for i,(run,receipt) in enumerate(zip(schedule["runs"],state["runs"]),1):
        role,pair=builder.PATTERN[i-1]
        expected_id="e10-hy30-"+a.phase+"-%02d-"%i+role
        expected_variant="accepted-bn-index9b-mlx-mtp2" if role=="bn" else "hy30-finalist-"+contract["profile"]
        need(run["id"]==expected_id and run["variant"]==expected_variant and
             run["role"]==role and run["pair_slot"]==pair and
             receipt.get("status")=="completed" and receipt.get("exit_code")==0 and
             receipt.get("skipped_results")==0 and receipt.get("measured_results")==count and
             receipt.get("result")==run["result"] and receipt.get("variant")==run["variant"] and
             P(run["result"]).resolve()==plan_path.parent/(expected_id+".jsonl"),
             "All seven exact phase process receipts must complete before corpus disclosure")
    # A final plan is insufficient on its own: verify its frozen working-review chain.
    decision_pin=plan["decision"];inputs.read(decision_pin["path"],expected=decision_pin["sha256"])
    decision,_,_=builder.root_decision(decision_pin["path"],a.phase,parents_record,fingerprint)
    if a.phase=="final100":
        _,working_link=builder.working_gate(decision,fingerprint)
        need(working_link==plan["working_admission"],"Final100 working admission changed")
        for record in working_link.values():inputs.read(record["path"],expected=record["sha256"])
    else:need(plan["working_admission"] is None,"Working phase has unexpected final linkage")
    need(plan["integrity"]["full_model_sha_verified_now"] is True and
         plan["integrity"]["model"]["sha256"]==builder.HY_SHA,"Phase input verification missing")
    bn=inputs.json(plan["fresh_bn"]["path"],expected=plan["fresh_bn"]["sha256"])
    need(bn.get("status")=="PASS" and bn.get("hardware")=="Apple M1 Max","Missing accepted control verification")
    bnfiles={x["path"]:x for x in bn["files"]}
    inventory=bnfiles["Dependencies/build/index-mlx/IndexPython"]
    need(inventory["file_count"]==6574 and inventory["inventory_sha256"]==builder.BN_INVENTORY and
         not inventory["mismatches"] and not inventory["missing_files"] and not inventory["unexpected_files"],
         "Bn inventory mismatch")
    for record in plan["copied_inputs"].values():inputs.read(record["path"],expected=record["sha256"])
    # Keys were independently generated for both phases before any finalist output read.
    key_pin=descriptor["keys"][a.phase];key_data=inputs.read(key_pin["path"],expected=key_pin["sha256"])
    key=bytes.fromhex(key_data.decode().strip());need(len(key)==32,"Invalid phase permutation key")
    expected_source=parents["corpus-manifest"]["files"]["working.json" if a.phase=="working80" else "all.json"]
    need(plan["source_corpus"]==expected_source and plan["corpus"]["sha256"]==expected_source["sha256"],
         "Wrong prospective source corpus")
    corpus_bytes=inputs.read(plan["corpus"]["path"],expected=plan["corpus"]["sha256"])
    need(digest(corpus_bytes)==plan["source_corpus"]["sha256"],"Copied corpus differs from frozen whole source")
    corpus=old.decode(corpus_bytes);raw_cases=corpus["cases"]
    need(len(raw_cases)==count and len({c["id"] for c in raw_cases})==count,"Wrong complete corpus")
    if a.phase=="final100":
        work_ids=set(plan["cohorts"]["working"]);heldout=set(plan["cohorts"]["new_heldout"])
        need(len(work_ids)==80 and len(heldout)==20 and not work_ids&heldout and
             work_ids|heldout=={c["id"] for c in raw_cases},"Final working/new20 partition changed")
    else:work_ids={c["id"] for c in raw_cases};heldout=set()
    cohort_map={"known":"known29","fresh-screen":"fresh_screen8","new-working":"new_working43"}
    prefixes={"known29":"K","fresh_screen8":"F","new_working43":"N","new_heldout20":"H","supplemental_warm":"W"}
    cases=[];criteria={};counters=collections.Counter()
    for raw in raw_cases:
        cohort="new_heldout20" if raw["id"] in heldout else cohort_map[raw["cohort"]]
        exact_criteria=frozen_criteria(raw)
        counters[cohort]+=1;public=prefixes[cohort]+"%03d"%counters[cohort]
        cases.append(dict(original_id=raw["id"],public_id=public,cohort=cohort,text=raw["text"],target=raw["target"]))
        criteria[public]=exact_criteria
    for raw in descriptor["warm_cases"]:
        cohort="supplemental_warm";counters[cohort]+=1;public="W%03d"%counters[cohort]
        cases.append(dict(original_id=raw["id"],public_id=public,cohort=cohort,text=raw["text"],target=raw["target"]))
        criteria[public]=dict(kind="supplemental_warm",counted_in_ordinary_quality=False)
    expected=dict(descriptor["expected_cohorts"])
    if a.phase=="working80":expected.pop("new_heldout20")
    need(dict(counters)==expected,"Cohort counts changed")
    by_id={c["original_id"]:c for c in cases};need(len(by_id)==count+2,"Corpus overlaps warmup IDs")
    model=parents["model-manifest"];prepared=parents["research-native-manifest"];built=parents["research-build-receipt"]
    helper_pins=parents_record["helpers"];source_prefix="scripts/research/mac-index-runtime/"
    bn_roots={str((ROOT/x["path"]).parent) for x in bn["files"] if x["path"].startswith("model-store/")}
    need(len(bn_roots)==1,"Ambiguous Bn model root")
    context=dict(bn_model_directory=next(iter(bn_roots)),bench_sha=helper_pins[source_prefix+"bench.py"]["sha256"],
        wrapper_sha=helper_pins[source_prefix+"hy30_bench.py"]["sha256"],
        profile_sha=helper_pins[source_prefix+"hy30_profile.py"]["sha256"],
        smoke_script_sha=helper_pins[source_prefix+"hy30_native_smoke.py"]["sha256"],
        worker_sha=bnfiles["shared/native/IndexMLX/index_mlx.py"]["sha256"],
        metrics_sha=bnfiles[".build/mac-index-runtime/libmetrics.dylib"]["sha256"],
        library_sha=built["sha256"],control_sha=prepared["native_control_library"]["sha256"],
        hy_model=model["artifacts"][0],model_manifest=model,
        prepared_manifest_sha=parents_record["parents"]["research-native-manifest"]["sha256"])
    occurrences=[];run_audits=[]
    for i,(run,receipt) in enumerate(zip(schedule["runs"],state["runs"]),1):
        role,pair=builder.PATTERN[i-1]
        need(run["role"]==role and run["pair_slot"]==pair and run["expected_passes"]==1 and
             len(run["expected_ids"])==count and run["expected_ids"]==[x["id"] for x in raw_cases] and
             not run.get("allowed_skips"),"Wrong scheduled role/coverage")
        expected_run=bn_template if role=="bn" else candidates[pair-1] if len(candidates)==3 else candidates[0]
        expected_argv=list(expected_run["argv"])
        seed=(10040 if a.phase=="working80" else 10050)+pair
        for flag,value in (("--label",run["id"]),("--output",run["result"]),("--corpus",plan["corpus"]["path"]),("--order-seed",seed)):
            builder.replace(expected_argv,flag,value)
        if role=="bn":builder.replace(expected_argv,"--manifest",plan["fresh_bn"]["path"])
        overridden={"id","result","expected_ids","expected_passes","allowed_skips","variant",
                    "role","pair_slot","sampling_seed","argv"}
        need(run["argv"]==expected_argv and all(run.get(k)==v for k,v in expected_run.items() if k not in overridden) and
             schedule["environment"]==parents["screen-greedy-schedule"]["environment"] and
             run["sampling_seed"]==(None if role=="bn" else int(builder.option(expected_argv,"--sampling-seed"))),
             "Actual whole command template or seed changed")
        need(receipt.get("status")=="completed" and receipt.get("exit_code")==0 and receipt.get("skipped_results")==0 and
             receipt.get("measured_results")==count and receipt.get("result")==run["result"] and
             receipt.get("variant")==run["variant"],"Incomplete/nonmatching run receipt")
        need(P(run["result"]).resolve().parent==plan_path.parent and
             old.arg(run["argv"],"--output")==run["result"] and old.arg(run["argv"],"--label")==run["id"],
             "Result escaped the admitted schedule")
        rows=inputs.jsonl(run["result"],receipt["jsonl_sha256"])
        need(rows[-1][1].get("type")=="completed" and
             collections.Counter(x.get("type") for _,x,_ in rows)==
             {"metadata":1,"loaded":1,"result":count+2,"completed":1},"Raw record accounting changed")
        audit=old.metadata_check(rows[0][1],rows[1][1],run,context,inputs)
        measured,warm=old.result_population(rows,run,rows[0][1],descriptor["warm_cases"])
        audit.update(run=run["id"],applicable_phase=a.phase,pid=receipt["pid"],result=old.relative(run["result"]),
                     result_sha256=receipt["jsonl_sha256"],measured=len(measured),warm=len(warm))
        run_audits.append(audit)
        for line,row,line_sha in measured+warm:
            case=by_id[row["id"]];need(row["target"]==case["target"],"Result direction differs from corpus")
            text,field=old.full_output(row);profile=audit["profile"]
            if profile and not profile["native_control"]:
                expected_config=dict(mode=int(profile["mode"]=="readme"),seed=profile["seed"],temperature=.7,
                    top_k=-1,top_p=1.,repetition=1.,stop_profile=int(profile["stop"]=="hf30"))
                actual=row.get("research_config",{})
                need(set(actual)==set(expected_config) and all(type(actual[k]) in (int,float) and
                     math.isclose(actual[k],v,rel_tol=1e-6,abs_tol=1e-7) for k,v in expected_config.items()),
                     "Actual research sampler differs")
                need(row.get("actual_limits")==dict(context=2048,prompt_cap=1536,max_generated=0),"Actual budget differs")
                diagnostic=row.get("research_diagnostics",{})
                need(set(diagnostic)=={"last_sampled_token","stop_token","sampled_count","decoded_count"} and
                     (profile["stop"]!="hf30" or diagnostic["stop_token"]==120025),"Actual stop evidence differs")
            occurrences.append(dict(case_id=row["id"],run_id=run["id"],variant=run["variant"],profile=profile,
                phase="warmup" if row["warmup"] else "measured",pass_number=row["pass_number"],
                result_path=old.relative(run["result"]),result_sha256=receipt["jsonl_sha256"],line=line,
                line_sha256_without_newline=line_sha,target=case["target"],
                source_text_sha256=digest(old.utf8(case["text"])),full_text=text,full_text_field=field,
                full_text_sha256=digest(old.utf8(text)),output_sha256=row["output_sha256"],
                raw_output_sha256=row.get("raw_output_sha256"),full_text_bytes=len(old.utf8(text)),
                prompt_tokens=row["prompt_tokens"],code=row["code"],thermal_valid=row["thermal_valid"],
                research_diagnostics=row.get("research_diagnostics")))
    counts=collections.Counter(x["phase"] for x in occurrences)
    need(counts=={"measured":7*count,"warmup":14} and
         collections.Counter(x["case_id"] for x in occurrences)=={identifier:7 for identifier in by_id},
         "Not every answer from all7 processes is retained")
    old.COHORTS=COHORTS # Only this in-memory data grouping changes; old source/function is unchanged.
    packets,mapping=old.mask_cases(cases,occurrences,key)
    exposure={
        "known29":"Previously known source cases; current finalist answers are newly observed.",
        "fresh_screen8":"The former E03 fresh8, now known sources; NOT the separate current E10 screen8.",
        "new_working43":"Former E09 working43: source texts and OPUS answers already exposed; only current Hy30/Bn answers new.",
        "new_heldout20":"Prospective E10 heldout20, SHA807f25ed6338f44b441320f5a545d70ba0b5bff47c686551be1f3d4c1fbb9d2d; disclosed only after final100 admission.",
        "supplemental_warm":"Known warmup cases, excluded from ordinary-case semantic counts."}
    for cohort,packet in packets.items():
        packet["source_exposure"]=exposure[cohort]
        for case in packet["cases"]:case["criteria"]=criteria[case["id"]]
    inputs.unchanged()
    output=a.output.resolve()
    need(output.parent==BASE and output.name.startswith("e10-hy30-finalist-"+a.phase+"-blind-") and
         not output.exists(),"Fresh separate packet output required")
    output.mkdir(mode=0o700)
    def write(name,value,private=False):
        p=output/name
        with p.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,allow_nan=False);f.write("\n")
        p.chmod(0o400 if private else 0o444)
        return dict(path=name,bytes=p.stat().st_size,sha256=digest(p.read_bytes()))
    public=[write(k+".json",packet) for k,packet in packets.items() if packet["cases"]]
    coverage=dict(schema="kat.hy30.finalist-blind-coverage.v1",status="ALL_PHASE_OUTPUT_OCCURRENCES_COVERED",
        phase=a.phase,case_counts=dict(counters),measured_occurrences=counts["measured"],warm_occurrences=14,
        semantic_acceptance=False,all_seven_controls_repeats_and_drift_retained=True,source_exposure=exposure,
        separate_screen_evidence="Current E10 screen8 remains required decision evidence even though absent from this80/100 corpus.",
        text_policy="Exact full raw_output where present, otherwise exact output; no normalization.",
        deduplication="Only byte-identical complete answers for the same case; every occurrence retained privately.",
        masking="Independent per-case/per-phase HMAC order; no profile/seed/frequency/timing fields in public cases.",
        criteria="Exact optional presence/value of essential_meaning/reference/kind; explicit availability; full source authoritative; supplemental warm separate.",
        review="Review every unique answer and shared error; state prior exposure; freeze semantic reviews before opening private files.")
    public.append(write("coverage.json",coverage))
    audit=dict(schema="kat.hy30.finalist-mask-audit.v1",status="COMPLETE_STRUCTURE_AND_PROVENANCE_AUDIT",
        source_manifest_sha256=a.source_manifest_sha256,plan_sha256=a.plan_sha256,phase=a.phase,
        profile_fingerprint_sha256=fingerprint,run_audits=run_audits,
        source_and_raw_pins=[{k:v for k,v in p.items() if k!="stat"} for p in inputs.pins.values()],
        no_runtime_or_weight_rehash=True,no_timing_or_acceptance_calculation=True,
        preparer_is_not_a_blinded_semantic_reviewer=True)
    private=[write("mapping.private-until-review.json",dict(schema=1,cases=mapping),True),
             write("audit.private-until-review.json",audit,True)]
    key_path=output/"label-key.private-until-review.hex"
    with key_path.open("xb") as f:f.write(key_data)
    key_path.chmod(0o400);private.append(dict(path=key_path.name,bytes=len(key_data),sha256=digest(key_data)))
    inputs.unchanged()
    final=write("packet-manifest.json",dict(schema="kat.hy30.finalist-blind-packets.v1",status="FROZEN_BLIND_PACKETS",
        phase=a.phase,public_files=public,private_files=private,
        instructions="Do not open private mapping/audit/key before semantic reviews are frozen."))
    return dict(status="FROZEN_BLIND_PACKETS",output=old.relative(output),manifest_sha256=final["sha256"],
                public_files=public,private_mapping_printed=False)
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--phase",choices=["working80","final100"],required=True)
    ap.add_argument("--plan",type=P,required=True);ap.add_argument("--plan-sha256",required=True)
    ap.add_argument("--source-manifest-sha256",required=True);ap.add_argument("--output",type=P,required=True)
    ap.add_argument("--execute-after-completion",action="store_true",required=True);a=ap.parse_args()
    need(platform.system()=="Darwin" and subprocess.check_output(["/usr/sbin/sysctl","-n","machdep.cpu.brand_string"],
         text=True,timeout=10).strip()=="Apple M1 Max","M1 Max only")
    print(json.dumps(build(a),ensure_ascii=False))
if __name__=="__main__":main()