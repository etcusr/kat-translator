#!/usr/bin/env python3
"""Explicit admitted official NativeLong Q4_K_M download; no automatic stage execution."""
import argparse, hashlib, json, os, platform, subprocess, time, urllib.request
from pathlib import Path
import nativelong_profile as p
ROOT=Path(__file__).resolve().parents[3]
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--admission",type=Path,required=True)
    parser.add_argument("--model-directory",type=Path,required=True)
    parser.add_argument("--receipt",type=Path,required=True)
    parser.add_argument("--execute",action="store_true",help="Without this flag, validate admission and print a recipe only")
    a=parser.parse_args()
    p.require(platform.system()=="Darwin" and platform.machine()=="arm64","M1 Max only")
    p.require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","Wrong host")
    gate=json.loads(a.admission.read_text())
    p.require(gate.get("schema")=="kat.nativelong.admission.v2" and gate.get("decision")=="run_limited_screen","Explicit plan-aligned admission with completed Bn baseline required")
    p.require(gate.get("allow_weights") is True and gate.get("license_reviewed") is True,"Weight/license gate is incomplete")
    for key in ("eligibility","bn_plan","bn_results","quality_review"):p.verify(gate[key])
    eligibility=json.loads(Path(gate["eligibility"]["path"]).read_text())
    p.require(eligibility.get("schema")=="kat.nativelong.eligibility.v1" and eligibility.get("long_document_need") is True,"Document need must be established")
    p.require({"ru-en","en-ru"}.issubset(eligibility.get("confirmed_directions",[])),"Official RU/EN document support is required")
    p.require(eligibility.get("evidence_inputs"),"Pinned plan/workflow/official evidence is required")
    for record in eligibility["evidence_inputs"]:p.verify(record)
    p.require(isinstance(gate.get("remaining_material_defects"),list),"Baseline defects are observations; an empty list is valid")
    rows=[json.loads(line) for line in Path(gate["bn_results"]["path"]).read_text().splitlines() if line.strip()]
    p.require(rows and rows[-1].get("type")=="completed" and any(x.get("type")=="document" for x in rows),"Fresh completed Bn gate required")
    directory=a.model_directory.resolve();p.require(directory.is_relative_to(ROOT/"model-store/research"),"Use owned public research storage")
    target=directory/p.GGUF_FILE
    receipt=a.receipt.resolve();p.require(receipt.is_relative_to(ROOT/".build") and not receipt.exists(),"Fresh .build receipt required")
    url=f"https://huggingface.co/{p.GGUF_REPO}/resolve/{p.GGUF_REV}/{p.GGUF_FILE}"
    plan={"schema":"kat.nativelong.download.v1","url":url,"model":str(target),"bytes":p.GGUF_BYTES,"sha256":p.GGUF_SHA,
          "admission":p.artifact(a.admission),"execute":a.execute}
    if not a.execute:
        print(json.dumps(plan,indent=2));return
    started=time.time()
    if target.exists():
        plan["verification"]=p.verify_weight(target);plan["status"]="existing_verified"
    else:
        directory.mkdir(parents=True,exist_ok=True)
        partial=directory/(p.GGUF_FILE+".partial")
        p.require(not partial.exists(),"Retained partial download exists; preserve it and use a fresh attempt directory")
        digest=hashlib.sha256();size=0
        request=urllib.request.Request(url,headers={"User-Agent":"Kat-NativeLong-admitted-research"})
        with urllib.request.urlopen(request,timeout=60) as response,partial.open("xb") as stream:
            while chunk:=response.read(8*1024*1024):
                size+=len(chunk);p.require(size<=p.GGUF_BYTES,"Response exceeds pinned weight size")
                digest.update(chunk);stream.write(chunk)
            stream.flush();os.fsync(stream.fileno())
        p.require(size==p.GGUF_BYTES and digest.hexdigest()==p.GGUF_SHA,"Download differs; partial evidence retained")
        # Hard-link publication cannot overwrite a concurrently appearing artifact.
        os.link(partial,target);partial.unlink()
        plan["status"]="downloaded_verified";plan["verification"]={"path":str(target),"bytes":size,"sha256":digest.hexdigest(),"full_sha_verified":True}
    plan["seconds"]=time.time()-started
    receipt.parent.mkdir(parents=True,exist_ok=True)
    with receipt.open("x") as stream:json.dump(plan,stream,indent=2);stream.write("\n")
    print(str(receipt))
if __name__=="__main__":main()
