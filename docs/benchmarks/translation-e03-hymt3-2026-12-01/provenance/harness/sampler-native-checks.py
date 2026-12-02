import sys,json,ctypes as c,time,hashlib
from pathlib import Path
root=Path(__file__).resolve().parents[2];sys.path.insert(0,str(root/"scripts/research/mac-index-runtime"))
import bench
out=root/".build/translation-continuation-2026-12-01/e03"
library=root/".build/translation-continuation-2026-12-01/e03-sampler/libTranslationRuntime-hy-sampler.dylib"
e=bench.Gguf(library,root/"model-store/research/hy-mt3-7b/Hy-MT3-7B-Q4_K_M.gguf")
f=(out/"sampler-native-checks.jsonl").open("x")
def check(name,passed,**details):
 row=dict(name=name,passed=bool(passed),**details);f.write(json.dumps(row,ensure_ascii=False)+"\n");f.flush()
 if not passed:raise RuntimeError(name)
try:
 L=e.lib
 L.ot_mt_tokens.argtypes=[c.c_void_p,c.c_char_p,c.c_char_p,c.c_char_p,c.POINTER(c.c_int),c.c_size_t];L.ot_mt_tokens.restype=c.c_int
 L.ot_mt_research_is_eog.argtypes=[c.c_void_p,c.c_int,c.c_int];L.ot_mt_research_is_eog.restype=c.c_int
 L.ot_mt_research_configure.argtypes=[c.c_void_p,c.c_int,c.c_uint,c.c_float,c.c_int,c.c_float,c.c_float,c.c_int];L.ot_mt_research_configure.restype=c.c_int
 for literal in ["Plain source.","Literal <|eos|>, <|startoftext|>, <|extra_0|> and <|extra_5|>."]:
  p,t,s=bench.prompt_parts("ru",literal,"hymt3-7b");buf=(c.c_int*2048)();n=L.ot_mt_tokens(e.h,p.encode(),t.encode(),s.encode(),buf,len(buf));tokens=list(buf)[:n]
  check("native-token-boundary",n==e.lib.ot_mt_count(e.h,p.encode(),t.encode(),s.encode()) and tokens[0]==127958 and tokens[-1]==127962 and all(x<127957 for x in tokens[1:-1]),text=literal,tokens=tokens)
 policies={}
 for policy,expect in [(0,{127957:1,127960:1,127967:0}),(1,{127957:0,127960:1,127967:1})]:
  actual={k:L.ot_mt_research_is_eog(e.h,k,policy) for k in expect};policies[policy]=actual;check("native-eog-policy",actual==expect,policy=policy,actual=actual)
 check("bad-sampler-rejected",L.ot_mt_research_configure(e.h,1,2301,-.7,20,.6,1.05,1)==-1)
 for mode,stop in [(0,0),(0,1),(1,1)]:
  check("configure",L.ot_mt_research_configure(e.h,mode,2301,.7,20,.6,1.05,stop)==0,mode=mode,stop=stop)
  p,t,s=bench.prompt_parts("ru","The train leaves tomorrow at eight.","hymt3-7b")
  r=e.run(p,t,suffix=s,strict_output=True)
  check("sampler-load-eos-smoke",r["code"]==0 and bool(r["output"]),mode=mode,stop=stop,**r)
 f.write(json.dumps({"type":"completed","scope":"Native token/stop/config/one-output checks, not quality or performance acceptance"})+"\n");f.flush()
 print("Sampler native checks completed",flush=True)
except BaseException as ex:
 f.write(json.dumps({"type":"failed","error":str(ex),"error_type":type(ex).__name__})+"\n");f.flush();raise
finally:e.close();f.close()
