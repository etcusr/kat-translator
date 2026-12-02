#!/usr/bin/env python3
"""E06 thin adapter around the frozen E05 host schema; run/fixtures are root-scheduled heavy actions."""
import argparse, copy, hashlib, importlib.util, json, math, os, pathlib, plistlib, re, subprocess, time
P=pathlib.Path
ROOT=P(__file__).resolve().parents[3]
BASE=ROOT/".build/translation-continuation-2026-12-01"
PARENT=P.home()/"Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3"
OLD_HOST=PARENT/"e05-20261201-r1"
E05=ROOT/"scripts/research/mac-index-runtime/e05_prepare_app_host.py"
E05_SHA="9c328a243ca5e308d9b203cdb141f9f7cbbe85c7113041312c5566366b52c936"
CORPUS=ROOT/"scripts/research/mac-index-runtime/ct2_e06_directions_corpus.json"
CORPUS_SHA="2688770bf149a312e84ccb6de3826ab0ae54565c8c44ac02b5d46be8de647ee1"
MANIFEST=BASE/"e04a-cpu/model-pins.json"
MANIFEST_SHA="d8aa3fd52f44f227d3fde0990e4dd36b760b4e4c7ee687c8a57438089f868f98"
CATALOG=ROOT/"assets/catalogs/opus-direction-packages.json"
CATALOG_SHA="72190e6d32507aee7a1a50465497f63ba72cd581fa2026a18ee19876ee221214"
PREFIX="MacRuntimeTests/OpusGPUIntegrationTests/"
MEASURED=PREFIX+"testRealDirectionResidencyMeasuredBlock"
FUNCTIONAL=[PREFIX+"testRealDirectionResidencyLifecycle",PREFIX+"testRealDirectionResidencyQueuedCancelRecovery"] + [
    "MacRuntimeTests/OpusRoutingTests/"+name for name in (
        "testSwitchingRoutesTranslationAndUnloadsPreviousEngine",
        "testDirectionLRURetainsPreparedOutputsAndNeverCreatesThirdContext",
        "testFailedPreparationDoesNotBecomeAHitOrDestroyUnrelatedWarmDirection",
        "testDirectionIdentityChangesCannotReuseStalePreparedWeights",
        "testPressureKeepsActiveOutputAndTrimsSpareThenIdleContextWithoutCancellation",
        "testCoalescedWarningThenNormalStillTrimsIdleCache",
        "testDirectionOwnerDefaultsAndPressureSubscriptionReleaseWithoutWeights",
        "testCatalogDirectionLeaseForwardsReadyAndUnloadsOnModelSwitch",
        "testPendingCancellationRejectsOutputAndAllowsTheNextSubmission")]

def require(ok,message):
    if not ok: raise RuntimeError(message)
def read(p): return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""): h.update(chunk)
    return h.hexdigest()
def rec(p):
    p=P(p).resolve()
    return dict(path=str(p),bytes=p.stat().st_size,sha256=sha(p))
def verify(r):
    p=P(r["path"])
    require(p.is_file() and p.stat().st_size==r["bytes"] and sha(p)==r["sha256"],"Changed input "+str(p))
def save_new(p,value):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    with p.open("x") as f:f.write(json.dumps(value,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
def state_save(p,value):
    tmp=P(str(p)+".tmp");tmp.write_text(json.dumps(value,ensure_ascii=False,indent=2,allow_nan=False)+"\n");tmp.replace(p)
def guard():
    require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
    require(sha(E05)==E05_SHA,"Frozen E05 helper changed")
def child(path):
    path=P(path).expanduser().resolve()
    require(path.parent==PARENT and path.name.startswith("e05-e06-"),"Use a fresh e05-e06-* direct child of the accepted parent")
    return path
def template(a):
    guard()
    source=BASE/"e05-app-host-prep/template-v2.json"
    value=read(source)
    require(value["schema"]=="kat.e05.app-host-template.v1","Unexpected parent schema")
    value.update(tests=[MEASURED]+FUNCTIONAL,status="E06_source_template_not_frozen",
        e06_scope="Actual Swift capacity1/2; E05 host/resource schema retained without modifying its helper",
        e06_parent_template=rec(source),e06_adapter=rec(__file__),
        e06_corpus=dict(path=str(CORPUS),sha256=CORPUS_SHA))
    save_new(a.output,value)

def fixtures(a):
    guard();host=child(a.host_root)
    require((host/"preparation.json").is_file(),"Prepare the fresh host first")
    require(sha(MANIFEST)==MANIFEST_SHA and sha(CATALOG)==CATALOG_SHA,"Fixture metadata drift")
    out=host/"public-fixtures";require(not out.exists(),"Fresh fixture directory required");out.mkdir()
    packages=out/"TranslationPackages";packages.mkdir()
    manifest={r["path"]:r for r in read(MANIFEST)["artifacts"]}
    catalog=read(CATALOG)
    state=dict(status="preparing",started=time.time(),manifest=rec(MANIFEST),catalog=rec(CATALOG),
        files=[],receipts=[],model_scope="Exact public research artifacts; no user Application Support or downloads")
    statepath=out/"manifest.json"
    try:
        for direction in ("en-es","cat_oci_spa-en","zle-de"):
            package=next(x for x in catalog if x["direction"]==direction)
            target=packages/package["id"]
            reused=direction=="zle-de"
            if reused:
                old=OLD_HOST/"public-fixtures/TranslationPackages"/package["id"]
                require(old.is_dir(),"Missing retained public RU-DE fixture")
                target.symlink_to(old,target_is_directory=True)
            else: target.mkdir()
            for part in package["parts"]:
                source=ROOT/("model-store/research/opus-pairs/"+part["path"])
                pin=manifest[str(source.relative_to(ROOT))]
                require(pin["bytes"]==part["byteCount"] and pin["sha256"]==part["sha256"],"Catalog/manifest disagreement")
                destination=target/part["path"]
                if not reused:
                    require(source.stat().st_size==pin["bytes"] and sha(source)==pin["sha256"],"Changed public source")
                    destination.parent.mkdir(parents=True,exist_ok=True)
                    subprocess.run(["/bin/cp","-c",str(source),str(destination)],check=True)
                require(destination.stat().st_size==pin["bytes"] and sha(destination)==pin["sha256"],"Changed fixture")
                state["files"].append(dict(path=str(destination),bytes=pin["bytes"],sha256=pin["sha256"],
                    mode="retained_public_copy_read_only" if reused else "fresh_APFS_clone",source=str(source)))
                state_save(statepath,state)
            receipt=target/"receipt.json"
            if not reused:
                save_new(receipt,dict(schema=1,packageID=package["id"],research_fixture=True,
                    scope="Exact catalog parts verified externally; not installation/download acceptance",
                    parts=[dict(path=x["path"],bytes=x["byteCount"],sha256=x["sha256"]) for x in package["parts"]]))
            state["receipts"].append(rec(receipt))
        require(len(state["files"])==15 and sum(x["mode"]=="fresh_APFS_clone" for x in state["files"])==10,"Fixture coverage")
        state.update(status="completed",finished=time.time(),directions_root=str(packages),
            big_reused_read_only=str(OLD_HOST/"public-fixtures/opus-big"))
    except BaseException as e:
        state.update(status="failed",finished=time.time(),error=str(e));raise
    finally: state_save(statepath,state)
    print(json.dumps(dict(output=str(statepath),cloned_files=10,reused_files=5)))

def target_of(x):
    targets=[t for config in x.get("TestConfigurations",[]) for t in config.get("TestTargets",[])
             if t.get("BlueprintName")=="MacRuntimeTests" or t.get("TargetName")=="MacRuntimeTests"]
    if not x.get("TestConfigurations"): targets=[x["MacRuntimeTests"]]
    require(len(targets)==1,"One exact runtime test target required")
    return targets[0]

def bundled_runtime_policy(target, resource_receipt):
    app=P(target["TestHostPath"])
    require(app.is_absolute() and "__" not in str(app),"An actual absolute test host path is required")
    framework=app/"Contents/Frameworks"
    native=framework/"OpusRuntime.framework/OpusRuntime"
    require(native.resolve().is_relative_to(framework.resolve()),"Embedded native must remain inside app Frameworks")
    receipt=read(resource_receipt["path"])
    expected=receipt["files"]["Frameworks/OpusRuntime.framework/OpusRuntime"]
    require(sha(native)==expected,"Embedded native differs from sealed resource receipt")
    return dict(schema=1,reason="r1 dyld selected a build-products symlink into Downloads and stalled before XCTest connection; use the already sealed embedded native",
        framework_root=str(framework),native=rec(native),resource_receipt=resource_receipt,
        first_search_path=str(framework),dyld_print_libraries=True,
        changes_scope="xctestrun runtime lookup only; no app/source/signature/TCC/permission changes")

def apply_bundled_runtime_policy(target, policy):
    first=policy["first_search_path"]
    for key in ("EnvironmentVariables","TestingEnvironmentVariables"):
        env=target.setdefault(key,{})
        for name in ("DYLD_FRAMEWORK_PATH","DYLD_LIBRARY_PATH"):
            prior=env.get(name,"")
            env[name]=first+(":"+prior if prior else "")
        env["DYLD_PRINT_LIBRARIES"]="1"

def dyld_native_evidence(log, app_pid, policy):
    lines=[line for line in log.splitlines() if "dyld[" in line and "OpusRuntime.framework/" in line]
    pattern=re.compile(r"dyld\[(\d+)\]:\s+(?:<[^>]+>\s+)?(/.+?/OpusRuntime\.framework/(?:Versions/[^/]+/)?OpusRuntime)\s*$")
    matches=[];unparsed=[]
    for line in lines:
        match=pattern.search(line)
        if match:
            matches.append(dict(pid=int(match.group(1)),path=match.group(2),line=line))
        else:unparsed.append(line)
    selected=[item for item in matches if item["pid"]==app_pid]
    expected=P(policy["native"]["path"]).resolve()
    verified=bool(selected) and not unparsed and all(P(item["path"]).resolve()==expected for item in selected)
    return dict(status="verified_embedded_native" if verified else "unverified_not_pass",
        app_pid=app_pid,expected_path=str(expected),loaded=selected,all_opus_lines=lines,
        unparsed=unparsed,scope="Actual DYLD_PRINT_LIBRARIES output for this app PID; no inferred path PASS")

def schedule(a):
    guard();launch=read(a.sealed_launch);prepared=read(launch["prepared"]["path"])
    verify(launch["prepared"]);verify(launch["xctestrun"]);verify(launch["resource_receipt"])
    host=child(prepared["host_root"])
    require(sha(CORPUS)==CORPUS_SHA,"Frozen four-turn corpus changed")
    fixture=read(a.fixtures_manifest)
    require(fixture["status"]=="completed" and P(fixture["directions_root"]).is_relative_to(host),"Fresh E06 fixtures required")
    out=a.output.resolve()
    require(out.parent==host and out.name.startswith("e05-e06-") and not out.exists(),"Fresh E06 child schedule required")
    out.mkdir()
    frozen=out/"corpus.json";frozen.write_bytes(CORPUS.read_bytes())
    original=plistlib.loads(P(launch["xctestrun"]["path"]).read_bytes())
    policy=bundled_runtime_policy(target_of(original),launch["resource_receipt"])
    result_tag=out.name[len("e05-e06-series-"):] if out.name.startswith("e05-e06-series-") else out.name
    require(re.fullmatch(r"[A-Za-z0-9._-]+",result_tag) is not None,"Invalid unique result tag")
    runs=[]
    definitions=[("functional",None,FUNCTIONAL)]+[(f"block-{i+1:02d}",capacity,[MEASURED])
        for i,capacity in enumerate((1,2,2,1,1,2,1))]
    for identifier,capacity,tests in definitions:
        x=copy.deepcopy(original);target=target_of(x)
        env=dict(KAT_E06_APP_TEST="1",KAT_E06_CORPUS_PATH=str(frozen),KAT_E06_CORPUS_SHA256=CORPUS_SHA,
                 KAT_E06_BLOCK_ID=identifier,KAT_OPUS_DIRECTIONS_TEST="1",
                 KAT_OPUS_DIRECTIONS_PATH=fixture["directions_root"],OT_MT_MEMORY_TRACE="0")
        if capacity is not None:env["KAT_E06_CAPACITY"]=str(capacity)
        for key in ("EnvironmentVariables","TestingEnvironmentVariables"):
            target.setdefault(key,{}).update(env)
        apply_bundled_runtime_policy(target,policy)
        target["OnlyTestIdentifiers"]=[v.split("/",1)[1] for v in tests]
        path=out/(identifier+".xctestrun");path.write_bytes(plistlib.dumps(x))
        result=host/("E06-"+result_tag+"-"+identifier+".xcresult")
        require(not result.exists(),"Previous result must be preserved")
        argv=list(launch["argv"])
        argv[argv.index("-xctestrun")+1]=str(path)
        argv[argv.index("-resultBundlePath")+1]=str(result)
        runs.append(dict(id=identifier,capacity=capacity,tests=tests,xctestrun=rec(path),
            result_bundle=str(result),argv=argv,environment=launch["environment"]))
    value=dict(schema=1,status="prepared_not_run",host_root=str(host),prepared=launch["prepared"],
        parent_launch=rec(a.sealed_launch),fixtures=rec(a.fixtures_manifest),corpus=rec(frozen),adapter=rec(__file__),
        runs=runs,runtime_loading_policy=policy,result_tag=result_tag,pair_indices=[[0,1],[3,2],[4,5]],drift_indices=[0,6],
        measured_blocks=7,measured_per_block=40,paired_per_variant=120,total_measured=280,
        warmup_conditioning=42,source_scope="Same E05 CPU4.6 native sections/weights and actual new Swift store; capacity1/2 factor",
        memory_scope="Hosted Mac app process with this MT fixture; no ASR/TTS; worker absent, metrics not additive",
        limits="System normal notification allowed; real pressure trimming or cache/load-proof failure preserves and invalidates the block. No selected reruns.")
    save_new(out/"schedule.json",value)
    print(json.dumps(dict(schedule=str(out/"schedule.json"),root_execute=["python3","-B",str(P(__file__)),"run","--schedule",str(out/"schedule.json")])))

def source_check(schedule):
    prepared=read(schedule["prepared"]["path"]);verify(schedule["prepared"])
    verify(prepared["freeze"]);freeze=read(prepared["freeze"]["path"])
    for name,digest in prepared["source_sha256"].items():
        require(sha(P(prepared["source_root"])/name)==digest,"Copied source changed "+name)
    for name,r in prepared["settings"].items():
        require(sha(P(prepared["source_root"])/name)==r["sha256"],"Copied setting changed "+name)
    for r in freeze["overlays"].values():verify(r)
    return dict(source_sha256=prepared["source_sha256"],settings=prepared["settings"])
def fixture_check(schedule):
    verify(schedule["fixtures"]);value=read(schedule["fixtures"]["path"])
    for r in value["files"]+value["receipts"]:verify(r)
    return dict(files=len(value["files"]),receipts=len(value["receipts"]),sha256=sha(schedule["fixtures"]["path"]))
def rows_in(log):
    result=[]
    for line in log.splitlines():
        marker="E06_APP_JSON "
        if marker in line: result.append(json.loads(line.split(marker,1)[1]))
    return result
def run(a):
    guard();s=read(a.schedule);out=a.schedule.resolve().parent
    verify(s["adapter"]);verify(s["corpus"]);verify(s["parent_launch"])
    verify(s["runtime_loading_policy"]["native"]);verify(s["runtime_loading_policy"]["resource_receipt"])
    statepath=out/"state.json";require(not statepath.exists(),"Fresh prepared schedule only")
    state=dict(status="preflight",started=time.time(),schedule=rec(a.schedule),runs=[])
    state_save(statepath,state)
    try:
        state["source_before"]=source_check(s);state["fixtures_before"]=fixture_check(s);state_save(statepath,state)
        pids=[];blocks=[];outputs={}
        for spec in s["runs"]:
            verify(spec["xctestrun"])
            require(not P(spec["result_bundle"]).exists(),"Result bundle exists")
            entry=dict(id=spec["id"],capacity=spec["capacity"],started=time.time(),status="running")
            state["runs"].append(entry);state["status"]="running";state_save(statepath,state)
            log=out/(spec["id"]+".log")
            with log.open("x") as stream:
                proc=subprocess.Popen(spec["argv"],cwd=ROOT,env=dict(os.environ,**spec["environment"]),
                    stdout=stream,stderr=subprocess.STDOUT,start_new_session=True)
                entry["pid"]=proc.pid;state_save(statepath,state)
                try:code=proc.wait(timeout=1200)
                except BaseException:
                    import signal
                    os.killpg(proc.pid,signal.SIGTERM)
                    try:proc.wait(timeout=5)
                    except subprocess.TimeoutExpired:os.killpg(proc.pid,signal.SIGKILL);proc.wait()
                    raise
            entry.update(exit_code=code,log=rec(log),finished=time.time())
            rows=rows_in(log.read_text());save_new(out/(spec["id"]+"-rows.json"),rows)
            summary_argv=["/usr/bin/xcrun","xcresulttool","get","test-results","summary","--path",spec["result_bundle"]]
            summary_result=subprocess.run(summary_argv,cwd=ROOT,env=dict(os.environ,**spec["environment"]),capture_output=True,text=True,timeout=120)
            summary_path=out/(spec["id"]+"-xcresult-summary.json")
            with summary_path.open("x") as stream:stream.write(summary_result.stdout)
            with (out/(spec["id"]+"-xcresult-summary.stderr")).open("x") as stream:stream.write(summary_result.stderr)
            entry.update(xcresult_summary=rec(summary_path),summary_argv=summary_argv,summary_exit_code=summary_result.returncode)
            state_save(statepath,state)
            require(summary_result.returncode==0,"Cannot verify selected XCTest result counts")
            test_summary=json.loads(summary_result.stdout)
            expected_tests=11 if spec["capacity"] is None else 1
            require(test_summary.get("totalTestCount")==expected_tests and test_summary.get("passedTests")==expected_tests
                    and test_summary.get("failedTests")==0 and test_summary.get("skippedTests")==0,
                    "Selected XCTest count/pass/failure/skip gate failed")
            require(code==0,"XCTest failure; keep this block and stop")
            observed_pids={x["pid"] for x in rows if x.get("type") in ("metadata","functional_completed","queued_cancel_completed")}
            require(len(observed_pids)==1,"A single actual app PID is required for runtime path evidence")
            observed_pid=next(iter(observed_pids))
            entry["runtime_loading"]=dyld_native_evidence(log.read_text(),observed_pid,s["runtime_loading_policy"])
            entry["app_pid"]=observed_pid;state_save(statepath,state)
            require(entry["runtime_loading"]["status"]=="verified_embedded_native",
                "Actual dyld native path is unverified; preserve logs for explicit diagnosis")
            if spec["capacity"] is None:
                require(sum(x["type"]=="functional_completed" for x in rows)==1,"Missing real lifecycle completion")
                require(sum(x["type"]=="queued_cancel_completed" for x in rows)==1,"Missing queued-cancel completion")
            else:
                meta=[x for x in rows if x["type"]=="metadata"]
                complete=[x for x in rows if x["type"]=="completed"]
                measured=[x for x in rows if x.get("phase")=="measurement"]
                require(len(meta)==len(complete)==1 and len(measured)==40,"Missing/duplicate selected results or skip")
                require(complete[0]["measured"]==40 and complete[0]["warmup"]==2 and complete[0]["conditioning"]==4,"Wrong block counts")
                pid=meta[0]["pid"];require(pid not in pids,"App process reused across blocks");pids.append(pid)
                ids=[c["id"] for c in read(s["corpus"]["path"])["cases"]]
                require([x["id"] for x in measured]==ids*10,"Measured order changed")
                for x in measured:
                    require(x["code"]==0 and x["output"] and x["capacity"]==spec["capacity"],"Invalid request")
                    require(x["app_pid"]==pid and x["worker_pid"] is None,"Wrong process scope")
                    require(x["prepare_success_delta"]==(1 if spec["capacity"]==1 else 0),"Prepare proof changed")
                    require(x["cache_hit_delta"]==(0 if spec["capacity"]==1 else 1),"Cache proof changed")
                    require(x["cache_after"]["liveContexts"]==spec["capacity"],"Resident bound changed")
                    require(x["cache_after"]["pressureState"]=="normal","Non-normal pressure")
                    require(all(v["thermalState"]<2 for v in x["memory_samples"]),"Thermal invalid")
                    if x["id"] in outputs:require(outputs[x["id"]]==x["output"],"Output changed across capacities")
                    else:outputs[x["id"]]=x["output"]
                blocks.append(measured);entry["app_pid"]=pid
            entry["status"]="completed";state_save(statepath,state)
        def delta(a,b):
            return 100*(sum(x["full_request_seconds"] for x in b)/sum(x["full_request_seconds"] for x in a)-1)
        state["pair_deltas_percent"]=[delta(blocks[a],blocks[b]) for a,b in s["pair_indices"]]
        state["drift_percent"]=delta(blocks[0],blocks[-1])
        state["source_after"]=source_check(s);state["fixtures_after"]=fixture_check(s)
        state.update(status="completed",finished=time.time(),decision="Review raw outputs, drift, sampled hosted-app memory and lifecycle; no automatic adoption")
    except BaseException as error:
        state.update(status="failed",finished=time.time(),error=str(error),error_type=type(error).__name__)
        raise
    finally:state_save(statepath,state)
    print(json.dumps(dict(status=state["status"],pairs=state.get("pair_deltas_percent"),drift=state.get("drift_percent"))))

def main():
    p=argparse.ArgumentParser(description=__doc__);sub=p.add_subparsers(dest="action",required=True)
    q=sub.add_parser("template");q.add_argument("--output",type=P,required=True)
    q=sub.add_parser("fixtures");q.add_argument("--host-root",type=P,required=True)
    q=sub.add_parser("schedule");q.add_argument("--sealed-launch",type=P,required=True);q.add_argument("--fixtures-manifest",type=P,required=True);q.add_argument("--output",type=P,required=True)
    q=sub.add_parser("run");q.add_argument("--schedule",type=P,required=True)
    args=p.parse_args();globals()[args.action](args)
if __name__=="__main__":main()
