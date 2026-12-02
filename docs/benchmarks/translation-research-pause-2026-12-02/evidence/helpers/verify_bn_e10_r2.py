"""Fresh read-only accepted Bn audit for E10. Execute only in a quiet M1 window."""
import argparse, datetime, hashlib, json, os, platform, subprocess, time
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument("--output",type=Path,required=True)
a=p.parse_args()
root=Path.cwd()
if platform.system()!="Darwin" or subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()!="Apple M1 Max":
    raise RuntimeError("Designated M1 Max required")
if a.output.exists(): raise FileExistsError(a.output)
def sha(path):
    h=hashlib.sha256()
    with path.open("rb") as f:
        for part in iter(lambda:f.read(8*1024*1024),b""): h.update(part)
    return h.hexdigest()
area=root/".build/translation-continuation-2026-12-01"
historical_path=area/"e03/bn-input-verification.json"
historical=json.loads(historical_path.read_text())
assert historical["status"]=="PASS"
old={entry["path"]:entry for entry in historical["files"]}
runtime=root/"Dependencies/build/index-mlx/IndexPython"
manifest_path=root/"Dependencies/build/index-mlx/runtime-files.json"
manifest=json.loads(manifest_path.read_text())
lock=json.loads((root/"Dependencies/index-mlx.lock.json").read_text())
assert manifest["inventory_sha256"]==lock["runtime_profiles"]["modern"]["frozen_inventory_sha256"]
assert manifest["inventory_sha256"]==old["Dependencies/build/index-mlx/IndexPython"]["inventory_sha256"]
started=time.time();bad=[];files=[];count=0
for name,entry in manifest["files"].items():
    path=runtime/name
    if not path.is_file() or path.stat().st_size!=entry["bytes"] or sha(path)!=entry["sha256"]: bad.append(name)
    count+=1
declared=set(manifest["files"])
actual={str(path.relative_to(runtime)) for path in runtime.rglob("*") if path.is_file()}
extra=sorted(name for name in actual-declared if Path(name).name!=".DS_Store")
missing=sorted(declared-actual)
if extra or missing: bad += ["unmanifested:"+name for name in extra]+["missing:"+name for name in missing]
files.append({"path":"Dependencies/build/index-mlx/IndexPython","file_count":count,"inventory_sha256":manifest["inventory_sha256"],"mismatches":bad,"unexpected_files":extra,"missing_files":missing,"excluded_only":["undeclared Finder .DS_Store; declared files always hash-checked"]})
model_manifest_path=root/".build/translation-experiments-2026-12-01/model-manifest.json"
model=json.loads(model_manifest_path.read_text())
for entry in model["artifacts"]:
    if not entry["path"].startswith("model-store/research/index9b-mlx-60fdfb/"): continue
    path=root/entry["path"]
    if path.stat().st_size!=entry["bytes"] or sha(path)!=entry["sha256"]: raise RuntimeError("Model mismatch: "+entry["path"])
    files.append(entry)
for rel in [".build/mac-index-runtime/libmetrics.dylib","Dependencies/index-mlx.lock.json","scripts/research/mac-index-runtime/bench.py","shared/native/IndexMLX/index_mlx.py","scripts/research/index-quantization/corpus.json"]:
    path=root/rel;entry={"path":rel,"bytes":path.stat().st_size,"sha256":sha(path)}
    if rel in old and entry["sha256"]!=old[rel]["sha256"]: raise RuntimeError("Accepted input changed: "+rel)
    files.append(entry)
control=area/"e03-frozen-inputs/libTranslationRuntime.dylib"
assert sha(control)=="33ffc844a5c26371835c808825d93c9672e15985faa91b313d175c3a75832abe"
files.append({"path":str(control.relative_to(root)),"bytes":control.stat().st_size,"sha256":sha(control),"scope":"Preserved d812 native comparator, not MLX execution backend"})
record={"schema":2,"status":"PASS" if not bad else "FAIL","created":datetime.datetime.now().astimezone().isoformat(),"started":started,"ended":time.time(),"hardware":"Apple M1 Max","files":files,"Bn":"Index9B / MLX0.32.5 / MTP2","B0_preserved":".build/translation-experiments-2026-12-01/baseline/IndexPython","scope":"Fresh full actual runtime/model hash audit, exact declared runtime file set including declared .DS_Store, ignoring only undeclared Finder .DS_Store; no model load","reference":{"path":str(historical_path),"sha256":sha(historical_path)},"model_manifest":{"path":str(model_manifest_path),"sha256":sha(model_manifest_path)},"runtime_manifest":{"path":str(manifest_path),"sha256":sha(manifest_path)},"helper_sha256":sha(Path(__file__))}
with a.output.open("x") as f: json.dump(record,f,ensure_ascii=False,indent=2);f.write("\n")
print(json.dumps({"status":record["status"],"output":str(a.output),"sha256":sha(a.output),"runtime_files":count,"unexpected_files":extra,"missing_files":missing,"model_artifacts":sum(x["path"].startswith("model-store/") for x in files)}))
if bad: raise RuntimeError("Runtime input mismatch")
