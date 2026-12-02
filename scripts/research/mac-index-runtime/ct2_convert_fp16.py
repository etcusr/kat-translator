#!/usr/bin/env python3
"""Convert already pinned local OPUS Big HF checkpoints into new FP16 CT2 files.
No downloads and no in-place model overwrite. Converter 4.8.2 is a separately
recorded serialization tool; the inference candidates are pinned independently.
"""
import argparse
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import time

ROOT=Path(__file__).resolve().parents[3]
PYHOME=ROOT/"Dependencies/build/macos15/StandalonePython/python"
FROZEN=ROOT/"Dependencies/build/opus-gpu/OpusPython"
PAIR=ROOT/".build/pair-mt-env/lib/python3.11/site-packages"
def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):h.update(chunk)
    return h.hexdigest()
def save(p,v):
    t=p.with_suffix(p.suffix+".tmp");t.write_text(json.dumps(v,indent=2)+"\n");t.replace(p)
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--source",type=Path,default=ROOT/"model-store/research/opus-gpu-pinned")
    parser.add_argument("--manifest",type=Path,default=ROOT/".build/translation-experiments-2026-12-01/opus-model-manifest.json")
    args=parser.parse_args()
    if (sys.version_info[:2]!=(3,11) or Path(sys.executable).resolve()!= (PYHOME/"bin/python3.11").resolve()
            or os.environ.get("PYTHONPATH")!=str(PAIR)+os.pathsep+str(FROZEN)):
        env=dict(os.environ,PYTHONHOME=str(PYHOME),PYTHONPATH=str(PAIR)+os.pathsep+str(FROZEN),
                 PYTHONNOUSERSITE="1",PYTHONDONTWRITEBYTECODE="1",HF_HUB_OFFLINE="1",
                 TRANSFORMERS_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1",TOKENIZERS_PARALLELISM="false")
        os.execve(str(PYHOME/"bin/python3.11"),[str(PYHOME/"bin/python3.11"),"-S","-B",str(Path(__file__).resolve()),*sys.argv[1:]],env)
    if platform.system()!="Darwin" or subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()!="Apple M1 Max":
        raise RuntimeError("Only the designated M1 Max may execute the conversion")
    if os.environ.get("HF_HUB_OFFLINE")!="1" or os.environ.get("TRANSFORMERS_OFFLINE")!="1":
        raise RuntimeError("Offline conversion flags are required")
    out=args.output_root.resolve();out.mkdir(parents=True,exist_ok=False)
    state=dict(started=time.time(),status="preflight",directions=[])
    save(out/"conversion-state.json",state)
    try:
        import ctranslate2
        import torch
        if ctranslate2.__version__!="4.8.2":raise RuntimeError("Unexpected serialization tool version")
        torch.set_num_threads(4);torch.set_num_interop_threads(1)
        versions={name:importlib.metadata.version(name) for name in ("ctranslate2","torch","transformers","sentencepiece")}
        state["versions"]=versions
        state["module_paths"]={"ctranslate2":ctranslate2.__file__,"torch":torch.__file__}
        state["quantization"]="float16"
        input_records=json.loads(args.manifest.read_text())["artifacts"]
        selected=[r for r in input_records if r["path"].startswith("model-store/research/opus-gpu-pinned/")]
        for r in selected:
            p=ROOT/r["path"]
            if p.stat().st_size!=r["bytes"] or sha(p)!=r["sha256"]:raise RuntimeError("Pinned HF source changed: "+r["path"])
        state["input_artifacts"]=selected
        state["input_manifest_sha256"]=sha(args.manifest)
        state["script_sha256"]=sha(Path(__file__))
        save(out/"conversion-state.json",state)
        for direction in ("en-zle","zle-en"):
            source=args.source/direction
            if source.resolve()!=(ROOT/"model-store/research/opus-gpu-pinned"/direction).resolve():
                raise RuntimeError("Custom source requires an independently verified manifest")
            target=out/direction
            entry=dict(direction=direction,started=time.time(),status="converting")
            state["directions"].append(entry);save(out/"conversion-state.json",state)
            converter=ctranslate2.converters.TransformersConverter(str(source),
                copy_files=["source.spm","target.spm","vocab.json","tokenizer_config.json"],
                trust_remote_code=False)
            converter.convert(str(target),quantization="float16",force=False)
            license_path=ROOT/"model-store/downloads/opus-big"/direction/"LICENSE-CC-BY-4.0.txt"
            shutil.copy2(license_path,target/license_path.name)
            entry["artifacts"]=[dict(path=str(p.relative_to(out)),bytes=p.stat().st_size,sha256=sha(p))
                                for p in sorted(target.iterdir()) if p.is_file()]
            for required in ("model.bin","config.json","shared_vocabulary.json","source.spm","target.spm"):
                if not (target/required).is_file():raise RuntimeError("Missing converted package file: "+required)
            entry.update(status="completed",finished=time.time());save(out/"conversion-state.json",state)
            print(json.dumps(entry),flush=True)
        state.update(status="completed",finished=time.time())
        save(out/"conversion-state.json",state)
        save(out/"model-manifest.json",dict(source_manifest_sha256=sha(args.manifest),converter_versions=versions,
            method="TransformersConverter, existing original checkpoint to float16; never INT8 dequantization",
            artifacts=[a for d in state["directions"] for a in d["artifacts"]]))
    except BaseException as error:
        state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        save(out/"conversion-state.json",state);raise
if __name__=="__main__":
    main()
