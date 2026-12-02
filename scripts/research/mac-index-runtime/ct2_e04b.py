#!/usr/bin/env python3
"""E04b sequential FP16 CT2 CPU/MPS and adjacent existing-product comparisons.
Explicit original-weight FP16 conversion precedes timing. No runtime promotion.
Original directional downloads (~2 GB) follow an independent directional MPS smoke.
"""
import argparse
import json
from pathlib import Path
import sys
import time
from ct2_series import *

DEFAULT_LIB=PREP/"build-mps-research-4.9.1/OpusRuntime.framework/Versions/A/OpusRuntime"
CORPUS=ROOT/"scripts/research/index-quantization/corpus.json"
DIR_CORPUS=OLD/"e00-opus-directions-corpus.json"
DIR_MAP=OLD/"direction-map.json"

def pinned_mps_library(path):
    receipt=json.loads((PREP/"build-mps-research-state.json").read_text())
    source=PREP/"research-bridge-source.json"
    if receipt["status"]!="completed" or sha(path)!=receipt["artifact"]["sha256"]:
        raise RuntimeError("MPS research library differs from the completed build receipt")
    if sha(source)!=receipt["source_pin_sha256"]:raise RuntimeError("MPS bridge source receipt changed")
    for name,pin in json.loads(source.read_text())["generated"].items():
        if sha(PREP/"research-bridge"/name)!=pin:raise RuntimeError("MPS bridge input changed: "+name)
    for name,pin in json.loads((PREP/"candidate-source-pin.json").read_text())["files"].items():
        if sha(ROOT/name)!=pin:raise RuntimeError("CT2 source input changed: "+name)
    return dict(binary=artifact(path),build_receipt=artifact(PREP/"build-mps-research-state.json"),
        bridge_sources=artifact(source),ct2_sources=artifact(PREP/"candidate-source-pin.json"))

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--int8-library",type=Path,required=True,help="Explicit E04a selected product-control runtime.")
    parser.add_argument("--candidate-library",type=Path,default=DEFAULT_LIB)
    parser.add_argument("--fp16-model-root",type=Path,help="Reuse already completed Big conversion; otherwise create a new one.")
    parser.add_argument("--direction-fp16-root",type=Path,help="Reuse completed four-direction FP16 model root.")
    args=parser.parse_args();stage=Stage(args.output_root,"E04b")
    try:
        runtime=pinned_mps_library(args.candidate_library)
        save(stage.out/"runtime-pins.json",dict(candidate=runtime,int8_product=artifact(args.int8_library)))
        oldpins=json.loads((OLD/"local-existing-model-manifest.json").read_text())
        selected=[x for x in oldpins["artifacts"] if "/opus-big/" in x["path"] or "/opus-pairs/" in x["path"]]
        save(stage.out/"int8-model-pins.json",dict(artifacts=selected))
        int8_pins=stage.out/"int8-model-pins.json"
        verify_manifest(int8_pins)
        original=json.loads((OLD/"opus-model-manifest.json").read_text())
        original_records=[x for x in original["artifacts"] if x["path"].startswith("model-store/research/opus-gpu-pinned/")]
        save(stage.out/"pytorch-model-pins.json",dict(artifacts=original_records))
        pytorch_pins=stage.out/"pytorch-model-pins.json";verify_manifest(pytorch_pins)
        fp16=args.fp16_model_root.resolve() if args.fp16_model_root else stage.out/"fp16-big"
        save(stage.out/"predeclared-plan.json",dict(
            comparison_scopes=[
              "Primary: identical serialized FP16 weights and CT2 4.9.1, CPU float32 versus MPS float16; backend and execution precision vary.",
              "Adjacent product: existing PyTorch MPS (both directions resident) versus CT2 MPS residency1, separately labelled.",
              "Adjacent product: selected shipping INT8 CPU versus CT2 MPS FP16, separately labelled; not an isolated backend comparison."],
            generator=dict(beam=5,sampling=False,max_input_per_item=480,max_output_per_item=512,batch=1),
            protocol="Each process: one warmup/direction plus one full corpus conditioning pass, retained unmeasured; three alternating pairs plus first/end control.",
            speed_acceptance_percent=10,absolute_drift_limit_percent=5,critical_regressions_allowed=0,
            quality="Every changed answer must be reviewed. Repeats do not increase unique quality sample size.",
            cpu_fp16_note="ARM CPU executes saved FP16 weights as float32 by explicit request; no silent automatic compute selection.",
            directions="Official source revisions/tokenizers pinned in ct2_direction_sources.json; download and convert after independent installed-direction MPS smoke.",
            shipping_directional_limit="Historical original source revisions for shipping INT8 were not recorded. New FP16 CPU/MPS uses identical originals; product comparison may also change original weights.",
            artifacts=[artifact(p) for p in (Path(__file__),RESEARCH/"ct2_series.py",RESEARCH/"ct2_bench.py",
                RESEARCH/"ct2_product_control.py",RESEARCH/"ct2_direction_sources.json",RESEARCH/"ct2_directions_fp16.py")]))
        def prepare_big():
            if args.fp16_model_root is None:
                stage.run("convert-big",[PYTHON,"-S","-B",RESEARCH/"ct2_convert_fp16.py","--output-root",fp16],timeout=1800)
            state=json.loads((fp16/"conversion-state.json").read_text())
            if state["status"]!="completed":raise RuntimeError("Big FP16 conversion incomplete")
            verify_manifest(fp16/"model-manifest.json",fp16)
            return dict(model_root=str(fp16),manifest=artifact(fp16/"model-manifest.json"))
        big_ready=stage.scenario("prepare-big-fp16",prepare_big)
        fmanifest=fp16/"model-manifest.json"
        def variants(corpus,model=fp16,manifest=fmanifest,direction_map=None):
            return dict(
                baseline=dict(label="ct2-4.9.1-cpu-float32-from-fp16",
                    argv=native_argv(args.candidate_library,model,manifest,"cpu","float32",corpus,direction_map)),
                candidate=dict(label="ct2-4.9.1-mps-float16",
                    argv=native_argv(args.candidate_library,model,manifest,"mps","float16",corpus,direction_map)))
        cases=json.loads(CORPUS.read_text())["cases"]
        smoke=[]
        for direction in (("ru","en"),("en","ru")):
            smoke += [x for x in cases if (x["source"],x["target"])==direction][:4]
        smoke_path=stage.out/"smoke-corpus.json"
        save(smoke_path,dict(origin="Known corpus subset, smoke only",cases=smoke))
        big_smoke_ok=big_ready and stage.scenario("big-smoke",lambda:execute_series(stage,"e04b-big-smoke",variants(smoke_path),smoke_path,4200,smoke=True))
        if big_smoke_ok:
            stage.scenario("big-fp16-cpu-mps",lambda:execute_series(stage,"e04b-big-fp16",variants(CORPUS),CORPUS,4210))
            candidate=variants(CORPUS)["candidate"]
            pt=dict(label="existing-pytorch-mps-float16-residency2",
                argv=product_argv("mps",ROOT/"model-store/research/opus-gpu-pinned",pytorch_pins,CORPUS),
                environment=environment(pytorch=True))
            stage.scenario("big-pytorch-adjacent",lambda:execute_series(stage,"e04b-big-pytorch",
                dict(baseline=pt,candidate=candidate),CORPUS,4220))
            legacy=dict(label="selected-product-int8-cpu",
                argv=product_argv("cpu",ROOT/"model-store/downloads/opus-big",int8_pins,CORPUS,args.int8_library))
            stage.scenario("big-int8-adjacent",lambda:execute_series(stage,"e04b-big-int8",
                dict(baseline=legacy,candidate=candidate),CORPUS,4230))
        # A Big model failure does not establish a directional/backend failure.
        # Probe each already installed directional package directly on explicit MPS FP16.
        directional_smoke=[];seen=set()
        for item in json.loads(DIR_CORPUS.read_text())["cases"]:
            key=(item["source"],item["target"])
            if key not in seen:directional_smoke.append(item);seen.add(key)
        ds=stage.out/"direction-existing-int8-smoke-corpus.json"
        save(ds,dict(origin="Known corpus, one case per direction; functionality only",cases=directional_smoke))
        existing_mps=dict(label="installed-directional-int8-loaded-as-mps-float16-smoke-only",
            argv=native_argv(args.candidate_library,OLD/"models/opus-directions",int8_pins,"mps","float16",ds,DIR_MAP))
        directional_smoke_ok=stage.scenario("directional-existing-weight-mps-smoke",
            lambda:execute_single(stage,"e04b-direction-existing-mps-smoke",existing_mps,ds,4235))
        if not directional_smoke_ok:
            stage.state["scenarios"]["directions-original-fp16-gate"]=dict(status="blocked",
                reason="Actual installed-direction MPS smoke failed; see its concrete runtime error and full inputs. Original source availability is confirmed, but an operational directional MPS path was not established.",
                source_available=True,source_pins=artifact(RESEARCH/"ct2_direction_sources.json"))
            stage.persist();return
        dirs=args.direction_fp16_root.resolve() if args.direction_fp16_root else stage.out/"direction-originals/ct2-fp16"
        def prepare_dirs():
            if args.direction_fp16_root is None:
                stage.run("download-convert-directions",[PYTHON,"-S","-B",RESEARCH/"ct2_directions_fp16.py",
                    "--output-root",stage.out/"direction-originals"],
                    env=dict(environment(),SSL_CERT_FILE="/etc/ssl/cert.pem"),timeout=7200)
            verify_manifest(dirs/"model-manifest.json",dirs)
            return dict(model_root=str(dirs),manifest=artifact(dirs/"model-manifest.json"))
        if stage.scenario("prepare-directional-fp16",prepare_dirs):
            dvariants=variants(DIR_CORPUS,dirs,dirs/"model-manifest.json",DIR_MAP)
            stage.scenario("directions-fp16-cpu-mps",lambda:execute_series(stage,"e04b-directions-fp16",dvariants,DIR_CORPUS,4240))
            dint8=dict(label="selected-product-directional-int8-cpu",
                argv=product_argv("cpu",OLD/"models/opus-directions",int8_pins,DIR_CORPUS,args.int8_library,DIR_MAP))
            stage.scenario("directions-int8-adjacent",lambda:execute_series(stage,"e04b-directions-int8",
                dict(baseline=dint8,candidate=dvariants["candidate"]),DIR_CORPUS,4250))
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__,finished=time.time())
        stage.persist();raise
    finally:
        if stage.state["status"]!="failed":stage.finish()

if __name__=="__main__":main()
