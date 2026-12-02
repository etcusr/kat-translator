#!/usr/bin/env python3
"""Explicit gated Hy30 Q4_K_M download/reuse on M1 Max; never runs inference."""
import argparse,hashlib,json,os,platform,subprocess,time
from pathlib import Path
import hy30_profile as p

ROOT=Path(__file__).resolve().parents[3]
def digest(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def save(path,data):
    temp=path.with_suffix(path.suffix+".tmp")
    temp.write_text(json.dumps(data,ensure_ascii=False,indent=2)+"\n");temp.replace(path)
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--admission-json",type=Path,required=True,
        help="Reviewed E10 decision: eligible=true and nonempty reason; authorization is the agreed plan.")
    parser.add_argument("--model-root",type=Path,default=ROOT/"model-store/research/hy-mt3-30b-a3b")
    parser.add_argument("--receipt-dir",type=Path,required=True,help="Fresh attempt directory; partial weights may be resumed.")
    a=parser.parse_args()
    if platform.system()!="Darwin" or subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()!="Apple M1 Max":
        parser.error("Designated M1 Max required")
    admission=json.loads(a.admission_json.read_text())
    if admission.get("eligible") is not True or not str(admission.get("reason","")).strip():
        parser.error("The conditional E10 entry gate must be explicitly satisfied")
    out=a.receipt_dir.resolve();out.relative_to((ROOT/".build").resolve());out.mkdir(parents=True,exist_ok=False)
    modelroot=a.model_root.resolve();modelroot.relative_to((ROOT/"model-store/research").resolve());modelroot.mkdir(parents=True,exist_ok=True)
    model=modelroot/p.GGUF_FILE;partial=model.with_name(model.name+".part")
    url=f"https://huggingface.co/{p.GGUF_REPOSITORY}/resolve/{p.GGUF_REVISION}/{p.GGUF_FILE}"
    state=dict(status="preflight",started=time.time(),admission=admission,admission_sha256=digest(a.admission_json),
        repository=p.GGUF_REPOSITORY,revision=p.GGUF_REVISION,url=url,model=str(model),expected_bytes=p.GGUF_BYTES,
        expected_sha256=p.GGUF_SHA256,preexisting_final=model.exists(),preexisting_partial=partial.exists(),
        script_sha256=digest(__file__),profile_sha256=digest(p.__file__))
    save(out/"state.json",state)
    try:
        if model.exists():
            pin=p.verify_model_file(model,hash_content=True);state["reused_existing"]=True
        else:
            if partial.is_symlink():raise RuntimeError("Refusing a symlink partial; original path retained")
            if partial.exists() and partial.stat().st_size>p.GGUF_BYTES:
                raise RuntimeError("Oversized partial retained; choose a fresh model directory")
            if not partial.exists() or partial.stat().st_size<p.GGUF_BYTES:
                argv=["/usr/bin/curl","--fail","--location","--retry","2","--retry-delay","2",
                      "--connect-timeout","30","--max-time","3600","--continue-at","-","--output",str(partial),url]
                state.update(status="downloading",argv=argv);save(out/"state.json",state)
                with (out/"curl.log").open("x") as log:
                    result=subprocess.run(argv,stdout=log,stderr=subprocess.STDOUT,timeout=3700)
                state["curl_exit_code"]=result.returncode;save(out/"state.json",state)
                if result.returncode:raise RuntimeError("curl failed; original partial retained")
            pin=p.verify_model_file(partial,hash_content=True)
            if model.exists():raise RuntimeError("Final path appeared concurrently; no overwrite")
            os.link(partial,model)  # Atomic no-overwrite publication on the same filesystem.
            partial.unlink();pin["path"]=str(model);state["reused_existing"]=False
        manifest=dict(schema=1,created_unix=time.time(),repository=p.GGUF_REPOSITORY,revision=p.GGUF_REVISION,
            source_url=url,license="Apache-2.0",license_sha256=p.LICENSE_SHA256,
            base_repository=p.BASE_REPOSITORY,base_revision=p.BASE_REVISION,
            chat_template_sha256=p.TEMPLATE_SHA256,artifacts=[dict(path=str(model.relative_to(ROOT)),bytes=p.GGUF_BYTES,sha256=p.GGUF_SHA256)],
            full_sha_verified=True,entry_gate=admission,scope="Research only; no product catalogue change")
        save(out/"model-manifest.json",manifest)
        # A previous successful download manifest remains immutable.
        target=modelroot/"manifest.json"
        if target.exists():
            old=json.loads(target.read_text())
            if old.get("revision")!=p.GGUF_REVISION or old.get("artifacts")!=manifest["artifacts"]:
                raise RuntimeError("Existing manifest differs; retained without overwrite")
        else:
            with target.open("x") as f:json.dump(manifest,f,ensure_ascii=False,indent=2);f.write("\n")
        state.update(status="completed",model_pin=pin,manifest=str(out/"model-manifest.json"),finished=time.time())
        save(out/"state.json",state);print(json.dumps(dict(status="completed",model=str(model),sha256=p.GGUF_SHA256)))
    except BaseException as ex:
        state.update(status="failed",error=str(ex),error_type=type(ex).__name__,finished=time.time())
        save(out/"state.json",state);raise
if __name__=="__main__":main()
