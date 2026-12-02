#!/usr/bin/env python3
"""Prospective Hy30 working80/final100 adapter. Never launches inference.
Copies whole pinned parent recipes and alters only dataset/order/output identifiers
and the fresh accepted-Bn verification record. Actual preparation is root-only.
"""
import argparse, copy, datetime, hashlib, json, pathlib, platform, subprocess, time
P=pathlib.Path
ROOT=P("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
HERE=BASE/"e10-hy30-finalist-prep-r1"
INPUTS=HERE/"parent-inputs.json"
INPUTS_SHA="d52d7127e345f6c6057b8334ae5d5d8ac9aabbc863e1526df14c6b7bc7699783"
CORPUS_SHA="9f5e801f0eff733f0af1f41ddebde9d18c51dab99f5ef6471b707aa4bb9e3f3f"
BN_INVENTORY="b898fbe348f151576f9f34dec594921023bc093df5ce01f1bd780fb107f9e8b0"
HY_SHA="6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea"
PROFILE_IDS={
 "native-control":("screen-greedy-schedule",["e10-hy30-02-production"]),
 "greedy-native":("screen-profiles-schedule",["e10-hy30-greedy-native"]),
 "greedy-hf":("screen-profiles-schedule",["e10-hy30-greedy-hf"]),
 "sampled-hf-allseeds":("screen-profiles-schedule",
  ["e10-hy30-sampled-2301","e10-hy30-sampled-2302","e10-hy30-sampled-2303"])}
PATTERN=[("bn",1),("candidate",1),("candidate",2),("bn",2),("bn",3),("candidate",3),("bn",1)]
PAIRS=[[1,2],[4,3],[5,6]]
def need(ok,message):
    if not ok: raise RuntimeError(message)
def fullpath(value):
    p=P(value);return p if p.is_absolute() else ROOT/p
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        for b in iter(lambda:f.read(8*1024*1024),b""):h.update(b)
    return h.hexdigest()
def pin(p):p=P(p).resolve();return dict(path=str(p),bytes=p.stat().st_size,sha256=sha(p))
def checked(record,small=True):
    p=fullpath(record["path"])
    need(p.is_file() and (not small or p.stat().st_size<2_000_000),"Missing/oversized metadata input: "+str(p))
    need(sha(p)==record["sha256"] and ("bytes" not in record or p.stat().st_size==record["bytes"]),
         "Pinned input changed: "+str(p))
    return p
def read(p):return json.loads(P(p).read_text())
def save(p,value):
    with P(p).open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,allow_nan=False);f.write("\n")
def canonical(value):
    return hashlib.sha256(json.dumps(value,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()).hexdigest()
def parent_inputs():
    need(sha(INPUTS)==INPUTS_SHA,"Parent metadata freeze changed")
    inputs=read(INPUTS);parents={}
    for name,row in inputs["parents"].items():
        checked(row);snapshot=dict(row,path=row["snapshot"]);checked(snapshot)
        parents[name]=read(row["snapshot"])
    for row in inputs["helpers"].values():checked(row)
    need(inputs["parents"]["corpus-manifest"]["sha256"]==CORPUS_SHA,"Wrong prospective corpus")
    need(parents["screen-plan"]["budget"]==parents["research-native-manifest"]["budget"] and
         parents["screen-plan"]["budget"]["name"]=="product2048" and
         parents["screen-plan"]["budget"]["context"]==2048 and
         parents["screen-plan"]["budget"]["prompt_cap"]==1536,"Only the fixed product budget is admitted")
    return inputs,parents
def option(argv,name):
    need(argv.count(name)==1 and argv.index(name)+1<len(argv),"One exact "+name+" required")
    return argv[argv.index(name)+1]
def replace(argv,name,value):
    option(argv,name);argv[argv.index(name)+1]=str(value)
def template(config,identifier):
    rows=[r for r in config["runs"] if r["id"]==identifier]
    need(len(rows)==1,"Missing parent command template")
    return copy.deepcopy(rows[0])
def profile_contract(name,parents):
    need(name in PROFILE_IDS,"Root must choose one reviewed profile")
    key,ids=PROFILE_IDS[name];candidates=[template(parents[key],i) for i in ids]
    need(parents[key]["environment"]==parents["screen-greedy-schedule"]["environment"] and
         parents[key]["cwd"]==parents["screen-greedy-schedule"]["cwd"],"Parent environment changed across profiles")
    bn=template(parents["screen-greedy-schedule"],"e10-hy30-01-bn")
    for row in [bn]+candidates:
        need(row["expected_passes"]==1 and row["time_key"]=="total_seconds" and
             not row.get("allowed_skips"),"Unexpected parent measurement recipe")
    need(option(bn["argv"],"--engine")=="mlx" and
         option(bn["argv"],"--python-path")==str(ROOT/"Dependencies/build/index-mlx/IndexPython"),"Wrong Bn")
    for row in candidates:
        need(option(row["argv"],"--budget-profile")=="product2048","Budget change is not admitted")
    normalized=[]
    for row in candidates:
        argv=list(row["argv"])
        for flag in ("--label","--output","--corpus","--order-seed"):replace(argv,flag,"<per-phase>")
        normalized.append(dict(argv=argv,environment=row["environment"]))
    contract=dict(profile=name,templates=normalized,control="Index9B/MLX0.32.5/metal0.32.5/MTP2",
        parent_inputs_sha256=INPUTS_SHA,budget=parents["screen-plan"]["budget"],
        sampling_seeds=[2301,2302,2303] if name=="sampled-hf-allseeds" else [2301,2301,2301],
        seed_policy="All three predeclared seeds, one per pair; same seed per request; no best-of-seed"
                    if name=="sampled-hf-allseeds" else "Greedy; sampling seed2301 is inactive",
        comparison="Model with its supported runtime; sampler/stop profile fixed, no runtime-only claim")
    return bn,candidates,contract,canonical(contract)
def root_decision(path,phase,inputs,contract_sha):
    p=P(path).resolve();need(p.is_relative_to(BASE) and not p.is_relative_to(HERE),"Separate frozen root decision required")
    d=read(p)
    need(d.get("schema")=="kat.hy30.finalist-root-decision.v1" and d.get("host_id")=="m1-max" and
         d.get("phase")==phase and d.get("eligible") is True,"Root admission is absent")
    need(d.get("status")==("ADMIT_WORKING80" if phase=="working80" else "ADMIT_FINAL100") and
         isinstance(d.get("reason"),str) and d["reason"].strip(),"Explicit admission status/reason required")
    need(d.get("parent_inputs_sha256")==INPUTS_SHA and d.get("corpus_manifest_sha256")==CORPUS_SHA and
         d.get("profile_fingerprint_sha256")==contract_sha,"Decision profile/whole parent inputs differ")
    need(d.get("builder_sha256")==sha(__file__) and d.get("no_best_seed_selection") is True,
         "Root must pin the reviewed builder and retain the no-best-seed policy")
    created=datetime.datetime.fromisoformat(d["created"].replace("Z","+00:00"))
    need(created.tzinfo is not None and created.timestamp()<=time.time()+60,"Invalid decision time")
    need(d.get("screen_evidence") and all(checked(row) for row in d["screen_evidence"]),
         "Pinned successful screen/review evidence required")
    if phase=="working80":
        need(d.get("new_heldout20_not_read") is True and not d.get("working_review"),
             "Working admission must precede new heldout disclosure")
    return d,pin(p),created.timestamp()
def fresh_bn(path,decision_time,inputs,parents):
    p=P(path).resolve();need(p.is_relative_to(BASE),"Fresh Bn record must be owned evidence")
    d=read(p);ref=parents["bn-reference-verification"]
    need(d.get("schema")==2 and d.get("status")=="PASS" and d.get("hardware")=="Apple M1 Max" and
         d.get("Bn")==ref["Bn"] and d.get("helper_sha256")==ref["helper_sha256"],"Wrong/failed Bn audit")
    need(type(d.get("started")) in (int,float) and type(d.get("ended")) in (int,float) and
         decision_time<=d["started"]<=d["ended"]<=time.time()+60 and
         time.time()-d["ended"]<=3600,"Run a fresh Bn audit after this phase admission")
    need(d["runtime_manifest"]==ref["runtime_manifest"] and d["model_manifest"]==ref["model_manifest"] and
         d["reference"]==ref["reference"],"Accepted Bn manifests differ")
    actual={x["path"]:x for x in d["files"]};old={x["path"]:x for x in ref["files"]}
    need(len(actual)==len(d["files"]) and set(actual)==set(old),"Bn audit coverage changed")
    runtime=actual["Dependencies/build/index-mlx/IndexPython"]
    need(runtime["file_count"]==6574 and runtime["inventory_sha256"]==BN_INVENTORY and
         not runtime["mismatches"] and not runtime["unexpected_files"] and not runtime["missing_files"],
         "Full accepted6574-file runtime verification required")
    for name,row in old.items():
        if "sha256" in row:
            need(all(actual[name].get(k)==row[k] for k in ("bytes","sha256")),"Accepted Bn artifact differs: "+name)
    return pin(p)
def working_gate(decision,contract_sha):
    """This completes before opening all100 or heldout bytes."""
    review_path=checked(decision["working_review"]);review=read(review_path)
    need(review.get("schema")=="kat.hy30.working-review-decision.v1" and
         review.get("status")=="ADMIT_FINAL100" and review.get("host_id")=="m1-max" and
         review.get("profile_fingerprint_sha256")==contract_sha and
         review.get("profile_unchanged") is True and review.get("new_heldout20_not_read") is True and
         isinstance(review.get("reason"),str) and review["reason"].strip(),"Working quality decision is incomplete")
    need(review.get("quality_evidence") and all(checked(x) for x in review["quality_evidence"]),
         "Frozen working semantic reviews required")
    work=read(checked(review["plan"]));state=read(checked(review["receipts"]));analysis=read(checked(review["analysis"]))
    need(work["schema"]=="kat.hy30.finalist-plan.v1" and work["phase"]=="working80" and
         work["profile_fingerprint_sha256"]==contract_sha and work["builder"]["sha256"]==sha(__file__),
         "Working profile/builder changed")
    checked(work["schedule"]);checked(work["corpus"])
    schedule=read(work["schedule"]["path"])
    need(state.get("status")=="completed" and state.get("config_sha256")==work["schedule"]["sha256"] and
         state.get("runner_sha256")==work["runner"]["sha256"] and len(state.get("runs",[]))==7,
         "Working series not completed")
    need([r["id"] for r in state["runs"]]==[r["id"] for r in schedule["runs"]] and
         len({r.get("pid") for r in state["runs"]})==7 and all(type(r.get("pid")) is int and r["pid"]>0 for r in state["runs"]),
         "Missing/fresh-process working coverage")
    for item,receipt in zip(schedule["runs"],state["runs"]):
        need(receipt["status"]=="completed" and receipt["exit_code"]==0 and
             receipt["measured_results"]==80 and receipt["skipped_results"]==0 and
             receipt["result"]==item["result"] and sha(item["result"])==receipt["jsonl_sha256"],
             "Working raw output receipt changed or incomplete")
    wanted_pairs=[(schedule["runs"][i-1]["id"],schedule["runs"][j-1]["id"]) for i,j in PAIRS]
    need(analysis.get("status")=="verified_completed_series" and
         analysis.get("analyzer_sha256")==work["analyzer"]["sha256"] and
         analysis["config"]["sha256"]==work["schedule"]["sha256"] and
         analysis["receipts"]["sha256"]==review["receipts"]["sha256"] and
         [(x["baseline"],x["candidate"]) for x in analysis["pairs"]]==wanted_pairs and
         analysis["drift"]["baseline"]==schedule["runs"][0]["id"] and
         analysis["drift"]["candidate"]==schedule["runs"][6]["id"],"Working analysis linkage/pairs incomplete")
    return work,dict(review=pin(review_path),plan=review["plan"],receipts=review["receipts"],analysis=review["analysis"])
def model_and_smoke(inputs,parents):
    """Future root preparation hashes inputs serially, never loads a model."""
    manifest=parents["model-manifest"];artifact=manifest["artifacts"][0]
    need(manifest["full_sha_verified"] is True and len(manifest["artifacts"])==1 and
         manifest["repository"]=="tencent/Hy-MT3-30B-A3B-GGUF" and
         manifest["revision"]=="f42e8581c94e4d1b2259d6171fa199a7fae56edd" and
         artifact["bytes"]==19502694048 and artifact["sha256"]==HY_SHA,"Official Q4 identity changed")
    model=checked(artifact,small=False)
    native=parents["research-native-manifest"];built=parents["research-build-receipt"]
    need(built["compile_returncode"]==0 and built["library"]==native["library"],"Research native build missing")
    libraries=[dict(path=built["library"],bytes=built["bytes"],sha256=built["sha256"]),native["native_control_library"]]
    for row in libraries:checked(row,small=False)
    smoke_path=checked(inputs["native_smoke"]);rows=[json.loads(line) for line in smoke_path.read_text().splitlines() if line.strip()]
    meta=next((x for x in rows if x.get("type")=="metadata"),{})
    need(rows and rows[-1].get("type")=="completed" and rows[-1].get("two_engine_check") is True and
         not any(x.get("passed") is False for x in rows) and
         meta.get("model",{}).get("sha256_actual")==HY_SHA and meta.get("library_sha256")==built["sha256"],
         "Retained actual two-engine smoke no longer binds these inputs")
    return dict(model=dict(path=str(model.resolve()),bytes=artifact["bytes"],sha256=HY_SHA),
                libraries=libraries,native_smoke=inputs["native_smoke"],full_model_sha_verified_now=True)
def main():
    ap=argparse.ArgumentParser(description=__doc__);sub=ap.add_subparsers(dest="command",required=True)
    q=sub.add_parser("describe");q.add_argument("--profile",choices=list(PROFILE_IDS),required=True)
    q=sub.add_parser("prepare");q.add_argument("--phase",choices=["working80","final100"],required=True)
    q.add_argument("--decision",type=P,required=True);q.add_argument("--bn-verification",type=P,required=True)
    q.add_argument("--output",type=P,required=True);q.add_argument("--verify-large-inputs",action="store_true",required=True)
    a=ap.parse_args();need(P(__file__).resolve()==HERE/"finalist_schedule.py","Use the frozen helper path")
    inputs,parents=parent_inputs()
    profile=a.profile if a.command=="describe" else read(a.decision).get("profile")
    bn,candidates,contract,fingerprint=profile_contract(profile,parents)
    if a.command=="describe":
        print(json.dumps(dict(profile=contract,profile_fingerprint_sha256=fingerprint,builder_sha256=sha(__file__),
                              parent_inputs_sha256=INPUTS_SHA,corpus_manifest_sha256=CORPUS_SHA,admitted=False),indent=2));return
    need(platform.system()=="Darwin" and subprocess.check_output(["/usr/sbin/sysctl","-n","machdep.cpu.brand_string"],
         text=True,timeout=10).strip()=="Apple M1 Max","M1 Max only")
    output=a.output.resolve()
    need(output.parent==BASE and output.name.startswith("e10-hy30-finalist-"+a.phase+"-") and
         not output.exists(),"Fresh direct owned phase output required")
    decision,decision_pin,decision_time=root_decision(a.decision,a.phase,inputs,fingerprint)
    previous=None;working_link=None
    if a.phase=="final100":previous,working_link=working_gate(decision,fingerprint)
    bn_pin=fresh_bn(a.bn_verification,decision_time,inputs,parents)
    integrity=model_and_smoke(inputs,parents)
    # First dataset read happens after all phase gates, especially final100 admission.
    corpus_manifest=parents["corpus-manifest"];name="working.json" if a.phase=="working80" else "all.json"
    corpus_source=checked(corpus_manifest["files"][name]);raw=corpus_source.read_bytes();corpus=json.loads(raw)
    cases=corpus["cases"];ids=[x["id"] for x in cases];count=80 if a.phase=="working80" else 100
    need(len(cases)==len(set(ids))==count and all(x["target"] in ("ru","en") and
         isinstance(x["text"],str) and x["text"].strip() for x in cases),"Wrong exact corpus shape")
    need(sum(x["target"]=="ru" for x in cases)==count//2 and "mtp-synthetic_long_ru" not in ids,
         "Balanced ordinary-only working/final corpus required")
    if previous:
        working=read(previous["corpus"]["path"])["cases"];by_id={x["id"]:x for x in cases}
        need(len(working)==80 and all(by_id.get(x["id"])==x for x in working),"Working80 changed in final100")
        cohorts=dict(working=[x["id"] for x in working],new_heldout=[x for x in ids if x not in {y["id"] for y in working}])
        need(len(cohorts["new_heldout"])==20,"Need exactly20 prospective heldout examples")
    else:cohorts=dict(working=ids,new_heldout_not_opened=True)
    output.mkdir();copied=output/"inputs";copied.mkdir()
    for name,row in inputs["parents"].items():
        (copied/(name+".json")).write_bytes(P(row["snapshot"]).read_bytes())
    (copied/"parent-inputs.json").write_bytes(INPUTS.read_bytes())
    (copied/"decision.json").write_bytes(P(decision_pin["path"]).read_bytes())
    (copied/"bn-verification.json").write_bytes(P(bn_pin["path"]).read_bytes())
    corpus_path=output/"corpus.json";corpus_path.write_bytes(raw)
    config=dict(cwd=parents["screen-greedy-schedule"]["cwd"],
                environment=parents["screen-greedy-schedule"]["environment"],runs=[])
    seed_base=10040 if a.phase=="working80" else 10050
    for i,(role,pair) in enumerate(PATTERN,1):
        template_row=bn if role=="bn" else candidates[pair-1] if len(candidates)==3 else candidates[0]
        row=copy.deepcopy(template_row);identifier="e10-hy30-"+a.phase+"-%02d-"%i+role
        result=output/(identifier+".jsonl")
        for flag,value in (("--label",identifier),("--output",result),("--corpus",corpus_path),("--order-seed",seed_base+pair)):
            replace(row["argv"],flag,value)
        if role=="bn":replace(row["argv"],"--manifest",P(bn_pin["path"]))
        row.update(id=identifier,result=str(result),expected_ids=ids,expected_passes=1,allowed_skips={},
                   variant="accepted-bn-index9b-mlx-mtp2" if role=="bn" else "hy30-finalist-"+profile,
                   role=role,pair_slot=pair,sampling_seed=None if role=="bn" else int(option(row["argv"],"--sampling-seed")))
        config["runs"].append(row)
    schedule=output/"schedule.json";save(schedule,config)
    py=config["runs"][0]["argv"][0];prefix=[py,"-S","-B"];benchdir=ROOT/"scripts/research/mac-index-runtime"
    run_argv=prefix+[str(benchdir/"run_series.py"),"--config",str(schedule),"--output-dir",str(output/"receipts")]
    analysis_argv=prefix+[str(benchdir/"analyze_series.py"),"--config",str(schedule),"--receipts",
        str(output/"receipts/state.json"),"--output",str(output/"analysis.json"),"--drift",
        config["runs"][0]["id"]+":"+config["runs"][6]["id"]]
    for left,right in PAIRS:analysis_argv+=["--pair",config["runs"][left-1]["id"]+":"+config["runs"][right-1]["id"]]
    plan=dict(schema="kat.hy30.finalist-plan.v1",status="PREPARED_NOT_EXECUTED",phase=a.phase,created_unix=time.time(),
        builder=pin(__file__),decision=decision_pin,parent_inputs=pin(INPUTS),profile=contract,
        profile_fingerprint_sha256=fingerprint,corpus_manifest_sha256=CORPUS_SHA,corpus=pin(corpus_path),
        source_corpus=corpus_manifest["files"]["working.json" if a.phase=="working80" else "all.json"],
        cohorts=cohorts,count=count,fresh_bn=bn_pin,integrity=integrity,working_admission=working_link,
        schedule=pin(schedule),runner=inputs["helpers"]["scripts/research/mac-index-runtime/run_series.py"],
        analyzer=inputs["helpers"]["scripts/research/mac-index-runtime/analyze_series.py"],
        copied_inputs={p.name:pin(p) for p in copied.iterdir() if p.is_file()},
        commands=dict(run=run_argv,analyze=analysis_argv,environment=config["environment"],cwd=str(ROOT)),
        pairs=PAIRS,drift=[1,7],fresh_processes=7,paired_requests_per_arm=count*3,
        criteria=dict(absolute_drift_percent=5,critical_regressions=0),
        limits=["Complete raw JSONL answers; zero skips; no best seed or case exclusions",
                "Sampled profile uses one predetermined seed per pair; not three repeats of one fixed seed",
                "Nearest-rank quantiles; thermal/load/warmup and process-memory scope remain inherited",
                "Model/runtime comparison; not model-only or runtime-only attribution",
                "Final100 and new20 require separate semantic review; no automatic product admission"])
    save(output/"plan.json",plan)
    print(json.dumps(dict(status=plan["status"],plan=str(output/"plan.json"),schedule=str(schedule),
                          count=count,profile_fingerprint_sha256=fingerprint),indent=2))
if __name__=="__main__":main()
