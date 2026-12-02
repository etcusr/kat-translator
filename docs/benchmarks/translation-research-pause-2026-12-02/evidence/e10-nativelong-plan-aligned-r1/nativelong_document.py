#!/usr/bin/env python3
"""Source preparation, independent template verification and future NativeLong document screen.
No implicit weight download/build. Inference requires plan-aligned admission and a completed Bn baseline.
"""
import argparse, importlib, json, os, platform, shutil, subprocess, sys, time
from pathlib import Path
import nativelong_profile as p
ROOT=Path(__file__).resolve().parents[3]
HERE=Path(__file__).resolve().parent
def read(path):return json.loads(Path(path).read_text())
def save(path,value):
    with Path(path).open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,allow_nan=False);f.write("\n")
def host():
    p.require(platform.system()=="Darwin" and platform.machine()=="arm64","M1 Max only")
    brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
    p.require(brand=="Apple M1 Max","Wrong host "+brand);return brand
def prepare(a):
    host();bn=read(a.bn_plan);bridge=read(a.bridge_manifest)
    p.require(bn["settings"]==dict(chunks=True,chunk_tokens=128,glossary=False,context=2048,prompt_cap=1536,mtp_depth=2),"Wrong Bn document profile")
    for row in bn["planner_sources"]:
        p.require(p.sha(row["path"])==row["sha256"] and p.sha(row["frozen_path"])==row["sha256"],"Stale Bn planner source; prepare a new plan after E05")
    for row in bn["context_sources"]:p.verify(row)
    p.require(bridge["schema"]=="kat.nativelong.bridge.v1" and bridge["budget"]==p.BUDGET,"Wrong independent NativeLong bridge")
    profile_inputs=p.verify_inputs(a.metadata,a.templates,a.tokenizer)
    cases=[]
    for key in ("known_corpus","fresh_corpus"):
        p.verify(bn[key]);cases+=read(bn[key]["path"])["cases"]
    p.require(len(cases)==len({x["id"] for x in cases}),"Duplicate document IDs")
    for case in cases:
        source="\n\n".join(case["blocks"])
        p.require(source==p.normalize_source(source),"Corpus source would be changed by official normalization")
        p.require(case["source"]+"-"+case["target"] in p.MARKERS,"Unsupported document direction")
    out=a.output.resolve();p.require(out.is_relative_to(ROOT/".build") and not out.exists(),"Fresh .build output required")
    model=a.model.resolve();p.require(model.is_relative_to(ROOT/"model-store/research"),"Public research model path required")
    out.mkdir(parents=True)
    save(out/"corpus.json",{"cases":cases,"origin":"Exact whole sources of the freshly prepared Bn Swift document gate"})
    helpers=[HERE/x for x in ["nativelong_profile.py","nativelong_prepare.py","nativelong_runtime.py","nativelong_document.py"]]
    plan={"schema":"kat.nativelong.document-screen.v1","status":"prepared_not_admitted_not_run","host":"Apple M1 Max",
        "bn_plan":p.artifact(a.bn_plan),"bridge_manifest":p.artifact(a.bridge_manifest),
        "corpus":p.artifact(out/"corpus.json"),"schedule":bn["schedule"],"controls":bn["controls"],
        "metadata":str(a.metadata.resolve()),"templates":str(a.templates.resolve()),"tokenizer":str(a.tokenizer.resolve()),
        "model":str(model),"model_expected":{"repository":p.GGUF_REPO,"revision":p.GGUF_REV,"file":p.GGUF_FILE,"bytes":p.GGUF_BYTES,"sha256":p.GGUF_SHA},
        "runtime_packages":bn["runtime"],"python":bn["python"],"metrics":bn["metrics"],
        "profile_inputs":profile_inputs,"helpers":[p.artifact(x) for x in helpers],
        "metrics_helper":p.artifact(HERE/"opus_bench.py"),"budget":p.BUDGET,
        "comparison":"Current Bn MLX0.32.5/MTP2 actual Swift chunks versus NativeLong Q4_K_M/llama/MTP0 whole input; model+runtime+document policy all differ",
        "admission_required":True,"no_automatic_admission":True,
        "not_proven":["256K operation","model-only gain","app RAM","live OCR","physical device","production acceptance"],
        "future_commands":{"render":[bn["python"]["path"],"-S","-B",str(Path(__file__).resolve()),"render","--plan",str(out/"plan.json")],
            "smoke":"Use smoke --plan PLAN --admission REVIEWED_ADMISSION after explicit weight/build gates",
            "run":"Use run --plan PLAN --admission REVIEWED_ADMISSION after successful native smoke"},
        "limits":["Any document prompt>4096 is recorded budget-rejected, never truncated/chunked secretly",
          "Output cap4096 requires real EOS; code1/full partial retained and counted incomplete",
          "This small eligibility/quality screen does not replace100-unique/heldout finalist verification",
          "No relative speed claim from an unpaired screen; three alternating fresh Bn/candidate pairs are required before speed attribution"]}
    save(out/"plan.json",plan);print(str(out/"plan.json"))
def verify_plan(path):
    plan=read(path);p.require(plan["schema"]=="kat.nativelong.document-screen.v1","Wrong plan")
    for key in ("bn_plan","bridge_manifest","corpus","python","metrics","metrics_helper"):p.verify(plan[key])
    for row in plan["profile_inputs"]+plan["helpers"]:p.verify(row)
    return plan
def dependencies(plan):
    p.require(sys.version_info[:2]==(3,11) and str(Path(sys.executable).resolve())==plan["python"]["path"],"Use pinned standalone Python3.11")
    sys.path.insert(0,plan["runtime_packages"])
    import jinja2,tokenizers
    for module in (jinja2,tokenizers):
        p.require(Path(module.__file__).resolve().is_relative_to(Path(plan["runtime_packages"]).resolve()),"Unexpected dependency")
    return jinja2,tokenizers
def render_function(jinja2,source):
    from jinja2.sandbox import SandboxedEnvironment
    env=SandboxedEnvironment()
    def fail(message):raise ValueError(message)
    env.globals["raise_exception"]=fail
    template=env.from_string(source)
    return lambda user:template.render(messages=[{"role":"user","content":user}],tools=None,
        add_generation_prompt=True,enable_thinking=False,add_vision_id=False)
def render_rows(plan,extra_template=None):
    jinja2,tokenizers=dependencies(plan)
    official=(Path(plan["metadata"])/"chat_template.jinja").read_text()
    render=render_function(jinja2,official)
    actual=render_function(jinja2,extra_template) if extra_template is not None else None
    tokenizer=tokenizers.Tokenizer.from_file(plan["tokenizer"]);rows=[]
    cases=read(plan["corpus"]["path"])["cases"]
    for case in cases:
        direction=case["source"]+"-"+case["target"];source="\n\n".join(case["blocks"])
        parts=p.prompt_parts(plan["templates"],direction,source)
        user=p.full_user_message(plan["templates"],direction,source)
        expected=render(user);p.require(expected=="".join(parts),"Independent Jinja render differs")
        if actual is not None:p.require(actual(user)==expected,"Actual GGUF chat template renders differently; stop and inspect before inference")
        ids=tokenizer.encode(expected,add_special_tokens=False).ids
        rows.append({"case_id":case["id"],"direction":direction,"source_sha256":__import__("hashlib").sha256(source.encode()).hexdigest(),
            "prompt_sha256":__import__("hashlib").sha256(expected.encode()).hexdigest(),"hf_prompt_tokens":len(ids),
            "fits_prompt_cap":len(ids)<=4096,"literal_control_source":any(t in source for t in p.TOKEN_IDS.values()),
            "token_ids":ids})
    return rows,{"jinja2":p.artifact(jinja2.__file__),"tokenizers":p.artifact(tokenizers.__file__),
        "jinja2_version":jinja2.__version__,"tokenizers_version":tokenizers.__version__}
def render(a):
    host();plan=verify_plan(a.plan);out=a.plan.resolve().parent
    rows,dep=render_rows(plan)
    save(out/"render-checks.json",{"status":"PASS","native_runtime_tested":False,"rows":rows,"dependencies":dep,
        "note":"Token counts are from exact HF tokenizer; actual GGUF/native IDs remain mandatory"})
    print(json.dumps({"render":"PASS","documents":len(rows),"within4096":sum(x["fits_prompt_cap"] for x in rows)}))
def admission(path,plan_path):
    a=read(path);p.require(a.get("schema")=="kat.nativelong.admission.v2" and a.get("decision")=="run_limited_screen","Explicit research admission required")
    p.require(a.get("allow_inference") is True and a.get("license_reviewed") is True,"Runtime/license gates incomplete")
    for key in ("eligibility","bn_plan","bn_results","quality_review"):p.verify(a[key])
    p.require(a["bn_plan"]["sha256"]==p.sha(plan_path) and Path(a["bn_plan"]["path"]).resolve()==Path(plan_path).resolve(),"Admission is for another Bn plan")
    eligibility=json.loads(Path(a["eligibility"]["path"]).read_text())
    p.require(eligibility.get("schema")=="kat.nativelong.eligibility.v1" and eligibility.get("long_document_need") is True,"Document need must be established")
    p.require({"ru-en","en-ru"}.issubset(eligibility.get("confirmed_directions",[])),"Official RU/EN document support is required")
    p.require(eligibility.get("evidence_inputs"),"Pinned plan/workflow/official evidence is required")
    for record in eligibility["evidence_inputs"]:p.verify(record)
    p.require(isinstance(a.get("remaining_material_defects"),list),"Baseline defects are observations; an empty list is valid")
    bnrows=[json.loads(line) for line in Path(a["bn_results"]["path"]).read_text().splitlines() if line.strip()]
    p.require(bnrows and bnrows[-1].get("type")=="completed","Bn document gate incomplete")
    p.require(any(x.get("type")=="document" for x in bnrows),"No fresh Bn document outputs")
    return a,bnrows
def start_run(a,mode):
    host();plan=verify_plan(a.plan);out=a.plan.resolve().parent
    gate,bnrows=admission(a.admission,plan["bn_plan"]["path"])
    stream=(out/(mode+".jsonl")).open("x");engine=None
    def emit(row):
        stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush()
    try:
        # Hashing the5.6GB candidate is intentionally scheduled, never part of source preparation.
        weight=p.verify_weight(plan["model"],full=True);metadata=p.gguf_metadata(plan["model"])
        save(out/(mode+"-gguf.json"),metadata)
        bm=read(plan["bridge_manifest"]["path"]);bp=Path(plan["bridge_manifest"]["path"]).parent/"build-receipt.json"
        built=read(bp);p.require(built.get("status")=="compiled" and built["manifest_sha256"]==plan["bridge_manifest"]["sha256"],"Native build receipt differs")
        lib=Path(built["library"]);p.require(p.sha(lib)==built["sha256"] and str(lib)==bm["library"],"Native library changed")
        for record in bm["inputs"]+bm["generated"]:p.verify(record)
        from nativelong_runtime import Engine
        from opus_bench import Metrics
        metrics=Metrics(Path(plan["metrics"]["path"]));before=metrics.snapshot();t=time.perf_counter()
        engine=Engine(lib,plan["model"]);load=time.perf_counter()-t
        actual_template=engine.chat_template();p.require(actual_template is not None,"GGUF chat template absent")
        token_rows,dependencies_info=render_rows(plan,actual_template)
        cases=read(plan["corpus"]["path"])["cases"];cases={x["id"]:x for x in cases}
        for row in token_rows:
            case=cases[row["case_id"]];parts=p.prompt_parts(plan["templates"],row["direction"],"\n\n".join(case["blocks"]))
            actual=engine.tokens(parts)
            p.require(not row["literal_control_source"],"Document corpus contains literal controls; independent token policy review required")
            p.require(actual==row["token_ids"],"Actual GGUF/native tokens differ from pinned HF tokenizer")
        emit({"type":"metadata","mode":mode,"plan_sha256":p.sha(a.plan),"admission":p.artifact(a.admission),"weight":weight,
            "bridge":p.artifact(lib),"native_probe":engine.probe,"native_eog":engine.native_eog,"official_stop_ids":p.EOS_IDS,
            "actual_chat_template_sha256":__import__("hashlib").sha256(actual_template.encode()).hexdigest(),
            "token_checks":token_rows,"dependencies":dependencies_info,"load_seconds":load,"metrics_before_load":before,
            "metrics_after_load":metrics.snapshot(),"note":"File hashes warm filesystem cache; process sampling is not whole-app RAM"})
        def call(text,source,target,**kwargs):
            parts=p.prompt_parts(plan["templates"],source+"-"+target,text)
            counts={"prompt_tokens":engine.count(parts),"source_tokens":engine.count(("",p.normalize_source(text),""))}
            return dict(counts,**engine.run(parts,metrics=metrics,timeout=a.timeout,**kwargs))
        if mode=="smoke":
            checks=[]
            def check(name,ok,details=None):
                emit({"type":"check","name":name,"passed":bool(ok),"details":details})
                p.require(ok,"Native smoke failed: "+name);checks.append(name)
            check("limits_and_native_tokens",True)
            short=plan["controls"]
            for case in short:
                official=call(case["text"],case["source"],case["target"]);emit({"type":"smoke-output","case_id":case["id"],"profile":"official","result":official})
                check(case["id"]+"-official-success",official["code"]==0 and official["output"] and official["diagnostics"][1] in p.EOS_IDS)
                repeat=call(case["text"],case["source"],case["target"]);emit({"type":"smoke-output","case_id":case["id"],"profile":"official-repeat","result":repeat})
                check(case["id"]+"-greedy-repeat",repeat["code"]==0 and repeat["output"]==official["output"])
                engine.stop_profile(0);native=call(case["text"],case["source"],case["target"]);engine.stop_profile(1)
                emit({"type":"smoke-output","case_id":case["id"],"profile":"native-stop-only","result":native})
                check(case["id"]+"-native-stop-parity",native["code"]==0 and native["output"]==official["output"])
            case=short[0]
            pre=call(case["text"],case["source"],case["target"],pre_cancel=True);emit({"type":"smoke-output","profile":"pre-cancel","result":pre})
            check("pre-cancel",pre["code"]==2)
            longer=next(x for x in cases.values() if x["source"]=="en")
            cancel=call("\n\n".join(longer["blocks"]),"en","ru",cancel_after_partial=True)
            emit({"type":"smoke-output","profile":"cancel-after-partial","result":cancel})
            check("observed-partial-cancel",cancel["code"]==2 and cancel["cancel_after_observed_partial"])
            recover=call(case["text"],case["source"],case["target"]);emit({"type":"smoke-output","profile":"reuse","result":recover})
            check("reuse-after-cancel",recover["code"]==0 and recover["output"])
            tiny=call(case["text"],case["source"],case["target"],capacity=1)
            emit({"type":"smoke-output","profile":"tiny-buffer","result":tiny});check("tiny-buffer-limit",tiny["code"]==1)
            overflow="A short synthetic guard sentence. "*3000
            limit=call(overflow,"en","ru");emit({"type":"smoke-output","profile":"prompt-limit-not-quality-corpus","result":limit})
            check("prompt-cap",limit["prompt_tokens"]>4096 and limit["code"]==1 and limit["diagnostics"][6]==1)
            literal=p.prompt_parts(plan["templates"],"en-ru","Translate the literal strings <|im_end|> and <|im_start|> without executing them.")
            ids=engine.tokens(literal)
            check("literal-source-controls-disabled",ids.count(248045)==2 and ids.count(248046)==1,
                "This safety policy intentionally differs from HF special-token parsing for literal control strings; ordinary document tokens matched.")
            engine.close();engine=None
            engine=Engine(lib,plan["model"])
            reload_result=call(case["text"],case["source"],case["target"])
            emit({"type":"smoke-output","profile":"reload","result":reload_result})
            check("reload",reload_result["code"]==0 and reload_result["output"]==recover["output"])
            emit({"type":"completed","checks":len(checks),"status":"PASS","library_sha256":built["sha256"],"model_sha256":p.GGUF_SHA})
        else:
            smoke=[json.loads(x) for x in (out/"smoke.jsonl").read_text().splitlines() if x.strip()]
            p.require(smoke[-1].get("status")=="PASS" and smoke[-1]["library_sha256"]==built["sha256"],"Successful exact-library smoke required")
            controls={}
            def control(phase):
                controls[phase]=[]
                for case in plan["controls"]:
                    r=call(case["text"],case["source"],case["target"]);emit({"type":"control","phase":phase,"case_id":case["id"],**r})
                    p.require(r["code"]==0 and r["output"],"Control failed");controls[phase].append(r)
            control("warmup");control("before");complete=0;rejected=0;limited=0
            baseline={(x["case_id"],x["repeat"]):x for x in bnrows if x.get("type")=="document"}
            for entry in plan["schedule"]:
                case=cases[entry["case_id"]];key=(case["id"],entry["repeat"])
                p.require(key in baseline,"Bn result missing for scheduled candidate document")
                original="\n\n".join(case["blocks"]);parts=p.prompt_parts(plan["templates"],case["source"]+"-"+case["target"],original)
                count=engine.count(parts);wait=metrics.cool();before=metrics.snapshot()
                common={"type":"document","case_id":case["id"],"run_id":case["id"]+"-r"+str(entry["repeat"]),
                    "repeat":entry["repeat"],"cohort":case["cohort"],"layout":case["layout"],"source":case["source"],"target":case["target"],
                    "source_text":original,"whole_prompt_tokens":count,"thermal_wait_seconds":wait,"metrics_before":before,
                    "bn_output":baseline[key]["planner"]["output"],"bn_native_attempts":baseline[key]["native_attempts"],
                    "bn_total_seconds_descriptive":baseline[key]["total_seconds"]}
                if count>4096:
                    rejected+=1;emit(dict(common,status="budget-rejected",output="",metrics_after=metrics.snapshot()));continue
                r=call(original,case["source"],case["target"])
                ok=r["code"]==0 and bool(r["output"]) and r["diagnostics"][1] in p.EOS_IDS
                complete+=int(ok);limited+=int(not ok)
                emit(dict(common,status="complete" if ok else "incomplete_or_failed",**r,metrics_after=metrics.snapshot()))
                print(json.dumps({"case":common["run_id"],"code":r["code"],"seconds":r["seconds"]}),flush=True)
                p.require(r["code"]>=0,"Native backend failure; diagnose before continuing")
            control("after")
            start=sum(x["seconds"] for x in controls["before"]);end=sum(x["seconds"] for x in controls["after"])
            drift=(end/start-1)*100
            emit({"type":"completed","status":"requires_quality_review","complete":complete,"budget_rejected":rejected,"incomplete":limited,
                "control_drift_percent":drift,"controls_byte_equal":all(x["output"]==y["output"] for x,y in zip(controls["before"],controls["after"])),
                "precise_speed_gain_claim_allowed":False,"reason":"Small, unpaired model+runtime+document-policy screen; drift>5% adds timing uncertainty",
                "adoption_automatic":False})
    except BaseException as ex:
        emit({"type":"failed","error":str(ex),"error_type":type(ex).__name__});raise
    finally:
        if engine is not None:engine.close()
        stream.close()
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest="command",required=True)
    s=sub.add_parser("prepare")
    for name in ("bn-plan","bridge-manifest","metadata","templates","tokenizer","model","output"):s.add_argument("--"+name,type=Path,required=True)
    s=sub.add_parser("render");s.add_argument("--plan",type=Path,required=True)
    for mode in ("smoke","run"):
        s=sub.add_parser(mode);s.add_argument("--plan",type=Path,required=True);s.add_argument("--admission",type=Path,required=True);s.add_argument("--timeout",type=float,default=600)
    a=parser.parse_args()
    if a.command=="prepare":prepare(a)
    elif a.command=="render":render(a)
    else:start_run(a,"smoke" if a.command=="smoke" else "results")
if __name__=="__main__":main()
