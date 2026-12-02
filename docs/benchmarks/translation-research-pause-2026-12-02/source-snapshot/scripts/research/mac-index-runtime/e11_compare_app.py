#!/usr/bin/env python3
"""E11 fresh-process paired schedule and raw audit. Explicit run is root-scheduled.
Reuse one sealed build per arm: never reseal, rebuild, recopy models or change settings.
"""
import argparse, copy, hashlib, json, math, os, pathlib, plistlib, re, statistics, subprocess, time
P=pathlib.Path
REPO=P(__file__).resolve().parents[3]
COMMON="MacRuntimeTests/MacMLXIntegrationTests/testE11ClosedAudioSelectedBackendsAndCombinedMemory"
def require(ok,message):
    if not ok:raise RuntimeError(message)
def read(p):return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def rec(p):p=P(p);return dict(path=str(p.resolve()),bytes=p.stat().st_size,sha256=sha(p))
def verify(r):
    p=P(r["path"]);require(p.is_file() and p.stat().st_size==r["bytes"] and sha(p)==r["sha256"],"Changed plan input: "+str(p))
def save(p,value,exclusive=True):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    if exclusive:
        with p.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,sort_keys=True,allow_nan=False);f.write("\n")
    else:
        tmp=P(str(p)+".tmp");tmp.write_text(json.dumps(value,ensure_ascii=False,indent=2,sort_keys=True,allow_nan=False)+"\n");tmp.replace(p)
def target(x):
    if x.get("TestConfigurations"):
        ts=[t for c in x["TestConfigurations"] for t in c.get("TestTargets",[])
            if t.get("BlueprintName")=="MacRuntimeTests" or t.get("TargetName")=="MacRuntimeTests"]
    else:ts=[x["MacRuntimeTests"]] if "MacRuntimeTests" in x else []
    require(len(ts)==1,"Exactly one sealed test target required");return ts[0]
def source_verify(prepared):
    src=P(prepared["source_root"])
    for name,pin in prepared["sources"].items():
        p=src/name;require(p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Copied source changed: "+name)
def arm(path):
    value=read(path);require(value["schema"]=="kat.e11.launch.v1","Use a sealed E11 launch")
    for key in ("prepared","input_receipt","resource_receipt"):verify(value[key])
    entry=next(x for x in value["launches"] if x["test"]==COMMON);verify(entry["xctestrun"])
    prepared=read(value["prepared"]["path"]);inputs=read(value["input_receipt"]["path"])
    require(inputs["variant"]==prepared["variant"],"Arm identity mismatch")
    return value,entry,prepared,inputs
def schedule(a):
    control,ca,cp,ci=arm(a.control_launch);candidate,ba,bp,bi=arm(a.candidate_launch)
    require(cp["variant"] in ("b0-reconstruction","bn-reconstruction") and bp["variant"]=="selected-combination","Control/candidate roles reversed")
    require(ci["files"]==bi["files"] and ci["fixtures"]==bi["fixtures"] and cp["index_model_files"]==bp["index_model_files"],
            "Shared audio/models differ across arms")
    require(cp["config_sha256"]==bp["config_sha256"] and cp["command_environment"]==bp["command_environment"],
            "Project/signing/toolchain environment differs")
    for prepared in (cp,bp):source_verify(prepared)
    out=P(a.output).resolve();require(out.is_relative_to(REPO/".build") and not out.exists(),"Fresh .build schedule required");out.mkdir()
    require(1<=a.warm_passes<=18,"Bounded warm pass count required")
    pattern=["control","candidate","candidate","control","control","candidate","control"]
    blocks=[];tag=out.name
    for i,role in enumerate(pattern,1):
        parent,entry,prepared,inputs=(control,ca,cp,ci) if role=="control" else (candidate,ba,bp,bi)
        directory=out/f"b{i:02d}-{role}";directory.mkdir()
        x=plistlib.loads(P(entry["xctestrun"]["path"]).read_bytes());t=target(x)
        output=P(prepared["host_root"])/"e11-results"/tag/f"b{i:02d}"/"fullchain"
        require(not output.exists(),"Refusing to overwrite app report output")
        for kind in ("EnvironmentVariables","TestingEnvironmentVariables"):
            env=t.setdefault(kind,{})
            env["KAT_E11_OUTPUT"]=str(output);env["KAT_E11_WARM_PASSES"]=str(a.warm_passes)
            require(env["KAT_E11_INPUT_SHA256"]==parent["input_receipt"]["sha256"],"Receipt linkage changed")
        t["OnlyTestIdentifiers"]=[COMMON.split("/",1)[1]]
        run=directory/"fullchain.xctestrun";run.write_bytes(plistlib.dumps(x));result=directory/"result.xcresult"
        argv=["xcodebuild","test-without-building","-xctestrun",str(run),"-destination","platform=macOS,arch=arm64",
              "-parallel-testing-enabled","NO","-jobs","4","-resultBundlePath",str(result)]
        blocks.append(dict(index=i,role=role,variant=prepared["variant"],argv=argv,environment=entry["environment"],
          xctestrun=rec(run),directory=str(directory),result=str(result),report=str(output/"report.json"),
          app=parent["app"],native=parent["native"],input_receipt=parent["input_receipt"],
          expected_rows=6*(a.warm_passes+2),expected_warm_rows=6*a.warm_passes))
    save(out/"schedule.json",dict(schema="kat.e11.paired-schedule.v1",control=rec(a.control_launch),candidate=rec(a.candidate_launch),
      warm_passes=a.warm_passes,blocks=blocks,pairs=[[1,2],[4,3],[5,6]],drift=[1,7],
      controls=cp["variant"],candidate_variant=bp["variant"],common_harness_scope="ASR -> MT -> captured PCM; not audible latency",
      measured_scope="warm rows only; first-after-prepare and explicit-unload rows retained separately",
      expected_paired_warm_per_variant=18*a.warm_passes,expected_per_profile=6*a.warm_passes,
      helper=rec(__file__),status="prepared_not_run"))
    print(str(out/"schedule.json"))
def dyld(log,pid,native):
    pattern=re.compile(r"dyld\[(\d+)\]:\s+(?:<[^>]+>\s+)?(/.+?/OpusRuntime\.framework/(?:Versions/[^/]+/)?OpusRuntime)\s*$")
    lines=[x for x in log.splitlines() if "dyld[" in x and "OpusRuntime.framework/" in x]
    selected=[];unparsed=[]
    for line in lines:
        match=pattern.search(line)
        if not match:unparsed.append(line)
        elif int(match.group(1))==pid:selected.append(match.group(2))
    expected=P(native["path"]).resolve()
    return dict(passed=bool(selected) and not unparsed and all(P(x).resolve()==expected for x in selected),
                app_pid=pid,expected_path=str(expected),loaded=selected,unparsed=unparsed)
def report_checks(block,schedule):
    report=read(block["report"])
    require(report["status"]=="passed" and report["variant"]==block["variant"] and
      report["inputReceiptSHA256"]==block["input_receipt"]["sha256"] and report["warmPasses"]==schedule["warm_passes"],
      "Wrong/failed E11 report")
    rows=report["rows"];require(len(rows)==block["expected_rows"] and len({x["id"] for x in rows})==len(rows),"Missing/duplicate rows")
    require(sum(x["phase"]=="warm" for x in rows)==block["expected_warm_rows"],"Wrong warm coverage")
    for x in rows:
        require(x["asrCalls"]==1 and x["scalarCalls"]==1 and x["readyCalls"]==0 and x["combinedResidencyObserved"],
                "Not a complete actual scalar Voice chain")
        require(x["asr"] and x["translation"] and x.get("pcmSamples",0)>0 and x.get("pcmSHA256"),"Missing ASR/MT/PCM")
        require(math.isfinite(x["runWallSeconds"]) and x["runWallSeconds"]>0 and
                math.isfinite(x["firstPCMScheduledSeconds"]) and x["firstPCMScheduledSeconds"]>0,"Invalid timing")
        require(" ".join(" ".join(x["speechInputs"]).split())==" ".join(x["translation"].split()),"Speech word coverage differs")
        if block["role"]=="candidate" and x["profile"]=="opus-directions":
            require(x.get("directionPairObserved") is True,"Missing candidate resident pair")
    require(len(report["profiles"])==3 and all(x["status"]=="passed" and x["memory"] and x["stageBoundaryMemory"]
            for x in report["profiles"]),"Missing raw joint/stage memory")
    big=next(x for x in report["profiles"] if x["profile"]=="opus-big")
    require(any(x.get("workerPID") and (x.get("workerResidentBytes") or 0)>0 for x in big["memory"]),"Missing separate child memory")
    return report
def run(a):
    schedule=read(a.schedule);require(schedule["schema"]=="kat.e11.paired-schedule.v1","Wrong schedule")
    verify(schedule["helper"])
    root=P(a.schedule).resolve().parent;state_path=root/"state.json"
    require(not state_path.exists(),"Preserve prior attempt; create a fresh schedule")
    for key in ("control","candidate"):verify(schedule[key])
    prepared=[arm(schedule[key]["path"])[2] for key in ("control","candidate")]
    for item in prepared:source_verify(item)
    state=dict(status="running",started=time.time(),schedule=rec(a.schedule),blocks=[])
    save(state_path,state)
    try:
        for block in schedule["blocks"]:
            for key in ("xctestrun","native","input_receipt"):verify(block[key])
            directory=P(block["directory"]);log=directory/"xcodebuild.log"
            require(not log.exists() and not P(block["result"]).exists() and not P(block["report"]).exists(),"Prior block evidence exists")
            entry=dict(index=block["index"],started=time.time(),status="running")
            state["blocks"].append(entry);save(state_path,state,False)
            # Same responsible process context as the accepted E05 launch; no setsid/session change.
            with log.open("xb") as stream:
                code=subprocess.run(block["argv"],env=dict(os.environ,**block["environment"]),stdout=stream,stderr=subprocess.STDOUT).returncode
            entry.update(exit_code=code,finished=time.time(),log=rec(log))
            summary_run=subprocess.run(["xcrun","xcresulttool","get","test-results","summary","--path",block["result"]],
                                       capture_output=True,text=True,env=dict(os.environ,**block["environment"]))
            (directory/"xcresult-summary.stdout").write_text(summary_run.stdout)
            (directory/"xcresult-summary.stderr").write_text(summary_run.stderr)
            require(code==0 and summary_run.returncode==0,"Actual XCTest invocation failed")
            summary=json.loads(summary_run.stdout);save(directory/"summary.json",summary)
            require(summary["totalTestCount"]==1 and summary["passedTests"]==1 and summary["failedTests"]==0 and summary["skippedTests"]==0,
                    "Expected exactly one PASS with zero skipped")
            report=report_checks(block,schedule);pid=report["appPID"]
            require(pid>0 and pid not in [x.get("app_pid") for x in state["blocks"][:-1]],"Fresh app PID required")
            proof=dyld(log.read_text(errors="replace"),pid,block["native"]);save(directory/"dyld-proof.json",proof)
            require(proof["passed"],"Actual app did not prove embedded Opus loading")
            entry.update(status="passed",app_pid=pid,report=rec(block["report"]))
            save(state_path,state,False)
        for item in prepared:source_verify(item)
        state.update(status="passed",finished=time.time())
    except BaseException as e:
        state.update(status="failed",finished=time.time(),error=str(e));raise
    finally:save(state_path,state,False)
    print(str(state_path))
def percentile(values,q):
    values=sorted(values);pos=(len(values)-1)*q;low=math.floor(pos);hi=math.ceil(pos)
    return values[low]+(values[hi]-values[low])*(pos-low)
def stats(rows):
    wall=[x["runWallSeconds"] for x in rows];first=[x["firstPCMScheduledSeconds"] for x in rows]
    return dict(count=len(rows),sum_seconds=sum(wall),p50_seconds=statistics.median(wall),p95_seconds=percentile(wall,.95),
                first_pcm_p50_seconds=statistics.median(first),first_pcm_p95_seconds=percentile(first,.95),
                p95_count_at_least_100=len(rows)>=100,metric="captured PCM scheduling, not speaker-audible onset")
def audit(a):
    schedule=read(a.schedule);root=P(a.schedule).resolve().parent;state=read(root/"state.json")
    require(state["status"]=="passed" and len(state["blocks"])==7,"Incomplete seven-block execution")
    reports={}
    for block,entry in zip(schedule["blocks"],state["blocks"]):
        verify(entry["report"]);require(entry["status"]=="passed","Failed execution entry")
        reports[block["index"]]=report_checks(block,schedule)
    require(len({x["appPID"] for x in reports.values()})==7,"App PID reuse")
    rows={i:[x for x in r["rows"] if x["phase"]=="warm"] for i,r in reports.items()}
    for value in rows.values():require(len(value)==6*schedule["warm_passes"],"Wrong measured count")
    pairs=[];control=[];candidate=[];differences=[]
    def keyed(value):return {(x["profile"],x["fixtureID"],x["pass"]):x for x in value}
    for left,right in schedule["pairs"]:
        ar,br=rows[left],rows[right];ka,kb=keyed(ar),keyed(br);require(set(ka)==set(kb),"Paired fixture/pass keys differ")
        for key in sorted(ka):
            if (ka[key]["asr"],ka[key]["translation"])!=(kb[key]["asr"],kb[key]["translation"]):
                differences.append(dict(pair=[left,right],key=key,control_asr=ka[key]["asr"],candidate_asr=kb[key]["asr"],
                     control_translation=ka[key]["translation"],candidate_translation=kb[key]["translation"]))
        pairs.append(dict(control_block=left,candidate_block=right,
                          delta_percent=100*(sum(x["runWallSeconds"] for x in br)/sum(x["runWallSeconds"] for x in ar)-1)))
        control+=ar;candidate+=br
    first,last=schedule["drift"];drift=100*(sum(x["runWallSeconds"] for x in rows[last])/sum(x["runWallSeconds"] for x in rows[first])-1)
    profiles={}
    for name in ("index9b","opus-big","opus-directions"):
        ac=[x for x in control if x["profile"]==name];bc=[x for x in candidate if x["profile"]==name]
        af=[x for x in rows[first] if x["profile"]==name];al=[x for x in rows[last] if x["profile"]==name]
        d=100*(sum(x["runWallSeconds"] for x in al)/sum(x["runWallSeconds"] for x in af)-1)
        profiles[name]=dict(control=stats(ac),candidate=stats(bc),drift_percent=d,
            drift_allows_precise_comparison=abs(drift)<=5 and abs(d)<=5)
    memory=[]
    for i,r in reports.items():
        for p in r["profiles"]:
            values=p["memory"]+p["stageBoundaryMemory"]
            memory.append(dict(block=i,profile=p["profile"],
              sampled_app_footprint_max_bytes=max(x["appFootprintBytes"] for x in values),
              sampled_app_resident_max_bytes=max(x["appResidentBytes"] for x in values),
              sampled_child_resident_max_bytes=max([x["workerResidentBytes"] for x in values if x.get("workerResidentBytes") is not None] or [0]),
              app_lifetime_footprint_peak_bytes=max(x["appLifetimeFootprintPeakBytes"] for x in values),
              thermal_states=sorted({x["thermalState"] for x in values})))
    report=dict(schema="kat.e11.paired-audit.v1",status="complete_raw_audit_not_product_adoption",
      schedule=rec(a.schedule),control_variant=schedule["controls"],pairs=pairs,control_drift_percent=drift,
      drift_allows_precise_comparison=abs(drift)<=5,control=stats(control),candidate=stats(candidate),profiles=profiles,
      changed_output_count=len(differences),changed_outputs=differences,quality_unique_audio_examples=4,
      memory=memory,memory_scope="separate sampled app footprint/RSS and child RSS; not summed unique RAM; earliest child startup is not sampled",
      limits=["Same synthetic closed audio; no mic/endpointing/audible first phrase",
       "Per-profile p95 requires at least100 per-profile requests; mixture count does not meet it",
       "Fresh reconstruction of frozen configuration; not historical app binaries",
       "Control drift>5% or effect comparable to spread makes speed inconclusive",
       "Review every changed ASR/MT answer; repeats do not add independent quality cases",
       "Functional/OS/device/update/publication gates remain separate"])
    save(a.output,report);print(str(a.output))
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest="mode",required=True)
    q=sub.add_parser("schedule");q.add_argument("--control-launch",type=P,required=True);q.add_argument("--candidate-launch",type=P,required=True)
    q.add_argument("--warm-passes",type=int,default=6);q.add_argument("--output",type=P,required=True)
    q=sub.add_parser("run");q.add_argument("--schedule",type=P,required=True)
    q=sub.add_parser("audit");q.add_argument("--schedule",type=P,required=True);q.add_argument("--output",type=P,required=True)
    a=parser.parse_args()
    require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
    globals()[a.mode](a)
if __name__=="__main__":main()
