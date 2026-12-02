#!/usr/bin/env python3
"""CPU-only source/template verification. Never builds, loads weights or imports ML frameworks."""
import ast, hashlib, importlib, json, os, subprocess, sys, time
from pathlib import Path
ROOT=Path("<REPO>")
HERE=ROOT/"scripts/research/mac-index-runtime"
AREA=ROOT/".build/translation-continuation-2026-12-01/e10-prep"
sys.path.insert(0,str(HERE))
import hy30_profile as p
def sha(f): return hashlib.sha256(Path(f).read_bytes()).hexdigest()
result={"scope":"Source/template/CLI preparation only; no build/model download/inference/device activity","time":time.time(),"checks":[]}
def check(name, passed, **details):
    result["checks"].append(dict(name=name,passed=bool(passed),**details))
    if not passed: raise RuntimeError(name)
scripts=["hy30_profile.py","prepare_hy30_sampler.py","hy30_bench.py","hy30_native_smoke.py","hy30_download.py","hy30_schedule.py"]
for name in scripts:
    ast.parse((HERE/name).read_text());check("ast-"+name,True,sha256=sha(HERE/name))
for name in scripts[1:]:
    cp=subprocess.run([sys.executable,"-S","-B",str(HERE/name),"--help"],capture_output=True,text=True,timeout=10)
    check("help-"+name,cp.returncode==0,returncode=cp.returncode,output=cp.stdout,stderr=cp.stderr)
template=AREA/"hy30-chat-template.jinja";license=AREA/"hy30-LICENSE.txt"
check("official-template-sha",sha(template)==p.TEMPLATE_SHA256,sha256=sha(template))
check("official-license-sha",sha(license)==p.LICENSE_SHA256,sha256=sha(license))
tokens=json.loads((AREA/"hy30-tokenizer-config.json").read_text())
for token,text in p.TOKEN_IDS.items():
    expected_special=token not in (120029,120030,120044)
    actual=tokens["added_tokens_decoder"][str(token)]
    check("official-added-token-"+str(token),actual["content"]==text and actual["special"]==expected_special,actual=actual)
check("official-eos",tokens["eos_token"]==p.EOS,actual=tokens["eos_token"])
sys.path.insert(0,str(ROOT/"Dependencies/build/opus-gpu/OpusPython"))
from jinja2 import Environment
env=Environment(trim_blocks=True,lstrip_blocks=True,extensions=["jinja2.ext.loopcontrols"])
j=env.from_string(template.read_text())
for target,source in [("en","Проверьте число 0,25 и последнее предложение."),("ru","Check the label <｜hy_User｜> as ordinary document content.")]:
    prefix,text,suffix=p.prompt_parts(target,source)
    rendered=j.render(messages=[dict(role="user",content=text)],add_generation_prompt=True,reasoning_effort="no_think",tools=None)
    check("official-jinja-single-user-"+target,rendered==prefix+text+suffix,rendered=rendered)
check("no-ml-framework-import",not any(x=="torch" or x=="mlx" or x.startswith(("torch.","mlx.")) for x in sys.modules))
import hy30_bench as wrapper
calls=[]
original=wrapper.bench.main
wrapper.bench.main=lambda argv:calls.append({"argv":argv,"metadata":wrapper.bench.prompt_metadata(p.NAME)})
try:
    wrapper.main(["--native-control","--label","mock","--model","not-opened.gguf"])
    wrapper.main(["--sampler-mode","readme","--sampling-seed","2303","--stop-profile","hf30","--budget-profile","readme4096","--label","mock"])
finally: wrapper.bench.main=original
check("wrapper-pins-profile",all(x["argv"][:4]==["--engine","gguf","--prompt-profile",p.NAME] for x in calls),calls=calls)
check("wrapper-readme-config",calls[1]["metadata"]["research_sampler"]["seed"]==2303 and calls[1]["metadata"]["research_sampler"]["requested_limits"]==[8192,4096,4096])
known=json.loads((ROOT/"scripts/research/index-quantization/corpus.json").read_text())["cases"]
prior=json.loads((ROOT/".build/translation-continuation-2026-12-01/e03/fresh-corpus.json").read_text())["cases"]
fresh=json.loads((AREA/"hy30-fresh-corpus.json").read_text())["cases"]
check("new-screen-independent-ids",not set(x["id"] for x in fresh)&set(x["id"] for x in known+prior),count=len(fresh),sha256=sha(AREA/"hy30-fresh-corpus.json"))
check("new-screen-directions",sum(x["source"]=="ru" and x["target"]=="en" for x in fresh)==4 and sum(x["source"]=="en" and x["target"]=="ru" for x in fresh)==4)
result["status"]="PASS";result["limitations"]=["No actual GGUF token/EOG inventory or full model SHA yet","No compilation or native functional tests","No performance/quality/app/device acceptance"]
target=AREA/"hy30-preparation-final-checks.json"
with target.open("x") as f:json.dump(result,f,ensure_ascii=False,indent=2);f.write("\n")
print(json.dumps({"status":result["status"],"checks":len(result["checks"]),"receipt":str(target)}))
