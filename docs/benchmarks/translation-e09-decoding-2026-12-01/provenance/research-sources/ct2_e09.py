#!/usr/bin/env python3
"""E09 single-factor OPUS beam5 versus3/1. Preparation and explicit execution only.
screen uses known30+fresh8; working uses80; confirmation100 requires a frozen profile.
The launcher never automatically selects a profile or accesses heldout inference.
"""
import argparse
import json
from pathlib import Path
import time
from analyze_series import analyze,validate_run
from ct2_series import *

QUALITY=ROOT/".build/translation-continuation-2026-12-01/quality-corpus-v1"
SCREEN=ROOT/".build/translation-continuation-2026-12-01/e03/combined-screen-corpus.json"

RUNTIME_ROOTS={"python":PYHOME.resolve(),"opus_python":FROZEN.resolve()}
RUNTIME_PROVENANCE=ROOT/"Dependencies/build/macos15/runtime-provenance.json"
OPUS_RUNTIME_INVENTORY=ROOT/"Dependencies/build/opus-gpu/runtime-files.json"
RUNTIME_PACKAGES=("torch","transformers","tokenizers","sentencepiece","numpy","safetensors")

def e09_source_pins():
    paths=[Path(__file__),RESEARCH/"ct2_series.py",RESEARCH/"ct2_bench.py",
           RESEARCH/"ct2_torch_batch.py",RESEARCH/"opus_bench.py",
           RESEARCH/"run_series.py",RESEARCH/"analyze_series.py",
           ROOT/"shared/native/OpusGPU/opus_gpu.py",METRICS]
    return [artifact(path) for path in paths]

def runtime_inventory():
    """Root-run pre/postflight only: hash existing runtime inputs, never install or modify them."""
    records=[]
    for label,root in RUNTIME_ROOTS.items():
        if not root.is_dir():raise RuntimeError("Missing selected runtime root: "+str(root))
        for path in sorted(root.rglob("*")):
            if path.name==".DS_Store":continue  # Finder metadata is not an executable runtime input.
            link=os.readlink(path) if path.is_symlink() else None
            if link is not None and not any(path.resolve().is_relative_to(r) for r in RUNTIME_ROOTS.values()):
                raise RuntimeError("Runtime symlink escapes the selected trees: "+str(path))
            if path.is_file():
                before=path.stat();digest=sha(path);after=path.stat()
                if (before.st_size,before.st_mtime_ns,before.st_ino)!=(after.st_size,after.st_mtime_ns,after.st_ino):
                    raise RuntimeError("Runtime input changed while hashing: "+str(path))
                records.append(dict(root=label,path=str(path.relative_to(root)),kind="file",
                    bytes=after.st_size,sha256=digest,symlink=link))
            elif link is not None:
                if not path.is_dir():raise RuntimeError("Broken runtime symlink: "+str(path))
                records.append(dict(root=label,path=str(path.relative_to(root)),kind="directory_symlink",target=link))
    if not records:raise RuntimeError("Empty selected runtime inventory")
    return dict(roots={k:str(v) for k,v in RUNTIME_ROOTS.items()},files=records,
        file_count=sum(x["kind"]=="file" for x in records),
        bytes=sum(x.get("bytes",0) for x in records),excluded_names=[".DS_Store"])

def runtime_version_probe():
    """Imports the selected installed packages, without model loading or inference; root runs it outside timing."""
    code=r'''
import importlib, importlib.metadata, json, pathlib, platform, sys
names=("torch","transformers","tokenizers","sentencepiece","numpy","safetensors")
packages={}
for name in names:
    module=importlib.import_module(name)
    packages[name]={"metadata_version":importlib.metadata.version(name),
        "reported_version":str(getattr(module,"__version__","")),
        "module_file":str(pathlib.Path(module.__file__).resolve())}
import torch
print(json.dumps({"python_version":platform.python_version(),"python_full":sys.version,
    "executable":str(pathlib.Path(sys.executable).resolve()),"prefix":str(pathlib.Path(sys.prefix).resolve()),
    "machine":platform.machine(),"macos":platform.mac_ver()[0],"packages":packages,
    "torch_extension":str(pathlib.Path(torch._C.__file__).resolve()),
    "mps_built":torch.backends.mps.is_built(),"mps_available":torch.backends.mps.is_available()},sort_keys=True))
'''
    argv=[str(PYTHON),"-S","-B","-c",code]
    result=subprocess.run(argv,cwd=ROOT,env=dict(os.environ,**environment(pytorch=True)),
        capture_output=True,text=True,timeout=120)
    if result.returncode:raise RuntimeError("Selected runtime import/version probe failed: "+result.stderr)
    observed=json.loads(result.stdout)
    if (observed["executable"]!=str(PYTHON.resolve()) or observed["prefix"]!=str(PYHOME.resolve())
            or observed["machine"]!="arm64" or not observed["mps_built"] or not observed["mps_available"]):
        raise RuntimeError("Unexpected actual Python/MPS runtime")
    for record in observed["packages"].values():
        if not Path(record["module_file"]).is_relative_to(FROZEN.resolve()):
            raise RuntimeError("Package imported outside the frozen OpusPython tree")
    if not Path(observed["torch_extension"]).is_relative_to(FROZEN.resolve()):
        raise RuntimeError("Torch extension imported outside the frozen OpusPython tree")
    return dict(observed=observed,stderr=result.stderr,environment=environment(pytorch=True),
                scope="Actual package imports and MPS capability only; no model, generation or timing result.")

def freeze_runtime_inputs(output_root):
    """Explicit generator entry used only in the root's reserved preflight window."""
    hardware=guard();out=Path(output_root).resolve();out.mkdir(parents=True,exist_ok=False)
    state=dict(status="preflight",hardware=hardware,started=time.time())
    save(out/"state.json",state)
    try:
        sources=e09_source_pins()
        provenance=json.loads(RUNTIME_PROVENANCE.read_text())
        accepted=json.loads(OPUS_RUNTIME_INVENTORY.read_text())
        if not isinstance(accepted,list) or not accepted:raise ValueError("Missing accepted OpusPython inventory")
        inventory=runtime_inventory()
        actual={x["path"]:x for x in inventory["files"] if x["root"]=="opus_python" and x["kind"]=="file"}
        checked=0
        for record in accepted:
            if Path(record["path"]).name==".DS_Store":continue
            live=actual.get(record["path"])
            if live is None or any(live.get(k)!=record[k] for k in ("bytes","sha256")):
                raise RuntimeError("Selected OpusPython differs from accepted inventory: "+record["path"])
            checked+=1
        probe=runtime_version_probe()
        if probe["observed"]["python_version"]!=provenance["pythonVersion"]:
            raise RuntimeError("Python version differs from accepted archive provenance")
        for name in RUNTIME_PACKAGES:
            prefix=name.replace("-","_")+"-"
            versions={x["path"].split("/",1)[0][len(prefix):-len(".dist-info")]
                for x in accepted if x["path"].startswith(prefix) and x["path"].endswith(".dist-info/METADATA")}
            if versions!={probe["observed"]["packages"][name]["metadata_version"]}:
                raise RuntimeError("Actual package version differs from accepted inventory: "+name)
        if e09_source_pins()!=sources:raise RuntimeError("E09 sources changed during runtime preflight")
        receipt=dict(schema=1,frozen=True,purpose="E09 current PyTorch MPS runtime inputs",
            hardware=hardware,inventory=inventory,version_probe=probe,source_pins=sources,
            accepted_opus_inventory=artifact(OPUS_RUNTIME_INVENTORY),accepted_opus_records_checked=checked,
            python_archive_provenance=artifact(RUNTIME_PROVENANCE),
            python_archive_sha256=provenance["pythonSHA256"],
            limitation="No prior complete installed-Python inventory was available; this receipt freezes its actual existing tree now. No runtime/model files were modified.")
        path=out/"runtime-input-receipt.json";save(path,receipt)
        state.update(status="completed",finished=time.time(),receipt=artifact(path))
        save(out/"state.json",state)
        return state
    except BaseException as error:
        state.update(status="failed",finished=time.time(),error=str(error),error_type=type(error).__name__)
        save(out/"state.json",state);raise

def verify_runtime_inputs(receipt_path):
    started=time.time();path=Path(receipt_path);receipt=json.loads(path.read_text())
    if receipt.get("schema")!=1 or receipt.get("frozen") is not True:
        raise ValueError("Explicit frozen E09 runtime-input receipt required")
    if receipt.get("source_pins")!=e09_source_pins():
        raise RuntimeError("E09 sources/native metrics/worker differ from the runtime freeze")
    if artifact(OPUS_RUNTIME_INVENTORY)!=receipt["accepted_opus_inventory"] or artifact(RUNTIME_PROVENANCE)!=receipt["python_archive_provenance"]:
        raise RuntimeError("Accepted runtime provenance changed")
    actual=runtime_inventory()
    if actual!=receipt["inventory"]:
        raise RuntimeError("Actual Python/OpusPython tree differs from frozen runtime inputs")
    probe=runtime_version_probe()
    if probe["observed"]!=receipt["version_probe"]["observed"] or probe["environment"]!=receipt["version_probe"]["environment"]:
        raise RuntimeError("Actual runtime version/path/capability/environment differs from frozen probe")
    return dict(status="verified",receipt=artifact(path),files=actual["file_count"],bytes=actual["bytes"],
        observed=probe["observed"],probe_stderr=probe["stderr"],seconds=time.time()-started,
        timing_scope="Outside all measured/conditioning benchmark requests.")


def cohort_review(result,corpus):
    config=Path(result["config"]);receipts=Path(result["receipts"])
    cfg=json.loads(config.read_text());state=json.loads(receipts.read_text());runs=cfg["runs"]
    strict=analyze(config,receipts,[a+":"+b for a,b in result["pairs"]],runs[0]["id"]+":"+runs[-1]["id"])
    raw={x["id"]:validate_run(x,r)[1] for x,r in zip(runs,state["runs"])}
    cases={x["id"]:x for x in corpus["cases"]};cohorts={};differences={}
    for identifier,item in cases.items():cohorts.setdefault(item["cohort"],[]).append(identifier)
    for left,right in result["pairs"]:
        for key,row in raw[left].items():
            candidate=raw[right][key]
            if row["type"]!="result" or candidate["type"]!="result":continue
            if row["output"]!=candidate["output"]:
                record=differences.setdefault(key[1],dict(id=key[1],cohort=cases[key[1]]["cohort"],input=cases[key[1]],observations=[]))
                record["observations"].append(dict(baseline_run=left,candidate_run=right,pass_number=key[0],
                    baseline=row["output"],candidate=candidate["output"]))
    return dict(strict_status=strict["status"],unique_quality_cases=len(cases),cohorts={k:dict(ids=v,
        unique_cases=len(v),changed_unique_cases=sum(x in differences for x in v)) for k,v in cohorts.items()},
        changed=list(differences.values()),quality_decision="Manual semantic review required. Exact-output changes are not a quality score.")

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--phase",choices=("screen","working","confirmation"),default="screen")
    parser.add_argument("--backend",choices=("native","pytorch"),required=True)
    parser.add_argument("--runtime-label",required=True)
    parser.add_argument("--library",type=Path)
    parser.add_argument("--model",type=Path,required=True)
    parser.add_argument("--manifest",type=Path,required=True)
    parser.add_argument("--manifest-base",type=Path,default=ROOT)
    parser.add_argument("--device",choices=("cpu","mps"),required=True)
    parser.add_argument("--compute",choices=("int8_float32","float32","float16"),required=True)
    parser.add_argument("--residency",type=int,choices=(1,2),default=1)
    parser.add_argument("--candidate-beams",type=int,choices=(1,3),nargs="+",default=[3])
    parser.add_argument("--bottleneck-evidence",type=Path,required=True)
    parser.add_argument("--bottleneck-reason",required=True)
    parser.add_argument("--profile-freeze",type=Path)
    parser.add_argument("--runtime-input-receipt",type=Path)
    args=parser.parse_args()
    if len(set(args.candidate_beams))!=len(args.candidate_beams):parser.error("Duplicate candidate beams")
    if args.backend=="native" and args.library is None:parser.error("Native requires an already selected research library")
    if args.backend=="pytorch" and (args.library or args.device!="mps" or args.compute!="float16" or args.residency!=2):
        parser.error("Current PyTorch route requires MPS float16, residency2 and no native library")
    if args.backend=="pytorch" and args.runtime_input_receipt is None:parser.error("Current PyTorch route requires a frozen --runtime-input-receipt")
    if args.phase=="confirmation" and args.profile_freeze is None:parser.error("Confirmation requires an explicit frozen finalist profile")
    stage=Stage(args.output_root,"E09")
    source_before=None;runtime_verified=False;primary_error=None
    try:
        source_before=e09_source_pins();save(stage.out/"source-pins-before.json",source_before)
        if args.backend=="pytorch":
            checked=verify_runtime_inputs(args.runtime_input_receipt)
            save(stage.out/"runtime-check-before.json",checked);runtime_verified=True
        verify_manifest(args.manifest,args.manifest_base)
        runtime=args.library if args.backend=="native" else ROOT/"shared/native/OpusGPU/opus_gpu.py"
        quality_pins=json.loads((QUALITY/"freeze.json").read_text())
        if args.phase=="confirmation":
            profile=json.loads(args.profile_freeze.read_text())
            required=dict(frozen=True,selected_beam=args.candidate_beams[0],runtime_label=args.runtime_label,
                runtime_artifact_sha256=sha(runtime),model_manifest_sha256=sha(args.manifest),
                runtime_input_receipt_sha256=sha(args.runtime_input_receipt) if args.backend=="pytorch" else None,
                quality_freeze_sha256=sha(QUALITY/"freeze.json"),working_corpus_sha256=quality_pins["files"]["working.json"])
            if len(args.candidate_beams)!=1 or any(profile.get(k)!=v for k,v in required.items()):
                raise ValueError("Frozen profile does not match the single explicit finalist/runtime/model/corpus")
            if not isinstance(profile.get("decision_review"),str) or not profile["decision_review"].strip():
                raise ValueError("Frozen profile must identify its completed working-set semantic review")
            # This branch is the only one that permits the combined 100/heldout content.
            source=QUALITY/"all.json"
            if sha(source)!=quality_pins["files"]["all.json"]:raise RuntimeError("Frozen 100-case corpus changed")
        elif args.phase=="working":
            source=QUALITY/"working.json"
            if sha(source)!=quality_pins["files"]["working.json"]:raise RuntimeError("Frozen working corpus changed")
        else:source=SCREEN
        corpus=json.loads(source.read_text())
        membership={identifier:cohort for cohort,ids in corpus.get("cohorts",{}).items() for identifier in ids}
        prepared=[]
        for original in corpus["cases"]:
            item=dict(original)
            if "source" not in item:
                lang=next((x for x in ("ru","en") if item["id"].startswith("fresh-"+x+"-")),None)
                if lang is None or item["target"]==lang:raise ValueError("Unresolved source language")
                item["source"]=lang
            item["cohort"]=item.get("cohort") or membership.get(item["id"],"unspecified")
            if item["id"]=="mtp-synthetic_long_ru":item["cohort"]="known-repetitive-stress"
            prepared.append(item)
        if args.phase!="confirmation" and any(x["cohort"]=="heldout" for x in prepared):
            raise ValueError("Heldout cases are forbidden during profile selection")
        expected={"screen":38,"working":80,"confirmation":100}[args.phase]
        if len(prepared)!=expected:raise ValueError("Unexpected corpus size for declared phase")
        frozen=stage.out/"corpus.json"
        corpus=dict(source=artifact(source),phase=args.phase,cases=prepared)
        save(frozen,corpus)
        plan=dict(factor="beam size only",baseline_beam=5,candidate_beams=args.candidate_beams,phase=args.phase,
            bottleneck=dict(evidence=artifact(args.bottleneck_evidence),reason=args.bottleneck_reason),
            runtime_label=args.runtime_label,runtime=artifact(runtime),manifest=artifact(args.manifest),
            runtime_input_receipt=artifact(args.runtime_input_receipt) if args.backend=="pytorch" else None,
            device=args.device,compute=args.compute,residency=args.residency,batch=1,token_budget=960,
            max_input_per_item=480,max_output_per_item=512,sampling=False,
            design="Separate three-pair series plus same-seed first/end drift for each candidate beam.",
            quality_policy="Cohorts remain separate; review every new/changed error. No automatic acceptance or heldout scheduling.",
            corpus=artifact(frozen),profile_freeze=artifact(args.profile_freeze) if args.profile_freeze else None,
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_series.py",RESEARCH/"ct2_bench.py",RESEARCH/"ct2_torch_batch.py")])
        save(stage.out/"predeclared-plan.json",plan)
        def variant(beam):
            if args.backend=="native":
                argv=native_argv(args.library,args.model,args.manifest,args.device,args.compute,frozen,
                    residency=args.residency,beam=beam);env=environment()
            else:
                argv=torch_batch_argv(args.model,args.manifest,frozen);env=environment(pytorch=True)
                argv[argv.index("--beam")+1]=str(beam)
            return dict(label=args.runtime_label+"-beam"+str(beam),argv=argv,environment=env)
        def compare(beam):
            name="e09-"+args.phase+"-beam5-vs"+str(beam)
            result=execute_series(stage,name,dict(baseline=variant(5),candidate=variant(beam)),frozen,4900+beam*10)
            target=stage.out/(name+"-cohort-review.json")
            save(target,cohort_review(result,corpus));result["cohort_review"]=str(target)
            return result
        for beam in args.candidate_beams:stage.scenario("beam"+str(beam),lambda beam=beam:compare(beam))
        stage.state["decision"]="No automatic profile promotion; heldout requires a separate explicit confirmation invocation after a frozen decision."
        stage.persist()
    except BaseException as error:
        primary_error=error
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        postflight_errors=[]
        if source_before is not None:
            try:
                source_after=e09_source_pins();save(stage.out/"source-pins-after.json",source_after)
                if source_after!=source_before:raise RuntimeError("E09 source inputs changed during this phase")
            except BaseException as error:postflight_errors.append(dict(check="sources_after",error=str(error)))
        if runtime_verified:
            try:save(stage.out/"runtime-check-after.json",verify_runtime_inputs(args.runtime_input_receipt))
            except BaseException as error:postflight_errors.append(dict(check="runtime_after",error=str(error)))
        if postflight_errors:
            stage.state.update(status="failed",postflight_errors=postflight_errors,finished=time.time());stage.persist()
            if primary_error is None:raise RuntimeError("E09 postflight failed; preserved measurements are not accepted")
        if stage.state["status"]!="failed":stage.finish()
if __name__=="__main__":main()
