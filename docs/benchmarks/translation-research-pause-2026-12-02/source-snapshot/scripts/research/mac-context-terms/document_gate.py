#!/usr/bin/env python3
"""Prepare/run a separate Bn long-document admission screen on the real Swift planner.

Preparation never compiles, imports ML packages, loads/downloads weights, or touches app data.
Run explicitly later on M1 Max; it uses only provided runtime/worker/research weights.
The old corpus_runner/runner and prior glossary experiment remain unchanged.
"""
import argparse,contextlib,hashlib,importlib,importlib.metadata,json,os,platform,random,re,select,shutil,signal,subprocess,sys,time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
HERE=Path(__file__).resolve().parent
SUFFIX="<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
SOURCES=[
 "scripts/research/mac-context-terms/DocumentGatePlanner.swift",
 "shared/packages/OfflineCore/Sources/OfflineCore/TranslationChunks.swift",
 "shared/packages/OfflineCore/Sources/OfflineCore/TextSegments.swift",
 "shared/packages/OfflineCore/Sources/OfflineCore/TranslationPreflight.swift",
 "shared/packages/OfflineCore/Sources/OfflineCore/TranslationProgress.swift"]
CONTEXT=[
 "apps/macos/MLXTranslationBackend.swift",
 "shared/packages/OfflineCore/Sources/OfflineCore/TranslationModel.swift",
 "scripts/research/mac-context-terms/corpus_runner.py",
 "scripts/research/mac-context-terms/runner.py",
 "scripts/research/mac-index-runtime/bench.py","scripts/research/mac-index-runtime/opus_bench.py",
 "shared/native/IndexMLX/index_mlx.py","Dependencies/index-mlx.lock.json"]
WARM=[
 dict(id="control-ru-en",source="ru",target="en",text="Поезд отправляется завтра в 07:45. Не забудьте билет."),
 dict(id="control-en-ru",source="en",target="ru",text="The library opens on Monday at ten. Please keep the receipt.")]
def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def artifact(path):
    p=Path(path).resolve();return dict(path=str(p),bytes=p.stat().st_size,sha256=sha(p))
def save(path,data):
    with path.open("x") as f:json.dump(data,f,ensure_ascii=False,indent=2);f.write("\n")
def require(value,message):
    if not value:raise RuntimeError(message)
def host():
    require(platform.system()=="Darwin" and platform.machine()=="arm64","M1 Max only")
    brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
    require(brand=="Apple M1 Max","Wrong host: "+brand)
    return brand
def prefix(target):
    return "<|im_start|>user\n请将以下文本翻译为"+{"en":"英语","ru":"俄语"}[target]+"，直接输出翻译结果，不要进行任何解释。\n\n"
def input_checks(case):
    require(re.fullmatch(r"[A-Za-z0-9._-]+",case["id"]) is not None,"Unsafe case ID")
    require((case["source"],case["target"]) in (("ru","en"),("en","ru")),"Only RU/EN gate")
    require(case["layout"] in ("text","ocr"),"Invalid document layout")
    require(case["blocks"] and all(isinstance(x,str) and x.strip() for x in case["blocks"]),"Nonempty original blocks required")
BUILD=r'''#!/usr/bin/env python3
import hashlib,json,os,platform,subprocess
from pathlib import Path
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
out=Path(__file__).resolve().parent;p=json.loads((out/"plan.json").read_text())
assert platform.system()=="Darwin" and subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
for x in p["planner_sources"]:
    assert sha(x["frozen_path"])==x["sha256"],x
binary=Path(p["swift_planner"])
assert not binary.exists(),"Do not overwrite a retained planner"
env=os.environ.copy();env["DEVELOPER_DIR"]="/Applications/Xcode.app/Contents/Developer"
result=subprocess.run(p["planner_compile_argv"],env=env,check=True)
with (out/"planner-build-receipt.json").open("x") as f:
    json.dump(dict(status="compiled",binary=str(binary),sha256=sha(binary),
        source_sha256={x["relative"]:x["sha256"] for x in p["planner_sources"]},
        argv=p["planner_compile_argv"]),f,indent=2);f.write("\n")
'''
def prepare(a):
    brand=host()
    out=a.output_root.resolve();out.relative_to((ROOT/".build").resolve())
    require(not out.exists(),"Fresh output directory required")
    runtime=a.runtime.resolve();worker=a.worker.resolve();model=a.model.resolve();metrics=a.metrics.resolve()
    python=a.python.resolve();require(python.is_file() and python.name=="python3.11","Explicit standalone Python3.11 required")
    require(runtime.is_dir() and worker.is_dir() and model.is_dir() and metrics.is_file(),"Explicit runtime/worker/model/metrics paths must exist")
    require((ROOT/"model-store/research").resolve() in model.parents,"Use public research weights, never personal model storage")
    for package in ("mlx","mlx_metal"):
        paths=list(runtime.glob(package+"-*.dist-info/METADATA"))
        require(len(paths)==1 and "\nVersion: 0.32.5\n" in "\n"+paths[0].read_text(),"Bn MLX/MLX-metal 0.32.5 metadata required")
    accepted=json.loads(a.bn_manifest.read_text())
    require(accepted.get("status")=="PASS" and accepted.get("Bn")=="Index9B / MLX0.32.5 / MTP2","Accepted Bn record required")
    known_input=json.loads(a.known_corpus.read_text())
    wanted=a.known_ids.split(",");known=[]
    for cid in wanted:
        matches=[x for x in known_input["cases"] if x["id"]==cid]
        require(len(matches)==1,"Unknown/duplicate historical case: "+cid)
        case=dict(matches[0],source="ru",target="en",cohort="known-prior-context-corpus",layout="text")
        known.append(case)
    fresh_input=json.loads(a.fresh_corpus.read_text())
    fresh=[dict(x,cohort="new-e10-document-screen") for x in fresh_input["cases"]]
    require(len({x["id"] for x in known+fresh})==len(known+fresh),"Known/fresh IDs overlap")
    old_texts={"\n\n".join(x["blocks"]) for x in known_input["cases"]}
    require(all("\n\n".join(x["blocks"]) not in old_texts for x in fresh),"Fresh corpus reuses a known document")
    for case in known+fresh:input_checks(case)
    require(a.repeats>=1,"Positive repeats required")
    binary=(a.swift_planner or out/"DocumentGatePlanner").resolve()
    require(binary.parent==out and not binary.exists(),"This preparation only owns a fresh planner in its output directory")
    pins=[dict(relative=x,**artifact(ROOT/x)) for x in SOURCES]
    contextual=[dict(relative=x,**artifact(ROOT/x)) for x in CONTEXT]+[artifact(Path(__file__))]
    out.mkdir(parents=True,exist_ok=False)
    for row in pins:
        target=out/"sources"/row["relative"];target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(row["path"],target);require(sha(target)==row["sha256"],"Source copy changed")
        row["frozen_path"]=str(target)
    save(out/"known-corpus.json",dict(origin=str(a.known_corpus.resolve()),origin_sha256=sha(a.known_corpus),cases=known))
    save(out/"fresh-corpus.json",dict(origin=str(a.fresh_corpus.resolve()),origin_sha256=sha(a.fresh_corpus),cases=fresh))
    allcases=known+fresh
    schedule=[]
    for repeat in range(1,a.repeats+1):
        ids=[x["id"] for x in allcases];random.Random(a.order_seed+repeat-1).shuffle(ids)
        schedule += [dict(case_id=cid,repeat=repeat) for cid in ids]
    plan=dict(schema=1,status="prepared_not_compiled_or_run",host=brand,
        runtime=str(runtime),worker=str(worker),model=str(model),metrics=artifact(metrics),python=artifact(python),
        run_environment=dict(PYTHONHOME=str(python.parent.parent),PYTHONNOUSERSITE="1",PYTHONDONTWRITEBYTECODE="1",PYTHONPATH=""),
        bn_manifest=artifact(a.bn_manifest),accepted_description=accepted["Bn"],
        known_corpus=artifact(out/"known-corpus.json"),fresh_corpus=artifact(out/"fresh-corpus.json"),
        planner_sources=pins,context_sources=contextual,swift_planner=str(binary),
        planner_compile_argv=["xcrun","swiftc","-O","-target","arm64-apple-macos15.0",*[x["frozen_path"] for x in pins],"-o",str(binary)],
        schedule=schedule,repeats=a.repeats,order_seed=a.order_seed,controls=WARM,
        hypothesis="Check current accepted product chunks for material document completeness/coherence/terminology errors before downloading NativeLong.",
        settings=dict(chunks=True,chunk_tokens=128,glossary=False,context=2048,prompt_cap=1536,mtp_depth=2),
        run_argv=[str(python),"-S","-B",str(Path(__file__).resolve()),"run","--plan",str(out/"plan.json")],
        criteria=dict(candidate_gate="Explicit review finds important remaining document errors; runtime failures are diagnosed separately.",
            no_auto_admission=True,review_before_candidate_outputs=True,absolute_control_drift_percent=5,
            fresh_cohort_separate=True,no_speed_gain_claim=True),
        limitations=["Research CLI executes unchanged production Swift planning/preflight/retry/joiner and real Bn worker; not a hosted app/UI test",
          "OCR mode replays recognized blocks; no OCR recognition or image layout scoring",
          "Existing corpus results were historical M3 measurements; this fresh M1 run is a separate gate",
          "Runtime/model full verification occurs only in the explicit run; preparation checks metadata and source pins"])
    save(out/"plan.json",plan)
    with (out/"build-planner.py").open("x") as f:f.write(BUILD)
    print(json.dumps(dict(status=plan["status"],plan=str(out/"plan.json"),build=[sys.executable,"-B",str(out/"build-planner.py")],run=plan["run_argv"])))
def runtime_inventory(path):
    items={str(p.relative_to(path)):{"bytes":p.stat().st_size,"sha256":sha(p)} for p in sorted(path.rglob("*")) if p.is_file()}
    digest=hashlib.sha256(json.dumps(items,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()).hexdigest()
    return items,digest
def run(a):
    host();plan=json.loads(a.plan.read_text());out=a.plan.resolve().parent
    require(not (out/"results.jsonl").exists(),"Immutable run outputs; prepare a new run directory")
    require(sys.version_info[:2]==(3,11) and str(Path(sys.executable).resolve())==plan["python"]["path"],"Use the explicitly pinned standalone Python3.11")
    for key in ("metrics","python","bn_manifest","known_corpus","fresh_corpus"):
        require(sha(plan[key]["path"])==plan[key]["sha256"],"Changed plan input: "+key)
    for row in plan["planner_sources"]:
        require(sha(row["frozen_path"])==row["sha256"] and sha(row["path"])==row["sha256"],"Current planner source changed")
    for row in plan["context_sources"]:
        require(sha(row["path"])==row["sha256"],"Current app/worker/harness source changed: "+row["path"])
    built=json.loads((out/"planner-build-receipt.json").read_text());binary=Path(plan["swift_planner"])
    require(built.get("status")=="compiled" and built["binary"]==str(binary) and sha(binary)==built["sha256"],"Real compiled Swift planner receipt missing/changed")
    require(built["source_sha256"]=={x["relative"]:x["sha256"] for x in plan["planner_sources"]},"Planner source receipt mismatch")
    accepted=json.loads(Path(plan["bn_manifest"]["path"]).read_text())
    expected={str((ROOT/x["path"]).resolve()):x for x in accepted["files"]}
    runtime=Path(plan["runtime"]);worker=Path(plan["worker"]);model=Path(plan["model"])
    stream=(out/"results.jsonl").open("x");engine=None;rows=[]
    def emit(row):
        stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush();rows.append(row)
    try:
        # Whole-package hashes are checked only during the explicitly scheduled run.
        inventory,actual=runtime_inventory(runtime);record=expected.get(str(runtime),{})
        require(record.get("inventory_sha256")==actual and record.get("file_count")==len(inventory),"Runtime inventory differs from accepted Bn")
        save(out/"runtime-inventory.json",inventory)
        model_pins=[]
        for f in sorted(model.iterdir()):
            if not f.is_file():continue
            row=artifact(f);ref=expected.get(str(f.resolve()))
            require(ref and ref.get("sha256")==row["sha256"],"Model artifact differs from accepted Bn: "+str(f));model_pins.append(row)
        for f in [worker/"index_mlx.py",Path(plan["metrics"]["path"]),ROOT/"Dependencies/index-mlx.lock.json"]:
            require(expected.get(str(f.resolve()),{}).get("sha256")==sha(f),"Worker/metrics/lock differs from Bn")
        for key in ("HF_HUB_OFFLINE","TRANSFORMERS_OFFLINE","HF_HUB_DISABLE_TELEMETRY"):os.environ[key]="1"
        os.environ["PYTHONDONTWRITEBYTECODE"]="1";os.environ["PYTHONNOUSERSITE"]="1"
        sys.path[:0]=[str(worker),str(runtime),str(ROOT/"scripts/research/mac-index-runtime")]
        from index_mlx import Engine
        import index_mlx,mlx.core as mx,bench
        from opus_bench import Metrics
        require(Path(index_mlx.__file__).resolve()==worker/"index_mlx.py","Wrong worker imported")
        require(runtime in Path(mx.__file__).resolve().parents,"Wrong MLX imported")
        versions={x:importlib.metadata.version(x) for x in ("mlx","mlx-metal")}
        require(versions=={"mlx":"0.32.5","mlx-metal":"0.32.5"},"Wrong MLX pair")
        require(all(prefix(x)==bench.prefix(x) for x in ("en","ru")) and SUFFIX==bench.SUFFIX,"Prompt differs from existing Bn harness")
        metrics=Metrics(Path(plan["metrics"]["path"]))
        emit(dict(type="metadata",plan_sha256=sha(a.plan),runtime_inventory_sha256=actual,model_pins=model_pins,
            worker=artifact(worker/"index_mlx.py"),planner=built,versions=versions,started=time.time(),
            note="Hashing warmed filesystem cache. This is a quality admission screen, not cold-load or relative speed evidence."))
        started=time.perf_counter()
        with contextlib.redirect_stdout(sys.stderr):engine=Engine(str(model))
        emit(dict(type="load",seconds=time.perf_counter()-started,metrics=metrics.snapshot()))
        def call(text,target,doc_deadline):
            start=time.perf_counter();partials=[];p=prefix(target)
            with contextlib.redirect_stdout(sys.stderr):
                code,output,first=engine.run(p,text,SUFFIX,lambda:time.perf_counter()>doc_deadline,
                    lambda value:partials.append((time.perf_counter()-start,len(value))) if value else None)
            return dict(code=code,output=output,first_token_seconds=first,seconds=time.perf_counter()-start,
                first_useful_seconds=partials[0][0] if partials else None,partial_callbacks=len(partials),
                prompt_tokens=engine.count(p,text,SUFFIX))
        controls={}
        def control(phase):
            values=[]
            for case in WARM:
                r=call(case["text"],case["target"],time.perf_counter()+120)
                emit(dict(type="control",phase=phase,case_id=case["id"],**r))
                require(r["code"]==0 and bool(r["output"]),"Control request failed")
                values.append(r)
            controls[phase]=values
        control("warmup");control("before")
        cases=json.loads(Path(plan["known_corpus"]["path"]).read_text())["cases"]+json.loads(Path(plan["fresh_corpus"]["path"]).read_text())["cases"]
        cases={x["id"]:x for x in cases}
        for entry in plan["schedule"]:
            case=cases[entry["case_id"]];rid=case["id"]+"-r"+str(entry["repeat"])
            wait=metrics.cool();before=metrics.snapshot();begin=time.perf_counter();deadline=begin+a.document_timeout
            require(engine.prepare_glossary("","",lambda:False)==0,"Failed to disable optional glossary")
            source="\n\n".join(case["blocks"])
            whole_source=engine.count("",source,"");whole_prompt=engine.count(prefix(case["target"]),source,SUFFIX)
            fixture=out/(rid+"-planner-input.json")
            save(fixture,dict(blocks=case["blocks"],layout=case["layout"],prefix=prefix(case["target"]),suffix=SUFFIX))
            count_calls=0;native_attempts=0;final=None
            with (out/(rid+"-planner.log")).open("x") as log:
                child=subprocess.Popen([str(binary),str(fixture)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log)
                buffer=b""
                try:
                    while True:
                        require(time.perf_counter()<deadline,"Document deadline exceeded")
                        ready=select.select([child.stdout],[],[],min(1,max(.01,deadline-time.perf_counter())))[0]
                        if not ready:
                            if child.poll() is not None:break
                            continue
                        chunk=os.read(child.stdout.fileno(),65536)
                        if not chunk:break
                        buffer+=chunk
                        while b"\n" in buffer:
                            line,buffer=buffer.split(b"\n",1)
                            message=json.loads(line)
                            if message.get("op")=="count":
                                count_calls+=1;reply={"count":engine.count(message["prefix"],message["text"],message["suffix"])}
                            elif message.get("op")=="run":
                                require(message["prefix"]==prefix(case["target"]) and message["suffix"]==SUFFIX,"Planner prompt changed")
                                native_attempts+=1;reply=call(message["text"],case["target"],deadline)
                                emit(dict(type="native-output",run_id=rid,source_piece=message["source_piece"],block=message["block"],attempt=message["attempt"],**reply))
                            else:
                                emit(dict(type="planner-event",run_id=rid,**message))
                                if message.get("event") in ("result","failed"):final=message
                                continue
                            child.stdin.write((json.dumps(reply,ensure_ascii=False)+"\n").encode());child.stdin.flush()
                    code=child.wait(timeout=5)
                    require(code==0 and final and final.get("event")=="result" and final.get("ok"),"Swift document execution failed")
                finally:
                    if child.poll() is None:child.kill()
                    child.wait();child.stdin.close();child.stdout.close()
            after=metrics.snapshot()
            emit(dict(type="document",run_id=rid,case_id=case["id"],cohort=case["cohort"],repeat=entry["repeat"],
                layout=case["layout"],source=case["source"],target=case["target"],whole_source_tokens=whole_source,
                whole_prompt_tokens=whole_prompt,whole_fits_fixed_product_context=whole_prompt<=1536 and whole_prompt+int(__import__("math").ceil(whole_source*1.5))+64<=2048,
                count_calls=count_calls,native_attempts=native_attempts,total_seconds=time.perf_counter()-begin,
                thermal_wait_seconds=wait,metrics_before=before,metrics_after=after,planner=final))
            print(json.dumps(dict(run=rid,fragments=final["fragments"],seconds=time.perf_counter()-begin)),flush=True)
        control("after")
        initial=sum(x["seconds"] for x in controls["before"]);last=sum(x["seconds"] for x in controls["after"])
        drift=(last/initial-1)*100
        stable=all(a["output"]==b["output"] for a,b in zip(controls["before"],controls["after"]))
        emit(dict(type="completed",finished=time.time(),documents=len(plan["schedule"]),control_drift_percent=drift,
            controls_byte_equal=stable,timing_interpretation="Descriptive only; no candidate or speed gain was tested",
            requires_explicit_quality_review=True,admission_decision="not_automatic"))
    except BaseException as ex:
        emit(dict(type="failed",error=str(ex),error_type=type(ex).__name__,finished=time.time()));raise
    finally:
        if engine is not None:engine.close()
        stream.close()
def main():
    p=argparse.ArgumentParser(description=__doc__);sub=p.add_subparsers(dest="command",required=True)
    s=sub.add_parser("prepare")
    s.add_argument("--output-root",type=Path,required=True)
    for name in ("runtime","worker","model","metrics","bn-manifest","fresh-corpus","python"):s.add_argument("--"+name,type=Path,required=True)
    s.add_argument("--known-corpus",type=Path,default=HERE/"corpus.json")
    s.add_argument("--known-ids",default="cooling,logistics,support_dialogue")
    s.add_argument("--swift-planner",type=Path)
    s.add_argument("--repeats",type=int,default=2);s.add_argument("--order-seed",type=int,default=10071)
    s=sub.add_parser("run");s.add_argument("--plan",type=Path,required=True);s.add_argument("--document-timeout",type=float,default=600)
    a=p.parse_args()
    if a.command=="prepare":prepare(a)
    else:
        require(a.document_timeout>0,"Positive document timeout");run(a)
if __name__=="__main__":main()
