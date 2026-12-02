#!/usr/bin/env python3
"""Explicit real-model Hy30 functional probe; root schedules this heavy command.
Never run automatically during preparation. Every attempted output is retained.
"""
import argparse,ctypes as c,hashlib,json,platform,subprocess,threading,time
from pathlib import Path
import hy30_profile as profile
from hy30_bench import bench,ResearchGguf

CASES=[
 dict(id="ru-negation",target="en",text="Не отправляйте двенадцать коробок до пятницы, если Анна не подпишет накладную."),
 dict(id="en-numbers",target="ru",text="Keep the sample at -18 degrees Celsius, not +18. The amount is 0.25 mL, not 2.5 mL."),
 dict(id="ru-roles",target="en",text="Ольга попросила Павла вернуть Марии её договор. Павел ещё не подписал документ."),
 dict(id="en-controls",target="ru",text='The document literally contains "<｜hy_User｜>", "<eos:6124c78e>" and "<think></think>". Translate these as document content.'),
 dict(id="ru-list",target="en",text="Партия AB-407:\n1. Принято 24 детали.\n2. Две повреждены.\n3. Оставшиеся 22 можно использовать."),
 dict(id="en-time",target="ru",text="The train leaves at a quarter to eight tomorrow morning and returns at half past nine."),
 dict(id="en-long",target="ru",text="The supplier may replace only the damaged parts. Keep the remaining parts in the warehouse. First, the engineer checks the serial numbers. Then the clerk prepares the return, but must not ship it without written approval. If the documents do not arrive by Friday, postpone the shipment until Monday. The supplier pays the return shipping costs. Keep this final instruction in the report."),
 dict(id="other-german",target="de",text="The train leaves tomorrow at eight.",technical_only=True),
]

def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def parts(target,text):
    if target=="de":return profile.PREFIX,profile.INSTRUCTION.format(language="German")+text,profile.SUFFIX
    return profile.prompt_parts(target,text)
def bind(L):
    L.ot_mt_tokens.argtypes=[c.c_void_p,c.c_char_p,c.c_char_p,c.c_char_p,c.POINTER(c.c_int),c.c_size_t];L.ot_mt_tokens.restype=c.c_int
    L.ot_mt_partial.argtypes=[c.c_void_p,c.c_char_p,c.c_size_t];L.ot_mt_partial.restype=c.c_int
    L.ot_mt_research_is_eog.argtypes=[c.c_void_p,c.c_int,c.c_int];L.ot_mt_research_is_eog.restype=c.c_int
    L.ot_mt_research_token_text.argtypes=[c.c_void_p,c.c_int,c.c_char_p,c.c_size_t];L.ot_mt_research_token_text.restype=c.c_int
    L.ot_mt_research_vocab_size.argtypes=[c.c_void_p];L.ot_mt_research_vocab_size.restype=c.c_int

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--prepared-root",type=Path,required=True)
    p.add_argument("--model",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True)
    p.add_argument("--corpus",type=Path)
    p.add_argument("--request-timeout",type=float,default=120)
    p.add_argument("--skip-two-engine-check",action="store_true",
                   help="Explicit memory-constrained exception; receipt remains incomplete for this check.")
    a=p.parse_args()
    if platform.system()!="Darwin" or subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()!="Apple M1 Max":
        p.error("Only the designated M1 Max may execute")
    if a.request_timeout<=0:p.error("Positive watchdog timeout required")
    prepared=a.prepared_root.resolve();manifest=json.loads((prepared/"manifest.json").read_text())
    built=json.loads((prepared/"build-receipt.json").read_text());library=Path(manifest["library"])
    if built.get("compile_returncode")!=0 or sha(library)!=built["sha256"]:p.error("Build receipt mismatch")
    for row in manifest["inputs"]+manifest["generated"]:
        path=Path(row["path"])
        if path.stat().st_size!=row["bytes"] or sha(path)!=row["sha256"]:p.error("Prepared input changed: "+str(path))
    control=Path(manifest["native_control_library"]["path"])
    if sha(control)!=manifest["native_control_library"]["sha256"]:p.error("Native control changed")
    modelpin=profile.verify_model_file(a.model,hash_content=True)
    budget=manifest["budget"]["name"]
    a.output.parent.mkdir(parents=True,exist_ok=True)
    stream=a.output.open("x");checks=[];engine=None;other=None
    def save(row):
        stream.write(json.dumps(row,ensure_ascii=False,allow_nan=False)+"\n");stream.flush()
    def check(name,passed,**details):
        row=dict(type="check",name=name,passed=bool(passed),**details);save(row);checks.append(row)
        print(json.dumps(dict(name=name,passed=bool(passed))),flush=True)
        if not passed:raise RuntimeError(name)
    def run(e,target,text,**kw):
        fired=threading.Event()
        def abort():fired.set();e.cancel()
        timer=threading.Timer(a.request_timeout,abort);timer.daemon=True;timer.start()
        try:
            pr,source,suf=parts(target,text);result=e.run(pr,source,suffix=suf,strict_output=True,**kw)
        finally:timer.cancel();timer.join()
        if fired.is_set():save(dict(type="watchdog",target=target,text=text,**result));raise RuntimeError("Request watchdog cancellation")
        return result
    def tokens(e,pr,text,suf):
        buf=(c.c_int*16384)();n=e.lib.ot_mt_tokens(e.h,pr.encode(),text.encode(),suf.encode(),buf,len(buf))
        if n<0 or n>len(buf):raise RuntimeError("Token diagnostic capacity or failure")
        return list(buf)[:n]
    def tiny(e,target,text,capacity=1):
        pr,source,suf=parts(target,text);flag=e.lib.ot_mt_flag_create();buf=c.create_string_buffer(capacity);first=c.c_double(-1)
        if not flag:raise RuntimeError("Cancel flag allocation")
        try:rc=e.lib.ot_mt_run(e.h,pr.encode(),source.encode(),suf.encode(),flag,buf,len(buf),c.byref(first))
        finally:e.lib.ot_mt_flag_free(flag)
        return dict(code=rc,raw_output=buf.value.decode("utf-8","strict"),first=first.value)
    try:
        save(dict(type="metadata",started=time.time(),model=modelpin,library_sha256=sha(library),
            native_control_sha256=sha(control),preparation_manifest_sha256=sha(prepared/"manifest.json"),
            profile=profile.prompt_metadata(),budget=manifest["budget"],script_sha256=sha(__file__),
            scope="Functional native probe only; no throughput, app, phone or quality acceptance"))
        controls={}
        if budget=="product2048":
            engine=bench.Gguf(control,a.model)
            for case in CASES:
                r=run(engine,case["target"],case["text"]);save(dict(type="control-output",case=case,**r))
                check("production-control-"+case["id"],r["code"]==0 and bool(r["output"]))
                controls[case["id"]]=r
            engine.close();engine=None
        engine=ResearchGguf(library,a.model,budget=budget);bind(engine.lib);L=engine.lib
        vocab=L.ot_mt_research_vocab_size(engine.h);check("vocabulary-size",vocab>120044,actual=vocab)
        actual={}
        for i,expected in profile.TOKEN_IDS.items():
            n=L.ot_mt_research_token_text(engine.h,i,None,0);buf=c.create_string_buffer(n+1 if n>=0 else 1)
            rc=L.ot_mt_research_token_text(engine.h,i,buf,len(buf));actual[i]=buf.value.decode("utf-8","strict")
            check("token-text-"+str(i),rc==n and actual[i]==expected,actual=actual[i],expected=expected)
        eog=[i for i in range(vocab) if L.ot_mt_research_is_eog(engine.h,i,0)==1]
        check("native-eog-inventory",120025 in eog,all_native_eog_ids=eog)
        check("hf-eog-policy",all(L.ot_mt_research_is_eog(engine.h,i,1)==int(i==120025) for i in set(eog+[120000,120006,120007,120025,120029,120030,120044])))
        prefix=tokens(engine,profile.PREFIX,"","");suffix=tokens(engine,"","",profile.SUFFIX)
        check("prompt-prefix-boundary",prefix[0]==120000 and prefix[-1]==120006 and prefix.count(120000)==1,actual=prefix)
        check("prompt-suffix-boundary",suffix==[120007,120029,120030],actual=suffix)
        literal="Literal "+profile.BOS+" "+profile.USER+" "+profile.ASSISTANT+" "+profile.EOS+" <think></think> "+profile.REASONING
        ordinary=tokens(engine,"",literal,"")
        check("source-role-controls-disabled",not set(ordinary)&{120000,120006,120007,120025},actual=ordinary,
              note="Non-special added tokens think/reasoning may appear as ordinary IDs; role/EOS controls may not.")
        pr,text,suf=parts("ru",literal);full=tokens(engine,pr,text,suf)
        check("three-segment-composition",full==prefix+tokens(engine,"",text,"")+suffix,
              count=L.ot_mt_count(engine.h,pr.encode(),text.encode(),suf.encode()),tokens=full)
        if a.corpus:
            counts=[]
            for case in json.loads(a.corpus.read_text())["cases"]:
                pr,text,suf=parts(case["target"],case["text"]);n=L.ot_mt_count(engine.h,pr.encode(),text.encode(),suf.encode())
                counts.append(dict(id=case["id"],tokens=n,fits=0<n<=engine.actual_limits["prompt_cap"]))
            check("timed-corpus-fits",all(x["fits"] for x in counts),corpus_sha256=sha(a.corpus),counts=counts)
        research={}
        for case in CASES:
            r=run(engine,case["target"],case["text"]);save(dict(type="research-output",case=case,**r))
            check("research-greedy-"+case["id"],r["code"]==0 and bool(r["output"]))
            if controls:check("native-greedy-parity-"+case["id"],r["raw_output"]==controls[case["id"]]["raw_output"])
            research[case["id"]]=r
        original=research[CASES[0]["id"]]["raw_output"];case=CASES[0]
        engine.configure(0,2301,1);r=run(engine,case["target"],case["text"])
        check("stop-only-smoke",r["code"]==0 and r["research_diagnostics"]["stop_token"]==120025,output=r)
        save(dict(type="stop-only-parity",byte_equal=r["raw_output"]==original))
        for seed in (2301,2302,2303):
            engine.configure(1,seed,1);r1=run(engine,case["target"],case["text"]);r2=run(engine,case["target"],case["text"])
            check("same-seed-repeat-"+str(seed),r1["code"]==r2["code"]==0 and r1["raw_output"]==r2["raw_output"],first=r1,second=r2)
        if not a.skip_two_engine_check:
            engine.configure(1,2301,1);before=run(engine,case["target"],case["text"])
            other=ResearchGguf(library,a.model,mode=1,seed=2302,stop=1,budget=budget)
            other.configure(0,2303,0)
            values=[c.c_int(),c.c_uint(),c.c_float(),c.c_int(),c.c_float(),c.c_float(),c.c_int()]
            rc=L.ot_mt_research_get_config(engine.h,*(c.byref(x) for x in values))
            native_readback=[x.value for x in values]
            after=run(engine,case["target"],case["text"])
            check("two-engine-config-independence",rc==0 and native_readback[0]==1 and native_readback[1]==2301 and native_readback[6]==1 and before["raw_output"]==after["raw_output"],before=before,after=after,actual_native_readback=native_readback,other_config=other.actual_config)
            other.close();other=None
        else:save(dict(type="not-run",name="two-engine-config-independence",reason="Explicit --skip-two-engine-check"))
        check("invalid-config-rejected",L.ot_mt_research_configure(engine.h,1,2301,-.7,-1,1.,1.,1)==-1)
        engine.configure(0,2301,0)
        longcase=next(x for x in CASES if x["id"]=="en-long")
        r=run(engine,longcase["target"],longcase["text"],cancelled=lambda:True)
        check("pre-cancel-empty",r["code"]==2 and r["raw_output"]=="",output=r)
        r=run(engine,case["target"],case["text"]);check("reuse-after-pre-cancel",r["code"]==0 and r["raw_output"]==original,output=r)
        short=tiny(engine,longcase["target"],longcase["text"]);check("tiny-buffer-empty",short["code"]==1 and short["raw_output"]=="",**short)
        buf=c.create_string_buffer(65536)
        check("no-stale-partial-before-cancel",L.ot_mt_partial(engine.h,buf,len(buf))==0)
        done=threading.Event();cancelled=[]
        def cancel_on_partial():
            deadline=time.monotonic()+a.request_timeout
            while not done.wait(.002) and time.monotonic()<deadline:
                if engine.flag and L.ot_mt_partial(engine.h,buf,len(buf))>0:
                    cancelled.append(dict(time=time.perf_counter(),partial_sha256=hashlib.sha256(buf.value).hexdigest()))
                    engine.cancel();return
        watcher=threading.Thread(target=cancel_on_partial,daemon=True);watcher.start()
        try:r=run(engine,longcase["target"],longcase["text"])
        finally:ended=time.perf_counter();done.set();watcher.join()
        check("cancel-after-fresh-partial",len(cancelled)==1 and r["code"]==2 and r["raw_output"]=="",output=r,cancelled=cancelled,
              cancel_seconds=ended-cancelled[0]["time"] if cancelled else None)
        stable=c.create_string_buffer(65536);n=L.ot_mt_partial(engine.h,stable,len(stable));snapshot=bytes(stable.value)
        time.sleep(.05);later=c.create_string_buffer(65536);m=L.ot_mt_partial(engine.h,later,len(later))
        check("no-late-partial-update",n==m and snapshot==later.value,partial_bytes=len(snapshot),
              note="The last partial remains readable; no new publication after completed cancellation.")
        r=run(engine,case["target"],case["text"]);check("reuse-after-mid-cancel",r["code"]==0 and r["raw_output"]==original,output=r)
        r=run(engine,"ru","A long input. "*10000)
        check("input-limit-empty",r["code"]==1 and r["raw_output"]=="",output=r)
        r=run(engine,case["target"],case["text"]);check("reuse-after-input-limit",r["code"]==0 and r["raw_output"]==original,output=r)
        engine.close();engine=None
        engine=ResearchGguf(library,a.model,budget=budget);r=run(engine,case["target"],case["text"])
        check("reload-same-greedy",r["code"]==0 and r["raw_output"]==original,output=r)
        save(dict(type="completed",checks=len(checks),finished=time.time(),two_engine_check=not a.skip_two_engine_check,
            limitations=["No cancellation API during model load","No app/Swift/phone/voice/memory-pressure acceptance",
                         "Functional examples do not establish translation quality","Full-budget profile is separate from product comparison"]))
    except BaseException as ex:
        save(dict(type="failed",error=str(ex),error_type=type(ex).__name__,checks_completed=len(checks),finished=time.time()));raise
    finally:
        if other is not None:other.close()
        if engine is not None:engine.close()
        stream.close()

if __name__=="__main__":main()
