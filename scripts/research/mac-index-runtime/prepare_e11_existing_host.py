#!/usr/bin/env python3
"""Prepare a filtered test-without-building recipe for an existing isolated Mac host.

Does not build, sign, install, launch, copy model weights, or run XCTest.
Uses existing test identity/entitlements and refuses a stale product source host.
The completed E01 MLX suite is not selected by default.
"""
import argparse,copy,hashlib,json,platform,plistlib,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
GROUPS={
 "opus":["OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse"],
 "speech-tail":["StreamedSpeechIntegrationTests/testDefaultMLXStartsRealSpeechBeforeTranslationCompletes"],
 "changed-lifecycle":["MacMLXIntegrationTests/testIsolatedAppModelTranslationLifecycle"],
}
def sha(path):
    h=hashlib.sha256()
    with Path(path).open("rb") as f:
        for b in iter(lambda:f.read(1024*1024),b""):h.update(b)
    return h.hexdigest()
def require(value,message):
    if not value:raise RuntimeError(message)
def rebase(value,root):
    if isinstance(value,str):return value.replace("__TESTROOT__",str(root))
    if isinstance(value,list):return [rebase(x,root) for x in value]
    if isinstance(value,dict):return {k:rebase(v,root) for k,v in value.items()}
    return value
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--receipt",type=Path,required=True,help="Existing sandboxed mac-acceptance-r3 or later acceptance.json")
    p.add_argument("--xctestrun",type=Path,required=True,help="Existing built host xctestrun; no-option-overrides variant preferred")
    p.add_argument("--output-root",type=Path,required=True,help="Fresh directory under repository .build")
    p.add_argument("--group",choices=list(GROUPS),required=True)
    p.add_argument("--reason",required=True,help="Concrete remaining E11 requirement or accepted product change")
    p.add_argument("--opus-path",type=Path,help="Existing verified public OPUS fixture clone within isolated host")
    p.add_argument("--irina-path",type=Path,help="Existing verified public Irina fixture clone within isolated host")
    a=p.parse_args()
    require(platform.system()=="Darwin" and subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
    require(bool(a.reason.strip()),"Concrete reason required; do not repeat completed MLX acceptance without a reason")
    receipt=json.loads(a.receipt.read_text())
    host=Path(receipt["host_root"]).resolve();source=Path(receipt["source_root"]).resolve()
    isolation=receipt.get("isolation",{})
    require(isolation.get("method")=="disposable signing sandbox","Existing isolated signing sandbox required; do not adapt production identity")
    require(host.name.startswith("KatMLXAcceptance-") and source==host/"source","Unexpected acceptance host")
    require(receipt["bundle_id"].startswith("app.kattranslator.mlxacceptance."),"Disposable identity required")
    # New scripts and research docs may differ; every previously captured product,
    # resource and test source must still match. Changes need a newly built host.
    current={}
    for rel,expected in receipt["original_sha256"].items():
        if Path(rel).parts[0] not in ("apps","shared","assets","tests"):continue
        f=ROOT/rel
        require(f.is_file() and sha(f)==expected,"Existing host is stale for current product source: "+rel)
        current[rel]=expected
    for rel,expected in receipt["snapshot_sha256"].items():
        if Path(rel).parts[0] in ("apps","shared","assets","tests"):
            require(sha(source/rel)==expected,"Existing isolated source changed: "+rel)
    xct=a.xctestrun.resolve();products=host/"DerivedData/Build/Products"
    require(xct.parent==products and xct.is_file(),"xctestrun must belong to this already built host")
    original=plistlib.loads(xct.read_bytes())
    require("MacRuntimeTests" in original,"Expected existing MacRuntimeTests target")
    config={"MacRuntimeTests":copy.deepcopy(original["MacRuntimeTests"]),
            "__xctestrun_metadata__":copy.deepcopy(original.get("__xctestrun_metadata__",{}))}
    target=config["MacRuntimeTests"];env=target.setdefault("EnvironmentVariables",{})
    require(env.get("KAT_ACCEPTANCE_BUNDLE_ID")==receipt["bundle_id"],"Host identity mismatch")
    require(Path(env.get("KAT_ACCEPTANCE_DATA_ROOT","")).resolve()==host/"test-data","Data isolation mismatch")
    require(Path(env.get("KAT_ACCEPTANCE_HOST_ROOT","")).resolve()==host,"Host root mismatch")
    resource=Path(env.get("KAT_ACCEPTANCE_RESOURCE_RECEIPT",""))
    require(resource.is_file() and sha(resource)==env.get("KAT_ACCEPTANCE_RESOURCE_SHA256"),"Frozen runtime resource receipt changed")
    require(env.get("KAT_EXPECTED_MLX_VERSION")=="0.32.5","Expected accepted Bn MLX version")
    # Read exact built identity. No codesign invocation or signing-setting change.
    app=Path(target["TestHostPath"].replace("__TESTROOT__",str(products))).resolve()
    info=plistlib.loads((app/"Contents/Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier")==receipt["bundle_id"],"Built application differs from isolated identity")
    executable=app/"Contents/MacOS"/info["CFBundleExecutable"]
    tests=app/"Contents/PlugIns/MacRuntimeTests.xctest/Contents/MacOS/MacRuntimeTests"
    require(executable.is_file() and tests.is_file(),"Built executable or test bundle unavailable")
    for option in ("KAT_OPUS_GPU_TEST","KAT_STREAMED_SPEECH_INTEGRATION","KAT_RESIDENCY_INTEGRATION","KAT_GLOSSARY_INTEGRATION","KAT_COMPACT_INTEGRATION"):
        env.pop(option,None)
    fixtures={}
    def fixture(value,label):
        require(value is not None,"Provide existing public "+label+" fixture")
        path=value.resolve()
        require(path.is_dir() and host in path.parents,"Fixture must already be cloned within the existing sandbox host")
        fixtures[label]=str(path);return str(path)
    if a.group=="opus":
        env.update(KAT_OPUS_GPU_TEST="1",KAT_OPUS_GPU_PATH=fixture(a.opus_path,"opus"))
    elif a.group=="speech-tail":
        env.update(KAT_STREAMED_SPEECH_INTEGRATION="1",KAT_MLX_INTEGRATION="1",KAT_IRINA_PATH=fixture(a.irina_path,"irina"))
    else:
        env.update(KAT_APP_ACCEPTANCE="1",KAT_MLX_INTEGRATION="1")
    selected=GROUPS[a.group]
    target["OnlyTestIdentifiers"]=selected;target.pop("SkipTestIdentifiers",None)
    target["ParallelizationEnabled"]=False
    config=rebase(config,products)
    out=a.output_root.resolve();out.relative_to((ROOT/".build").resolve())
    require(not out.exists(),"Fresh output directory required")
    out.mkdir(parents=True,exist_ok=False)
    prepared=out/"E11-selected.xctestrun"
    with prepared.open("xb") as f:plistlib.dump(config,f)
    argv=["xcodebuild","test-without-building","-xctestrun",str(prepared),
          "-destination","platform=macOS,arch=arm64","-parallel-testing-enabled","NO",
          "-resultBundlePath",str(out/"Result.xcresult")]
    argv += ["-only-testing:MacRuntimeTests/"+name for name in selected]
    data=dict(status="prepared_not_executed",group=a.group,reason=a.reason,host=str(host),
        source_receipt=str(a.receipt.resolve()),source_receipt_sha256=sha(a.receipt),
        original_xctestrun=str(xct),original_xctestrun_sha256=sha(xct),
        selected_xctestrun_sha256=sha(prepared),built_app=str(app),built_app_sha256=sha(executable),
        test_bundle_sha256=sha(tests),product_source_sha256=current,fixtures=fixtures,
        tests=["MacRuntimeTests/"+x for x in selected],argv=argv,
        environment={"DEVELOPER_DIR":"/Applications/Xcode.app/Contents/Developer"},
        unchanged_signing=True,no_build_or_install=True,
        validation="Require selected test passed, zero skipped, captured console marker, and current packaged runtime pins. No timing claim from this functional run.",
        limitations=["Uses the existing acceptance host; cannot validate later product/runtime changes without a new build",
          "speech-tail uses real MLX and real Irina synthesis but a captured player; no microphone, ASR or audible speaker acceptance",
          "No UI clicking, background/foreground, memory pressure, device, user-data migration or Store acceptance"])
    with (out/"launch.json").open("x") as f:json.dump(data,f,ensure_ascii=False,indent=2);f.write("\n")
    print(json.dumps({"status":data["status"],"recipe":str(out/"launch.json"),"tests":data["tests"]}))
if __name__=="__main__":main()
