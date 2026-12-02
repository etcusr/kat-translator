#!/usr/bin/env python3
"""Download exact official directional OPUS revisions and convert originals to FP16.
Run only in an allocated M1 Max preparation window. Downloads ~2.0 GB, sequentially.
All writes are new experiment files. Historical shipping INT8 weights stay unchanged.
"""
import argparse
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import urllib.parse
import urllib.request

from ct2_series import ROOT,RESEARCH,PYHOME,PYTHON,FROZEN,guard,sha,save,artifact
PAIR=ROOT/".build/pair-mt-env/lib/python3.11/site-packages"

def verify(path,pin):
    if not path.is_file() or path.stat().st_size!=pin["size"]:return False
    if "lfs" in pin:return sha(path)==pin["lfs"]["sha256"]
    data=path.read_bytes()
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()==pin["blobId"]

def fetch(path,pin,url,record,persist):
    if path.exists():
        if not verify(path,pin):raise RuntimeError("Existing source file differs from its pin: "+str(path))
        record.update(status="verified-existing",artifact=artifact(path));persist();return
    partial=path.with_suffix(path.suffix+".partial")
    if partial.exists() and partial.stat().st_size==pin["size"]:
        if not verify(partial,pin):raise RuntimeError("Complete partial file has an invalid digest: "+str(partial))
        partial.replace(path);record.update(status="verified-resumed",artifact=artifact(path));persist();return
    attempts=record.setdefault("attempts",[])
    for attempt in range(1,4):
        offset=partial.stat().st_size if partial.exists() else 0
        if offset>pin["size"]:raise RuntimeError("Partial download exceeds pinned size")
        row=dict(number=attempt,started=time.time(),offset=offset);attempts.append(row);persist()
        try:
            request=urllib.request.Request(url,headers={"Range":"bytes="+str(offset)+"-"} if offset else {})
            with urllib.request.urlopen(request,timeout=60) as response:
                status=response.status
                if offset and status==206:
                    if not response.headers.get("Content-Range","").startswith("bytes "+str(offset)+"-"):
                        raise RuntimeError("Invalid resumed Content-Range")
                    mode="ab"
                else:
                    if status!=200:raise RuntimeError("Unexpected HTTP status: "+str(status))
                    mode="wb"
                with partial.open(mode) as stream:
                    while True:
                        chunk=response.read(1024*1024)
                        if not chunk:break
                        stream.write(chunk)
                        if stream.tell()>pin["size"]:raise RuntimeError("Download exceeds pinned size")
            if not verify(partial,pin):raise RuntimeError("Source size/digest mismatch")
            partial.replace(path)
            row.update(status="completed",finished=time.time())
            record.update(status="verified",artifact=artifact(path));persist();return
        except Exception as error:
            row.update(status="failed",finished=time.time(),error=str(error),error_type=type(error).__name__)
            persist()
            if attempt==3:raise
            time.sleep(2)

def convert(args):
    import ctranslate2
    import torch
    if ctranslate2.__version__!="4.8.2":raise RuntimeError("Converter version must be 4.8.2")
    torch.set_num_threads(4);torch.set_num_interop_threads(1)
    out=args.output_root.resolve()
    state=json.loads((out/"state.json").read_text())
    pins=json.loads(args.pins.read_text())
    if state["pins"]["sha256"]!=sha(args.pins):raise RuntimeError("Source pins changed between fetch and conversion")
    versions={name:importlib.metadata.version(name) for name in ("ctranslate2","torch","transformers","sentencepiece")}
    state["converter_versions"]=versions;state["status"]="converting";save(out/"state.json",state)
    result=[]
    try:
        for model in pins["models"]:
            direction=model["direction"];source=out/"sources"/direction;target=out/"ct2-fp16"/direction
            for pin in model["files"]:
                if not verify(source/pin["rfilename"],pin):raise RuntimeError("Original source changed: "+direction+"/"+pin["rfilename"])
            entry=dict(direction=direction,repo=model["repo"],revision=model["revision"],started=time.time(),status="converting")
            state.setdefault("conversions",[]).append(entry);save(out/"state.json",state)
            converter=ctranslate2.converters.TransformersConverter(str(source),
                copy_files=["source.spm","target.spm","vocab.json","tokenizer_config.json"],trust_remote_code=False)
            converter.convert(str(target),quantization="float16",force=False)
            license_path=ROOT/"model-store/downloads/opus-big/en-zle/LICENSE-CC-BY-4.0.txt"
            shutil.copy2(license_path,target/license_path.name)
            for name in ("model.bin","config.json","shared_vocabulary.json","source.spm","target.spm"):
                if not (target/name).is_file():raise RuntimeError("Converted package is incomplete: "+direction)
            files=[dict(path=str(p.relative_to(out/"ct2-fp16")),bytes=p.stat().st_size,sha256=sha(p))
                   for p in sorted(target.iterdir()) if p.is_file()]
            result+=files;entry.update(status="completed",finished=time.time(),artifacts=files);save(out/"state.json",state)
        manifest=dict(artifacts=result,converter_versions=versions,quantization="float16",source_pins=artifact(args.pins),
            original_revisions={x["direction"]:x["revision"] for x in pins["models"]},
            method="Official original checkpoints -> FP16 CT2. No INT8 dequantization.",
            shipping_int8_provenance_limit="Tokenizers match shipping packages, but historical original weight revisions were not recorded. No claim of identical original weights.")
        save(out/"ct2-fp16/model-manifest.json",manifest)
        state.update(status="completed",finished=time.time());save(out/"state.json",state)
    except BaseException as error:
        state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        save(out/"state.json",state);raise

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--pins",type=Path,default=RESEARCH/"ct2_direction_sources.json")
    parser.add_argument("--convert-only",action="store_true",help=argparse.SUPPRESS)
    args=parser.parse_args();guard()
    if args.convert_only:
        if sys.version_info[:2]!=(3,11) or Path(sys.executable).resolve()!=PYTHON.resolve():
            raise RuntimeError("Use the frozen converter interpreter")
        if os.environ.get("HF_HUB_OFFLINE")!="1" or os.environ.get("TRANSFORMERS_OFFLINE")!="1":
            raise RuntimeError("Offline flags are mandatory for conversion")
        return convert(args)
    out=args.output_root.resolve();out.mkdir(parents=True,exist_ok=False)
    state=dict(status="fetching",started=time.time(),pins=artifact(args.pins),script=artifact(Path(__file__)),files=[])
    save(out/"state.json",state)
    pins=json.loads(args.pins.read_text())
    try:
        for model in pins["models"]:
            if model["license"]!="cc-by-4.0" or not model["repo"].startswith("Helsinki-NLP/"):
                raise RuntimeError("Unexpected source/license")
            direction=model["direction"];target=out/"sources"/direction;target.mkdir(parents=True)
            for pin in model["files"]:
                name=pin["rfilename"]
                if Path(name).name!=name:raise RuntimeError("Unsafe source filename")
                url="https://huggingface.co/"+model["repo"]+"/resolve/"+model["revision"]+"/"+urllib.parse.quote(name)+"?download=true"
                record=dict(direction=direction,file=name,url=url,pin=pin,status="pending");state["files"].append(record)
                fetch(target/name,pin,url,record,lambda:save(out/"state.json",state))
        state.update(status="downloaded",download_finished=time.time());save(out/"state.json",state)
    except BaseException as error:
        state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        save(out/"state.json",state);raise
    env=dict(os.environ,PYTHONHOME=str(PYHOME),PYTHONPATH=str(PAIR)+os.pathsep+str(FROZEN),PYTHONNOUSERSITE="1",
        PYTHONDONTWRITEBYTECODE="1",HF_HUB_OFFLINE="1",TRANSFORMERS_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1",
        TOKENIZERS_PARALLELISM="false")
    os.execve(str(PYTHON),[str(PYTHON),"-S","-B",str(Path(__file__).resolve()),
        "--output-root",str(out),"--pins",str(args.pins.resolve()),"--convert-only"],env)
if __name__=="__main__":main()
