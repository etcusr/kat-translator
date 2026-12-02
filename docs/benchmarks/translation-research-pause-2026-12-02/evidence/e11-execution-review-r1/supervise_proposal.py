#!/usr/bin/env python3
"""Future root-only E11 supervisor proposal. Source prepared, never executed by its author.
Keeps the responsible process/session; scans process ancestry only on timeout/interrupt.
Does not build, seal, install, alter settings, or kill platform-launched GUI processes.
"""
import argparse, datetime, hashlib, json, os, pathlib, plistlib, runpy, signal, subprocess, sys, time
P=pathlib.Path
ROOT=P("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
COMPARE=ROOT/"scripts/research/mac-index-runtime/e11_compare_app.py"
COMPARE_SHA="42c14b60f72b8cde0fdb9df071acb200eb298c353d71badc7098b5c779aa67e0"
PARENT=P("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
def need(ok,message):
    if not ok: raise RuntimeError(message)
def read(p): return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def pin(p):
    p=P(p).resolve();return dict(path=str(p),bytes=p.stat().st_size,sha256=sha(p))
def save(p,value):
    temp=P(str(p)+".tmp")
    with temp.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2);f.write("\n")
    temp.replace(p)
def verify(record):
    need(pin(record["path"])==record,"Pinned input changed: "+record["path"])
def process_table(timeout=10):
    # Keep only descendants in receipts; never record unrelated process commands.
    raw=subprocess.check_output(["/bin/ps","-axo","pid=,ppid=,lstart=,comm="],text=True,timeout=timeout)
    result={}
    for line in raw.splitlines():
        p=line.split(None,7)
        if len(p)==8 and p[0].isdigit() and p[1].isdigit():
            result[int(p[0])]=dict(pid=int(p[0]),ppid=int(p[1]),started=" ".join(p[2:7]),executable=p[7])
    return result
def owned_tree(proc):
    need(proc.poll() is None,"Command already exited; no process-tree termination")
    table=process_table();need(proc.pid in table,"Cannot establish live owned root")
    records={proc.pid:dict(table[proc.pid],depth=0)}
    while True:
        added={pid:dict(row,depth=records[row["ppid"]]["depth"]+1)
               for pid,row in table.items() if pid not in records and row["ppid"] in records}
        if not added:break
        records.update(added)
    return records
def terminate_recorded(proc,state,output):
    if proc is None or proc.poll() is not None:return
    records=owned_tree(proc)
    state["termination_scope"]={"root":proc.pid,"records":list(records.values()),
        "excluded":"Processes launched by testmanagerd/launchd outside this recorded ancestry are not touched"}
    save(output/"receipt.json",state) # Record ownership before the first signal.
    cleanup_deadline=time.monotonic()+20
    for signum in (signal.SIGTERM,signal.SIGKILL):
        for old in sorted(records.values(),key=lambda x:x["depth"],reverse=True):
            remaining=cleanup_deadline-time.monotonic()
            if remaining<=0:
                state["cleanup_incomplete"]="Recorded-process cleanup deadline reached; root must confirm idle"
                return
            current=process_table(timeout=min(2,remaining)).get(old["pid"])
            if current is None:continue
            if (current["started"],current["executable"])!=(old["started"],old["executable"]):
                state.setdefault("termination_events",[]).append(dict(pid=old["pid"],action="skip_identity_changed"))
                continue
            try:
                os.kill(old["pid"],signum)
                state.setdefault("termination_events",[]).append(dict(pid=old["pid"],signal=int(signum)))
            except ProcessLookupError:pass
        end=min(time.monotonic()+5,cleanup_deadline)
        while proc.poll() is None and time.monotonic()<end:time.sleep(.1)
    state["cleanup_requires_idle_confirmation"]=True
    # Never continue a series or automatically kill a GUI/daemon after an interrupted attempt.
def main():
    ap=argparse.ArgumentParser(description=__doc__)
    mode=ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--launch",type=P);mode.add_argument("--schedule",type=P)
    ap.add_argument("--method",choices=["fullchain","interactions"])
    ap.add_argument("--output",type=P,required=True)
    ap.add_argument("--deadline-seconds",type=int,required=True)
    ap.add_argument("--execute",action="store_true")
    a=ap.parse_args()
    need(30<=a.deadline_seconds<=14400,"Root must choose an explicit 30s...4h bounded deadline")
    need(sha(COMPARE)==COMPARE_SHA,"Use the frozen compare implementation")
    ns=runpy.run_path(str(COMPARE),run_name="e11_frozen_compare_guard") # stdlib-only; no main invocation
    inp=(a.launch or a.schedule).resolve();record=read(inp);prepared=[]
    if a.launch:
        need(a.method is not None,"Functional launch requires an exact method")
        parent,_,p,inputs=ns["arm"](inp);prepared=[p]
        entry=next(x for x in parent["launches"] if x["method"]==a.method)
        need(entry["expected_tests"]==1 and entry["expected_skipped"]==0,"One explicit zero-skip test required")
        ns["verify"](entry["xctestrun"]);ns["verify"](parent["native"])
        run=plistlib.loads(P(entry["xctestrun"]["path"]).read_bytes());target=ns["target"](run)
        actual_targets=([t for c in run["TestConfigurations"] for t in c.get("TestTargets",[])]
                        if run.get("TestConfigurations") else [v for k,v in run.items() if not k.startswith("__")])
        expected_test=(ns["COMMON"] if a.method=="fullchain" else
                       "MacRuntimeTests/MacMLXIntegrationTests/testE11ReadyTextOCRAndLifecycleAfterSpeech")
        need(len(actual_targets)==1 and actual_targets[0] is target and entry["test"]==expected_test and
             target["OnlyTestIdentifiers"]==[expected_test.split("/",1)[1]],"Use one exact sealed runtime test, no UI target")
        need(P(target["TestHostPath"]).resolve()==P(parent["app"]).resolve(),"Wrong actual test host")
        for kind in ("EnvironmentVariables","TestingEnvironmentVariables"):
            env=target[kind]
            need(env["KAT_E11_INPUT_SHA256"]==parent["input_receipt"]["sha256"] and
                 env["KAT_E11_OUTPUT"]==entry["output"] and env.get("KAT_E11_WARM_PASSES") in (None,"1"),
                 "Functional input/output/warm count changed")
        need(p["variant"] in ["b0-reconstruction","bn-reconstruction","selected-combination"],"Unknown arm")
        need(a.method!="interactions" or p["variant"]=="selected-combination","Interactions are selected-only")
        argv=entry["argv"];environment=entry["environment"]
        need(argv==["xcodebuild","test-without-building","-xctestrun",entry["xctestrun"]["path"],
             "-destination","platform=macOS,arch=arm64","-parallel-testing-enabled","NO","-jobs","4",
             "-resultBundlePath",entry["result"]],"Only the exact sealed test-without-building command is allowed")
        report=P(entry["output"])/"report.json"
        need(not P(entry["result"]).exists() and not report.exists(),"Preserve prior functional attempt")
        need(os.environ.get("KAT_E11_WARM_PASSES") in (None,"1"),"Functional pass must not inherit another warm count")
        for value in (P(p["host_root"]),report,P(entry["result"])):
            need(value.resolve().is_relative_to(PARENT),"Functional evidence escaped accepted parent")
    else:
        need(a.method is None and record["schema"]=="kat.e11.paired-schedule.v1","Use exact paired schedule")
        need(record["warm_passes"]==6 and record["expected_paired_warm_per_variant"]==108 and
             record["expected_per_profile"]==36 and len(record["blocks"])==7,"Expected108mixed/36profile schedule")
        verify(record["helper"])
        need(record["helper"]["path"]==str(COMPARE) and record["helper"]["sha256"]==COMPARE_SHA,"Wrong compare helper")
        for key in ("control","candidate"):
            verify(record[key]);prepared.append(ns["arm"](record[key]["path"])[2])
        need(not (inp.parent/"state.json").exists(),"Preserve prior timed attempt; prepare a new schedule")
        argv=[sys.executable,"-B",str(COMPARE),"run","--schedule",str(inp)]
        environment=prepared[0]["command_environment"]
    need("archive" not in argv and "-exportArchive" not in argv,"Only frozen test commands")
    output=a.output.resolve()
    need(output.parent==BASE and output.name.startswith("e11-") and not output.exists(),"Fresh direct owned output directory")
    proposal=dict(argv=argv,command_environment=environment,cwd=str(ROOT),input=pin(inp),
        deadline_seconds=a.deadline_seconds,same_session=True,operation="functional" if a.launch else "paired",
        method=a.method,output=str(output))
    if not a.execute:
        print(json.dumps(dict(proposal,execute=False),ensure_ascii=False,indent=2));return
    need(subprocess.check_output(["/usr/sbin/sysctl","-n","machdep.cpu.brand_string"],text=True,timeout=10).strip()=="Apple M1 Max","M1 Max only")
    for p in prepared:ns["source_verify"](p)
    output.mkdir()
    state=dict(proposal,schema="kat.e11.supervised-operation.v1",status="starting",helper=pin(__file__),
        started=datetime.datetime.now().astimezone().isoformat(),pid=os.getpid(),child_pid=None,
        runtime_claim="No adoption; exact exit/test/evidence checks only")
    save(output/"receipt.json",state);proc=None
    def interrupt(signum,frame):raise RuntimeError("Interrupted by signal "+str(signum))
    previous={sig:signal.signal(sig,interrupt) for sig in (signal.SIGINT,signal.SIGTERM)}
    try:
        verify(proposal["input"])
        with (output/"operation.log").open("xb") as log:
            proc=subprocess.Popen(argv,cwd=ROOT,env=dict(os.environ,**environment),
                                  stdout=log,stderr=subprocess.STDOUT) # No setsid or new session.
            state.update(status="running",child_pid=proc.pid);save(output/"receipt.json",state)
            try:code=proc.wait(timeout=a.deadline_seconds)
            except subprocess.TimeoutExpired:
                state["timed_out"]=True;raise RuntimeError("Owned command exceeded the explicit deadline")
        state["exit_code"]=code
        need(code==0,"Actual command exited unsuccessfully")
        verify(proposal["input"])
        for p in prepared:ns["source_verify"](p)
        if a.launch:
            got=subprocess.run(["xcrun","xcresulttool","get","test-results","summary","--path",entry["result"]],
                               capture_output=True,text=True,env=dict(os.environ,**environment),timeout=60)
            (output/"xcresult-summary.stdout").write_text(got.stdout);(output/"xcresult-summary.stderr").write_text(got.stderr)
            need(got.returncode==0,"Could not read the actual xcresult summary")
            summary=json.loads(got.stdout);save(output/"summary.json",summary)
            need([summary[k] for k in ("totalTestCount","passedTests","failedTests","skippedTests")]==[1,1,0,0],"Expected exactly1PASS/0FAIL/0SKIP")
            if a.method=="fullchain":
                block=dict(report=str(report),variant=p["variant"],role="candidate" if p["variant"]=="selected-combination" else "control",
                           input_receipt=parent["input_receipt"],expected_rows=18,expected_warm_rows=6)
                data=ns["report_checks"](block,dict(warm_passes=1))
            else:
                data=read(report)
                need(data["schema"]=="kat.e11.interactions.v1" and data["status"]=="passed" and
                     data["inputReceiptSHA256"]==parent["input_receipt"]["sha256"] and data["rows"],"Wrong/failed interactions report")
            need(isinstance(data["appPID"],int) and data["appPID"]>0,"Actual positive app PID required")
            ns["verify"](parent["native"])
            proof=ns["dyld"]((output/"operation.log").read_text(errors="replace"),data["appPID"],parent["native"])
            save(output/"dyld-proof.json",proof);need(proof["passed"],"Actual app did not prove embedded Opus path")
            state.update(app_pid=data["appPID"],report=pin(report),summary=pin(output/"summary.json"),dyld=pin(output/"dyld-proof.json"))
        else:
            raw=read(inp.parent/"state.json")
            need(raw["status"]=="passed" and len(raw["blocks"])==7 and
                 all(x["status"]=="passed" and x["exit_code"]==0 for x in raw["blocks"]),"Incomplete actual seven-block state")
            state["comparison_state"]=pin(inp.parent/"state.json")
        state["status"]="passed_execution_checks_only"
    except BaseException as error:
        state.update(status="failed",error=str(error),cleanup_requires_idle_confirmation=True)
        try:terminate_recorded(proc,state,output)
        except BaseException as cleanup:state["cleanup_error"]=str(cleanup)
    finally:
        if proc is not None:state["child_returncode"]=proc.poll()
        state["finished"]=datetime.datetime.now().astimezone().isoformat()
        state["operation_log"]=pin(output/"operation.log") if (output/"operation.log").is_file() else None
        save(output/"receipt.json",state)
        for sig,handler in previous.items():signal.signal(sig,handler)
    print(json.dumps(dict(status=state["status"],receipt=str(output/"receipt.json")),ensure_ascii=False))
    raise SystemExit(0 if state["status"]=="passed_execution_checks_only" else 1)
if __name__=="__main__":main()
