#!/usr/bin/env python3
"""Future isolated component probe for ACTUAL built product resources.

seal runs with the owner's Python and hashes the new built app only.
probe must run using that app's copied OpusPython executable, exact PYTHONHOME
and one independent IndexPython or OpusPython path. No product main app is launched.
Default is model-free imports; --models is a separate explicit inference gate.
"""
import argparse, hashlib, importlib, importlib.metadata, importlib.util, json, os, pathlib, platform, subprocess, sys
P=pathlib.Path
OPUS_ORACLES=P(__file__).resolve().with_name("opus_selected_oracles.json")
OPUS_ORACLES_SHA="9bb2fcf15813138932a870bf17b0ca7b523057cceed9ef1148d6c66c86b76306"
PARENT=P("<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
PROFILES={
 "direct":dict(mlx="0.32.5",minimum="27.0",bundle="org.openoffline.translator.mac",tls=True),
 "store":dict(mlx="0.32.5",minimum="27.0",bundle="app.kattranslator",tls=False),
 "compatible":dict(mlx="0.32.2",minimum="15.0",bundle="org.openoffline.translator.mac",tls=True)}
CASES=[
 dict(id="known-ru-en",source="ru",target="en",texts=["Спасибо за помощь.","До встречи завтра."]),
 dict(id="known-en-ru",source="en",target="ru",texts=["Thank you for your help.","See you tomorrow."])]
def require(ok,message):
 if not ok:raise RuntimeError(message)
def sha(path):
 h=hashlib.sha256()
 with P(path).open("rb") as f:
  while b:=f.read(8*1024*1024):h.update(b)
 return h.hexdigest()
def read(path):return json.loads(P(path).read_text())
def selected_oracles():
 value=read(OPUS_ORACLES)
 require(sha(OPUS_ORACLES)==OPUS_ORACLES_SHA and value["schema"]=="kat.e11.opus-selected-oracles.v1",
         "Exact selected scalar/batch oracle required")
 return value
def owned(path):
 p=P(path).resolve()
 require(p.is_relative_to(PARENT),"Path outside the accepted research parent")
 child=p.relative_to(PARENT).parts[0]
 require(child.startswith("KatMLXAcceptance-E11-"),"Dedicated E11 child required")
 return p
def verify_json(path,expected):
 p=owned(path);require(sha(p)==expected,"Input JSON changed");return read(p)
def verify_file(path,pin):
 p=P(path)
 require(p.is_file() and not p.is_symlink() and p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Changed model file")
def safe_relative(value):
 p=P(value);require(not p.is_absolute() and ".." not in p.parts,"Unsafe relative path");return p
def seal(a):
 import plistlib
 require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
 snapshot=verify_json(a.snapshot,a.snapshot_sha256)
 oracle=selected_oracles()
 require(snapshot["schema"]=="kat.e11.product-profile-inputs.v1" and snapshot.get("comparison")=="unchanged",
         "Use the successful postbuild unchanged-input snapshot")
 app=owned(a.app);contents=app/"Contents";info=plistlib.loads((contents/"Info.plist").read_bytes());spec=PROFILES[a.profile]
 require(info["CFBundleIdentifier"]==spec["bundle"] and info["LSMinimumSystemVersion"]==spec["minimum"],"Wrong product profile")
 for worker in ["IndexMLX/index_mlx.py","IndexMLX/index_glossary.py","OpusGPU/opus_gpu.py"]:
  relative="Resources/"+("IndexPython/" if worker.startswith("IndexMLX/") else "OpusPython/")+P(worker).name
  require(sha(contents/relative)==snapshot["sources"]["shared/native/"+worker]["sha256"],"Worker differs from selected shipping source")
 require(snapshot["sources"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
         "Selected shipping source does not match the admitted E09 worker")
 resources={}
 for p in sorted(contents.rglob("*")):
  if p.is_file():
   require(p.resolve().is_relative_to(contents),"External link in product resources")
   resources[str(p.relative_to(contents))]={"bytes":p.stat().st_size,"sha256":sha(p)}
 required=["MacOS/OpusPython","Frameworks/libpython3.11.dylib","Frameworks/OpusRuntime.framework/OpusRuntime",
           "Resources/python/lib/python3.11/os.py","Resources/IndexPython/index_mlx.py","Resources/OpusPython/opus_gpu.py"]
 require(all(x in resources for x in required) and len(resources)>100,"Incomplete product seal")
 out=owned(a.output);require(not out.exists(),"Refusing to overwrite product seal");out.parent.mkdir(parents=True,exist_ok=True)
 value=dict(schema="kat.e11.product-resource-seal.v1",host_id="m1-max",profile=a.profile,app=str(app),
  selected_commit=snapshot["selected_commit"],source_snapshot=dict(path=str(P(a.snapshot).resolve()),sha256=a.snapshot_sha256),
  resources=resources,opus_oracles=oracle,helper_sha256=sha(P(__file__)),scope="Actual built product bytes; signature/dependency/OS audits remain separate gates")
 with out.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,sort_keys=True);f.write("\n")
 print(json.dumps({"seal":str(out),"sha256":sha(out),"files":len(resources),"status":"sealed_not_executed"}))
def models(stage,worker):
 base=owned(stage["host_root"])
 require(stage["schema"]=="kat.e11.fixture-stage.v1","Use the successful E11 public fixture stage")
 if worker=="index":
  root=base/"model";pins={x["relative"]:{k:x[k] for k in ("bytes","sha256")} for x in stage["index_copies"]}
  require(len(pins)==8,"Expected eight verified Index parts")
 else:
  relative=safe_relative(stage["paths"]["big"]);root=base/relative
  pins={str(P(k).relative_to(relative)):v for k,v in stage["files"].items() if P(k).is_relative_to(relative)}
  require(len(pins)==18,"Expected eighteen Big parts")
 require(root.resolve().is_relative_to(base),"Model root escaped owned fixture")
 actual_files={str(p.relative_to(root)) for p in root.rglob("*") if p.is_file()}
 require(actual_files==set(pins),"Model file inventory differs from the verified stage")
 for relative,pin in pins.items():
  p=root/safe_relative(relative);require(p.resolve().is_relative_to(base),"Model input escaped owned fixture");verify_file(p,pin)
 return root
def probe(a):
 receipt=verify_json(a.seal,a.seal_sha256)
 require(receipt["schema"]=="kat.e11.product-resource-seal.v1" and receipt["host_id"]=="m1-max","Wrong product seal")
 require(sha(P(__file__))==receipt["helper_sha256"],"Use the exact source helper that sealed the product")
 oracle=selected_oracles()
 require(receipt["opus_oracles"]==oracle and
         receipt["resources"]["Resources/OpusPython/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
         "Actual packaged worker/oracle policy changed")
 app=owned(receipt["app"]);contents=app/"Contents";resources=contents/"Resources";spec=PROFILES[receipt["profile"]]
 require(P(sys.executable).resolve()==(contents/"MacOS/OpusPython").resolve(),"Run the actual packaged executable")
 require(sys.flags.no_site and sys.flags.dont_write_bytecode,"Use -S -B")
 require(P(os.environ["PYTHONHOME"]).resolve()==resources/"python","Wrong actual packaged stdlib")
 package=resources/("IndexPython" if a.worker=="index" else "OpusPython")
 require(os.environ.get("PYTHONPATH")==str(package),"Use exactly one packaged dependency path")
 actual_files={str(p.relative_to(contents)) for p in contents.rglob("*") if p.is_file()}
 require(actual_files==set(receipt["resources"]),"Actual bundle file inventory changed after seal")
 for relative,pin in receipt["resources"].items():
  p=contents/safe_relative(relative)
  require(p.resolve().is_relative_to(contents) and p.is_file() and p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],
          "Actual product resources changed")
 for name in ["HF_HUB_OFFLINE","TRANSFORMERS_OFFLINE","HF_HUB_DISABLE_TELEMETRY"]:
  require(os.environ.get(name)=="1","Offline environment must be set before imports")
 result=dict(schema="kat.e11.packaged-component-probe.v1",profile=receipt["profile"],worker=a.worker,
  actual_pid=os.getpid(),python=platform.python_version(),os_version=platform.mac_ver()[0],machine=platform.machine(),
  executable=sys.executable,app=str(app),
  selected_commit=receipt["selected_commit"],resource_seal_sha256=a.seal_sha256,
  mode="functional_component_smoke" if a.models else "model_free_imports",
  opus_policy=oracle["policy"],opus_generation_observation="source/byte pin plus exact outputs; generate is not instrumented here",
  scope="Packaged component process on current M1 OS; not the product main app, Store submission, macOS15 execution, live audio or timing comparison")
 if not spec["tls"]:
  require(platform.python_version()=="3.11.17","Unexpected Store interpreter")
  require(importlib.util.find_spec("_ssl") is None and importlib.util.find_spec("_hashlib") is None,"TLS extensions unexpectedly available")
  result["no_tls_extensions"]=True
 if a.worker=="index":
  import index_mlx
  import mlx.core as mx
  import mlx_lm
  from omlx.custom_kernels.qwen35_prefill import fast as prefill
  from omlx.custom_kernels.decode_fast import fast as decode
  require(importlib.metadata.version("mlx")==spec["mlx"] and importlib.metadata.version("mlx-metal")==spec["mlx"],"Wrong profile MLX versions")
  require(prefill._ext is not None and decode._ext is not None,"Packaged native kernels missing")
  result["versions"]={k:importlib.metadata.version(k) for k in ["mlx","mlx-metal","mlx-lm","omlx"]}
  if not spec["tls"]:
   ssl=sys.modules["ssl"];require(getattr(ssl,"OPENSSL_VERSION",None)=="","Expected production offline SSL adapter")
   try:ssl.SSLContext()
   except RuntimeError:result["production_offline_tls_adapter_rejects_context"]=True
   else:raise RuntimeError("Offline TLS adapter unexpectedly accepted a context")
 else:
  import opus_gpu
  import torch
  from transformers import MarianTokenizer, MarianMTModel
  import sacremoses
  require(torch.backends.mps.is_available(),"MPS unavailable")
  result["versions"]={k:importlib.metadata.version(k) for k in ["torch","transformers","sacremoses"]}
  result["mps_available"]=True
 if a.models:
  require(a.stage is not None and a.stage_sha256 is not None,"Explicit verified public fixture stage required")
  stage=verify_json(a.stage,a.stage_sha256);model=models(stage,a.worker)
  result["fixture_stage_sha256"]=a.stage_sha256;result["model"]=str(model);rows=[]
  if a.worker=="index":
   e=index_mlx.Engine(str(model))
   try:
    for case in CASES:
     source=" ".join(case["texts"])
     prefix="<|im_start|>user\n请将以下文本翻译为"+{"en":"英语","ru":"俄语"}[case["target"]]+"，直接输出翻译结果，不要进行任何解释。\n\n"
     suffix="<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
     count=e.count(prefix,source,suffix);code,text,first=e.run(prefix,source,suffix,lambda:False)
     require(code==0 and text and 0<count<=1536,"Packaged Index translation failed")
     rows.append(dict(id=case["id"],source=source,target=case["target"],code=code,text=text,prompt_tokens=count,first_token_seconds=first))
   finally:e.close()
   result["production_mtp2_engine_loaded"]=True
  else:
   relative=safe_relative(stage["paths"]["big"])
   stage_big={str(P(k).relative_to(relative)):v for k,v in stage["files"].items() if P(k).is_relative_to(relative)}
   require(stage_big==oracle["modelFiles"] and len(stage_big)==18,"Selected scalar/batch oracle model pins differ")
   e=opus_gpu.Engine(str(model))
   try:
    for case in oracle["scalar"]:
     response=e.run(dict(source=case["source"],target=case["target"],text=case["text"]))
     row=dict(kind="known-scalar-bridge",id=case["id"],input=case["text"],source=case["source"],
              target=case["target"],expected_beam=case["beam"],response=response,expected=case["expected"])
     rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
     require(response.get("code")==0 and response.get("device")=="mps:0" and
             response.get("precision")=="float16" and response.get("text")==case["expected"],
             "Packaged selected scalar differs from its independent bridge oracle")
    ready=oracle["ready"]
    batch=e.run_batch(dict(source=ready["source"],target=ready["target"],command="run_batch",id=1,texts=ready["inputs"]))
    row=dict(kind="known-E05-batch8-beam5",inputs=ready["inputs"],response=batch,expected=ready["outputs"])
    rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
    require(batch.get("code")==0 and len(batch.get("items",[]))==8 and
            all(x.get("code")==0 and x.get("text")==expected for x,expected in zip(batch["items"],ready["outputs"])),
            "Packaged ready batch differs from the retained actual batch8/beam5 oracle")
    case=oracle["scalar"][0]
    reuse=e.run(dict(source=case["source"],target=case["target"],text=case["text"]))
    row=dict(kind="scalar-reuse-after-ready",id=case["id"],response=reuse,expected=case["expected"])
    rows.append(row);print("E11_PROFILE_OUTPUT "+json.dumps(row,ensure_ascii=False),file=sys.stderr)
    require(reuse.get("code")==0 and reuse.get("text")==case["expected"],"Scalar reuse differs from its independent oracle")
   finally:
    e.models.clear();torch.mps.synchronize();torch.mps.empty_cache()
  result["outputs"]=rows
 origins={}
 for name,module in list(sys.modules.items()):
  if name=="index_mlx" or name=="opus_gpu" or name.split(".")[0] in ["mlx","mlx_lm","omlx","torch","transformers"]:
   value=getattr(module,"__file__",None)
   if value:
    p=P(value).resolve();require(p.is_relative_to(contents),"Host runtime import escaped packaged product: "+name)
    origins[name]=str(p.relative_to(contents))
 result["import_origins"]=origins;result["status"]="passed";print(json.dumps(result,ensure_ascii=False,indent=2))
def main():
 ap=argparse.ArgumentParser(description=__doc__);sub=ap.add_subparsers(dest="action",required=True)
 p=sub.add_parser("seal")
 p.add_argument("--profile",choices=PROFILES,required=True)
 for name in ["app","snapshot","output"]:p.add_argument("--"+name,type=P,required=True)
 p.add_argument("--snapshot-sha256",required=True)
 p=sub.add_parser("probe")
 p.add_argument("--seal",type=P,required=True);p.add_argument("--seal-sha256",required=True)
 p.add_argument("--worker",choices=["index","opus"],required=True);p.add_argument("--models",action="store_true")
 p.add_argument("--stage",type=P);p.add_argument("--stage-sha256")
 a=ap.parse_args();globals()[a.action](a)
if __name__=="__main__":main()
