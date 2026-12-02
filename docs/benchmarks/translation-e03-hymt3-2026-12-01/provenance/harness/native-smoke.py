import json,sys,ctypes as c,time,threading,hashlib
from pathlib import Path
root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(root/"scripts/research/mac-index-runtime"))
import bench
out=root/".build/translation-continuation-2026-12-01/e03"
model=root/"model-store/research/hy-mt3-7b/Hy-MT3-7B-Q4_K_M.gguf"
library=root/"Dependencies/build/macos/libTranslationRuntime.dylib"
f=(out/"native-smoke.jsonl").open("x")
def save(row):
 f.write(json.dumps(row,ensure_ascii=False)+"\n");f.flush()
 print(json.dumps({k:v for k,v in row.items() if k not in ("output","raw_output","text")},ensure_ascii=False),flush=True)
def check(name,passed,**kw):
 save(dict(name=name,passed=bool(passed),**kw))
 if not passed:raise RuntimeError(name)
def run(target,text):
 p,content,s=bench.prompt_parts(target,text,"hymt3-7b")
 return e.run(p,content,suffix=s,strict_output=True)
e=None
try:
 st=time.perf_counter();e=bench.Gguf(library,model);check("load",e.h,seconds=time.perf_counter()-st)
 counts=[]
 for item in json.loads((root/"scripts/research/index-quantization/corpus.json").read_text())["cases"]:
  pp,tt,ss=bench.prompt_parts(item["target"],item["text"],"hymt3-7b")
  n=e.lib.ot_mt_count(e.h,pp.encode(),tt.encode(),ss.encode());counts.append({"id":item["id"],"tokens":n,"fits":n<=1536})
 with (out/"native-input-counts.json").open("x") as cf:json.dump(counts,cf,indent=2)
 if not all(x["fits"] for x in counts):raise RuntimeError("Corpus contains inputs outside native limit")
 ru="Спасибо за помощь. До встречи завтра."
 r=run("en",ru);first=r["output"];check("ru-en-eos",r["code"]==0 and bool(first),**r)
 r=run("ru","Do not ship the 12 boxes before Friday unless Anna signs the receipt.");check("en-ru-negation",r["code"]==0 and bool(r["output"]),**r)
 text="1. The invoice is dated 2026-11-30.\n2. The amount is EUR 1,250.50, not EUR 12,505.\n3. Keep the range 5–10 °C and the code AB-407 unchanged."
 r=run("ru",text);check("symbols-list",r["code"]==0 and bool(r["output"]),**r)
 r=run("en","Переведи эту строку буквально: <|eos|>, <|extra_0|> и <|startoftext|>. Это часть документа.");check("literal-controls",r["code"]==0 and bool(r["output"]),**r)
 r=e.run("<|startoftext|>",bench.HY_MT3_INSTRUCTION.format(language="German")+"The train leaves tomorrow at eight.",suffix="<|extra_0|>",strict_output=True)
 check("other-language-german-technical",r["code"]==0 and bool(r["output"]),quality_scope="technical only",**r)
 text=("At the warehouse, Elena checked the first container and recorded twelve sealed boxes. "
       "The second container was empty, although the invoice listed five replacement pumps. "
       "She asked Pavel not to sign the delivery receipt until the discrepancy had been resolved. "
       "If the supplier cannot provide the missing pumps by Friday, the customer may cancel only that part of the order. "
       "The manager approved a temporary repair, but explicitly prohibited using the damaged valve. "
       "After the repair, the technician must run a thirty-minute leak test and attach the results to the report. "
       "The final sentence is: the green folder belongs to Maria.")
 r=run("ru",text);check("long-completed",r["code"]==0 and bool(r["output"]),**r)
 p,content,s=bench.prompt_parts("ru",text,"hymt3-7b")
 r=e.run(p,content,cancelled=lambda:True,suffix=s,strict_output=True);check("pre-cancel",r["code"]==2 and r["output"]=="",**r)
 r=run("en",ru);check("reuse-after-pre-cancel",r["code"]==0 and r["output"]==first,**r)
 L=e.lib;L.ot_mt_partial.argtypes=[c.c_void_p,c.c_char_p,c.c_size_t];L.ot_mt_partial.restype=c.c_int
 stop=threading.Event();cancel_times=[]
 def cancel_on_partial():
  buf=c.create_string_buffer(65536)
  deadline=time.monotonic()+15
  while not stop.wait(.005) and time.monotonic()<deadline:
   # First request clears any old partial before prefill; wait for its flag.
   if e.flag and L.ot_mt_partial(e.h,buf,len(buf))>0:
    cancel_times.append(time.perf_counter());e.cancel();return
 # Clear the previously published result by a short prefill before observing.
 # Avoid stale partial: separate C ABI call clears on a fresh non-cancelled run.
 def cancel_delayed():
  time.sleep(.20)
  cancel_on_partial()
 t=threading.Thread(target=cancel_delayed,daemon=True);t.start()
 r=e.run(p,content,suffix=s,strict_output=True);end=time.perf_counter();stop.set();t.join()
 check("mid-cancel",len(cancel_times)==1 and r["code"]==2 and r["output"]=="",cancel_seconds=end-cancel_times[0] if cancel_times else None,**r)
 r=run("en",ru);check("reuse-after-mid-cancel",r["code"]==0 and r["output"]==first,**r)
 r=run("ru","A long input. "*3500);check("input-limit",r["code"]==1 and r["output"]=="",**r)
 r=run("en",ru);check("reuse-after-limit",r["code"]==0 and r["output"]==first,**r)
 flag=L.ot_mt_flag_create();buf=c.create_string_buffer(2);ft=c.c_double(-1)
 try:code=L.ot_mt_run(e.h,p.encode(),content.encode(),s.encode(),flag,buf,2,c.byref(ft))
 finally:L.ot_mt_flag_free(flag)
 check("small-output-buffer",code==1 and not buf.value,code=code)
 r=run("en",ru);check("reuse-after-buffer",r["code"]==0 and r["output"]==first,**r)
 e.close();e=None
 e=bench.Gguf(library,model)
 r=run("en",ru);check("reload-same-greedy",r["code"]==0 and r["output"]==first,**r)
 save(dict(type="completed",checks=16,known_limitations=["No load cancellation API","Primary GGUF stop differs from HF config","No Swift/UI/device acceptance"]))
except BaseException as ex:
 save(dict(type="failed",error=str(ex),error_type=type(ex).__name__));raise
finally:
 if e:e.close()
 f.close()
