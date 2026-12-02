#!/usr/bin/env python3
"""Owned E11 data-continuity fixture preparation and explicit build; no test/publication action.

freeze: save a source-only two-phase plan from new generic Bn/selected freezes.
prepare: copy frozen sources and clone/validate runtimes in one new owned host.
stage: clone already verified E11 public fixture files into its own data layout.
build: explicit owner-run build-for-testing from the unchanged phase recipe.
seal: inspect a built phase, supplied signed entitlements and actual resources.
activate: choose a single exact test, switch only the owned active resource receipt.
All commands run only when the root agent reserves the corresponding M1 window.
"""
import argparse, datetime, hashlib, importlib.util, json, os, pathlib, plistlib, shutil, subprocess
P=pathlib.Path
REPO=P(__file__).resolve().parents[3]
HERE=P(__file__).resolve().parent
PARENT=P.home()/"Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3"
HOST_HELPER=HERE/"e11_prepare_app_host.py"
HOST_HELPER_SHA="227424f3a54763784edc219244bad0677a26e62e2e6c6afdfc502a844bc70658"
TEST=HERE/"e11_update_preservation.swift"
SELECTORS={
 "seed":"MacRuntimeTests/MacMLXIntegrationTests/testE11OwnedUpdateSeed",
 "verify":"MacRuntimeTests/MacMLXIntegrationTests/testE11OwnedUpdateVerify",
 "rollback":"MacRuntimeTests/MacMLXIntegrationTests/testE11OwnedUpdateRollback",
 "cleanup":"MacRuntimeTests/MacMLXIntegrationTests/testE11OwnedUpdateRestorePreferences"}
PHASES={"before":"bn-reconstruction","after":"selected-combination"}
def require(ok,message):
    if not ok: raise RuntimeError(message)
def read(p):return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open("rb") as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def rec(p):p=P(p);return dict(path=str(p.resolve()),bytes=p.stat().st_size,sha256=sha(p))
def verify(pin):
    p=P(pin["path"]);require(p.is_file() and p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Changed frozen input: "+str(p))
def save(p,value):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    with p.open("x") as f:json.dump(value,f,ensure_ascii=False,sort_keys=True,indent=2);f.write("\n")
def relative(name):
    p=P(name);require(not p.is_absolute() and ".." not in p.parts and str(p)!=".","Unsafe relative path");return p
def owner(p,fresh=False):
    p=P(p);require(not p.is_symlink(),"Host cannot be a symlink");p=p.resolve()
    require(p.parent==PARENT and p.name.startswith("KatMLXAcceptance-E11-Update-"),"Dedicated owned child of the accepted parent required")
    if fresh:require(not p.exists(),"Refusing to overwrite an update host")
    return p
def helper():
    require(sha(HOST_HELPER)==HOST_HELPER_SHA,"Update recipe requires the independently reviewed r4 host helper")
    spec=importlib.util.spec_from_file_location("e11_update_frozen_host",HOST_HELPER)
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
def guard():
    require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
def freeze(a):
    h=helper();out=P(a.output).resolve()
    require(out.is_relative_to(REPO/".build") and not out.exists(),"New .build plan required")
    phases={}
    for phase,path in (("before",a.before_freeze),("after",a.after_freeze)):
        f=read(path);require(f["schema"]=="kat.e11.host-freeze.v1" and f["variant"]==PHASES[phase],"Wrong generic phase freeze")
        root=owner(f["host_root"],True)
        require(f["runtime"]["version"]=="0.32.5" and f["runtime"]["validation_lock"] is not None,"Bn/selected runtime input required")
        for pin in list(f["helper_inputs"].values())+list(f["preparation_helpers"].values()):verify(pin)
        phases[phase]=rec(path)
    before,after=(read(phases[k]["path"]) for k in ("before","after"))
    require(before["host_root"]==after["host_root"] and before["bundle_id"]==after["bundle_id"] and
            before["config_sha256"]==after["config_sha256"] and before["index_model_files"]==after["index_model_files"],
            "Phases must share one owned data root, identity, unchanged settings and Index assets")
    for path in ("assets/catalogs/index-mlx-package.json","assets/catalogs/opus-gpu-package.json",
                 "assets/catalogs/opus-direction-packages.json"):
        require(before["sources"][path]==after["sources"][path],"This fixture covers unchanged model catalogs only")
    out.mkdir()
    save(out/"plan.json",dict(schema="kat.e11.update-plan.v1",host_root=before["host_root"],phases=phases,
         helpers=[rec(P(__file__)),rec(HOST_HELPER),rec(TEST)],original_guard_unchanged=True,
         scope="Owned Bn-to-selected data continuity across reconstructed binary runs in the same disposable container; no production installation claim",
         status="source_only_not_prepared"))
    print(str(out/"plan.json"))
def startup_hook():
    return '''        // Owned update fixture: capture the existing disposable preferences before AppModel init.
        if ProcessInfo.processInfo.environment["KAT_E11_UPDATE_ACCEPTANCE"] == "1" {
            let updateRoot = acceptanceData.deletingLastPathComponent()
            guard updateRoot.lastPathComponent.hasPrefix("KatMLXAcceptance-E11-Update-"),
                  ProcessInfo.processInfo.environment["KAT_ACCEPTANCE_HOST_ROOT"] == updateRoot.path,
                  let phase = ProcessInfo.processInfo.environment["KAT_E11_UPDATE_PHASE"],
                  ["seed", "verify", "rollback", "cleanup"].contains(phase) else {
                fatalError("Owned update fixture scope mismatch")
            }
            let preferences = UserDefaults.standard
            guard !preferences.bool(forKey: "downloadAllPending"),
                  (preferences.stringArray(forKey: "pendingVoiceIDs") ?? []).isEmpty else {
                fatalError("Disposable preferences contain a pending download owned by another operation")
            }
            let backup = updateRoot.appendingPathComponent("update-control/original-defaults.plist")
            if phase == "seed" {
                guard !FileManager.default.fileExists(atPath: backup.path) else {
                    fatalError("Owned update preference backup already exists")
                }
                do {
                    let original = preferences.persistentDomain(forName: Bundle.main.bundleIdentifier!) ?? [:]
                    let data = try PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0)
                    try data.write(to: backup, options: .withoutOverwriting)
                } catch { fatalError("Cannot preserve disposable preferences: " + String(describing: error)) }
            } else {
                guard FileManager.default.fileExists(atPath: backup.path) else {
                    fatalError("Original disposable preferences are missing")
                }
            }
        }
'''
def prepare(a):
    h=helper();plan=read(a.plan);require(plan["schema"]=="kat.e11.update-plan.v1","Wrong update plan")
    for pin in plan["helpers"]:verify(pin)
    root=owner(plan["host_root"],True)
    frozen={}
    for phase,pin in plan["phases"].items():
        verify(pin);f=read(pin["path"]);verify(f["base_prepared"])
        for x in list(f["helper_inputs"].values())+list(f["preparation_helpers"].values()):verify(x)
        spec,manifest=h.runtime_metadata(f["variant"]);h.runtime_verify(spec,manifest)
        verify(f["native"]["binary"]);frozen[phase]=(f,spec,manifest)
    root.mkdir()
    for name in ("test-data","update-control","update-results","update-launches"):(root/name).mkdir()
    result={}
    for phase in ("before","after"):
        f,spec,manifest=frozen[phase];base,base_source,ent=h.base_preflight(f["base_prepared"]["path"])
        phase_root=root/phase;source=phase_root/"source";source.mkdir(parents=True)
        copied={}
        for name,pin in f["sources"].items():
            old=P(f["source_tree"])/relative(name)
            require(old.stat().st_size==pin["bytes"] and sha(old)==pin["sha256"],"Frozen source changed "+name)
            dest=source/name;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(old,dest);copied[name]=dict(pin)
        for name in h.HOOKS:
            p=source/name;text=p.read_text();old=str(P(base["host_root"])/"test-data")
            require(text.count(old)==1,"Exact accepted data hook missing")
            text=text.replace(old,str(root/"test-data"))
            if name=="apps/macos/KatMacApp.swift":
                marker="        // The embedded Index runtime must stay offline."
                require(text.count(marker)==1,"Exact accepted startup hook marker missing")
                text=text.replace(marker,startup_hook()+marker)
                task=".task { await model.prepare() }"
                require(text.count(task)==1,"Exact main-window preparation hook missing")
                text=text.replace(task,'.task { if ProcessInfo.processInfo.environment["KAT_E11_UPDATE_ACCEPTANCE"] != "1" { await model.prepare() } }')
            p.write_text(text);copied[name]=dict(bytes=p.stat().st_size,sha256=sha(p))
        registered=source/h.TEST_SOURCE
        with registered.open("a") as out:out.write("\n// BEGIN OWNED E11 UPDATE FIXTURE\n"+TEST.read_text()+"\n// END OWNED E11 UPDATE FIXTURE\n")
        copied[h.TEST_SOURCE]=dict(bytes=registered.stat().st_size,sha256=sha(registered))
        for name,digest in f["config_sha256"].items():require(sha(source/name)==digest,"Signing/project bytes changed")
        wrapper=source/".build/e11-native-wrapper/OpusRuntime.xcframework";wrapper.mkdir(parents=True)
        original=(base_source/"Dependencies/build/opus/OpusRuntime.xcframework").resolve()
        for item in original.iterdir():
            if item.name=="Info.plist":shutil.copy2(item,wrapper/item.name)
            elif item.name=="macos-arm64":
                (wrapper/item.name).mkdir()
                (wrapper/item.name/"OpusRuntime.framework").symlink_to(f["native"]["root"],target_is_directory=True)
                for sibling in item.iterdir():
                    if sibling.name!="OpusRuntime.framework":(wrapper/item.name/sibling.name).symlink_to(sibling.resolve(),target_is_directory=sibling.is_dir())
            else:(wrapper/item.name).symlink_to(item.resolve(),target_is_directory=item.is_dir())
        h.overlay_tree((base_source/"Dependencies").resolve(),source/"Dependencies",{
            "build/opus/OpusRuntime.xcframework":wrapper,"build/index-mlx/IndexPython":P(f["runtime"]["tree"])})
        runtime=h.clone_validated_runtime(source,f,spec,manifest)
        for pin in (runtime["manifest"],runtime["lock"]):copied[str(P(pin["path"]).relative_to(source))]={k:pin[k] for k in ("bytes","sha256")}
        (source/".build/wayu-env").symlink_to((base_source/".build/wayu-env").resolve(),target_is_directory=True)
        argv=[x for x in f["base_build_argv"] if not x.startswith("-only-testing:")]
        argv=[x.replace(str(base_source),str(source)).replace(str(P(base["host_root"])/"DerivedData"),str(phase_root/"DerivedData")) for x in argv]
        argv+=["-only-testing:"+x for x in SELECTORS.values()]
        prepared=dict(schema="kat.e11.update-prepared.v1",plan=rec(a.plan),phase=phase,host_root=str(root),
            phase_root=str(phase_root),source_root=str(source),freeze=plan["phases"][phase],variant=f["variant"],
            sources=copied,config_sha256=f["config_sha256"],bundle_id=f["bundle_id"],owned_runtime=runtime,
            runtime_input_verified=True,command_environment=f["command_environment"],base_environment=f["base_environment"],
            build_argv=argv,original_guard_unchanged=True,status="prepared_not_built_no_models_copied")
        path=root/"update-control"/(phase+"-preparation.json");save(path,prepared);result[phase]=rec(path)
    save(root/"update-control/preparations.json",dict(schema="kat.e11.update-preparations.v1",phases=result,plan=rec(a.plan)))
    print(json.dumps(result,indent=2))
def build(a):
    h=helper();p=read(a.prepared);require(p["schema"]=="kat.e11.update-prepared.v1","Wrong update preparation")
    root=owner(p["host_root"]);phase=P(p["phase_root"])
    require(phase==root/p["phase"] and p["phase"] in PHASES and p["variant"]==PHASES[p["phase"]],"Wrong owned phase")
    verify(p["plan"]);plan=read(p["plan"]["path"])
    for pin in plan["helpers"]:verify(pin)
    h.verify_sources(p)
    for name,digest in p["config_sha256"].items():require(sha(P(p["source_root"])/name)==digest,"Signing/project bytes changed")
    argv=p["build_argv"]
    require(argv[0]=="xcodebuild" and "build-for-testing" in argv and "-jobs" in argv and argv[argv.index("-jobs")+1]=="4","Wrong build-only recipe")
    require(not any(x in argv for x in ("archive","-exportArchive","-allowProvisioningUpdates","-allowProvisioningDeviceRegistration")),"No publication/provisioning action")
    out=phase/"root-build-r1";out.mkdir(exist_ok=False)
    receipt=dict(schema="kat.e11.update-build.v1",prepared=rec(a.prepared),argv=argv,
        environment=p["command_environment"],cwd=p["source_root"],phase=p["phase"],
        helper=rec(P(__file__)),started=datetime.datetime.now().astimezone().isoformat(),
        status="building",sources_verified_before=len(p["sources"]),scope="Build only; no tests, fixtures, model inference, install or publication")
    def write(): (out/"receipt.json").write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+"\n")
    write();env=os.environ.copy();env.update(p["command_environment"])
    try:
        with (out/"build.log").open("x") as log:
            process=subprocess.Popen(argv,cwd=p["source_root"],env=env,stdout=log,stderr=subprocess.STDOUT)
            receipt["pid"]=process.pid;write()
            code=process.wait()
        receipt["exit_code"]=code
        h.verify_sources(p);receipt["sources_verified_after"]=len(p["sources"])
        receipt["status"]="build_passed_not_executed" if code==0 else "build_failed"
        receipt["log"]=rec(out/"build.log")
    except BaseException as error:
        receipt.update(status="failed",error=str(error),error_type=type(error).__name__)
        raise
    finally:
        receipt["finished"]=datetime.datetime.now().astimezone().isoformat();write()
    print(str(out/"receipt.json"))
    if code:raise SystemExit(code)

def clone(src,dst,pin):
    src=P(src).resolve();dst=P(dst)
    require(src.is_relative_to(PARENT) and not dst.exists(),"Use an already staged owned public fixture")
    require(src.is_file() and src.stat().st_size==pin["bytes"] and sha(src)==pin["sha256"],"Public fixture source changed")
    dst.parent.mkdir(parents=True,exist_ok=True)
    subprocess.run(["/bin/cp","-c",str(src),str(dst)],check=True)
    require(dst.is_file() and not dst.is_symlink() and dst.stat().st_size==pin["bytes"] and sha(dst)==pin["sha256"],"Cloned fixture differs")
def stage(a):
    root=owner(a.host_root);preps=read(root/"update-control/preparations.json")
    for pin in preps["phases"].values():verify(pin)
    before=read(preps["phases"]["before"]["path"]);h=helper();h.verify_sources(before)
    stage_path=P(a.fixture_stage).resolve()
    require(sha(stage_path)==a.fixture_stage_sha256,"Exact existing E11 stage receipt required")
    existing=read(stage_path);require(existing["schema"]=="kat.e11.fixture-stage.v1","Use existing E11 staged public fixtures")
    base=P(existing["host_root"]).resolve();require(base.parent==PARENT and base!=root,"Wrong public fixture parent")
    require(not (root/"model").exists() and not any((root/"test-data"/x).exists() for x in ("History","Models","TranslationPackages","DevelopmentModels")),"Fresh owned update data required")
    source=P(before["source_root"])
    groups=[("index-translate-9b-mlx-mtp2","index-mlx",read(source/"assets/catalogs/index-mlx-package.json"),base/"model"),
            ("opus-mt-big-gpu-fp16","opus-gpu",read(source/"assets/catalogs/opus-gpu-package.json"),base/existing["paths"]["big"])]
    catalog=read(source/"assets/catalogs/opus-direction-packages.json")
    directions=[x for x in catalog if x["direction"] in ("en-es","cat_oci_spa-en")]
    require(len(directions)==2,"Expected public EN/ES pair")
    groups += [(x["id"],x["id"],x["parts"],base/existing["paths"]["directions"]/x["id"]) for x in directions]
    model_files={};provenance=[]
    expected_index={x["relative"]:{k:x[k] for k in ("bytes","sha256")} for x in existing["index_copies"]}
    for name,pin in expected_index.items():clone(base/"model"/relative(name),root/"model"/relative(name),pin)
    for package,staging,parts,src_root in groups:
        for part in parts:
            name=relative(part["path"]);pin=dict(bytes=part["byteCount"],sha256=part["sha256"]);src=src_root/name
            if staging=="index-mlx":require(expected_index[str(name)]==pin,"Index catalog differs from staged guard")
            else:
                pinned=existing["files"][str(src.relative_to(base))]
                require(pinned==pin,"Model catalog differs from staged receipt")
            dest=root/"test-data/DevelopmentModels"/staging/name;clone(src,dest,pin)
            relative_target="test-data/TranslationPackages/"+package+"/"+str(name)
            model_files[relative_target]=pin
            provenance.append(dict(source=str(src),staged=str(dest),installed_relative=relative_target,**pin))
    require(len(model_files)==36 and len(expected_index)==8,"Expected exactly36 model parts and8 guard files")
    audio_row=next(x for x in existing["fixtures"] if x["source"]=="ru")
    audio_pin=existing["files"][audio_row["wav"]];audio_source=base/audio_row["wav"]
    audio_target=root/"update-control/own-synthetic-input.wav";clone(audio_source,audio_target,audio_pin)
    save(root/"update-control/stage.json",dict(schema="kat.e11.update-stage.v1",host_root=str(root),
        source_stage=rec(stage_path),packages=[x[0] for x in groups],modelFiles=model_files,index_model_files=expected_index,
        audio=str(audio_target.relative_to(root)),audioPin=audio_pin,audioText=audio_row["text"],
        audioOrigin="own-synthetic-closed-audio",source_audio_origin=audio_row["origin"],
        copy_provenance=provenance,scope="Owned public model copies staged through the product's DevelopmentModels installation path; no user data"))
    print(str(root/"update-control/stage.json"))
def seal(a):
    h=helper();p=read(a.prepared);require(p["schema"]=="kat.e11.update-prepared.v1","Wrong update preparation")
    root=owner(p["host_root"]);source=P(p["source_root"]);h.verify_sources(p);verify(p["freeze"])
    f=read(p["freeze"]["path"]);verify(f["signed_parent_entitlements"])
    actual=plistlib.loads(P(a.signed_entitlements).read_bytes())
    require(actual==plistlib.loads(P(f["signed_parent_entitlements"]["path"]).read_bytes()),"Actual signing entitlements differ")
    app=P(a.app).resolve();require(app.is_relative_to(P(p["phase_root"])/"DerivedData"),"Wrong built phase")
    contents=app/"Contents";info=plistlib.loads((contents/"Info.plist").read_bytes())
    require(info["CFBundleIdentifier"]==p["bundle_id"],"Disposable identity changed")
    require(h.arm64_sections(contents/"Frameworks/OpusRuntime.framework/OpusRuntime")==f["native"]["sections"],"Wrong phase native artifact")
    for directory,name,source_name in [("OpusPython","opus_gpu.py","OpusGPU/opus_gpu.py"),
        ("IndexPython","index_mlx.py","IndexMLX/index_mlx.py"),("IndexPython","index_glossary.py","IndexMLX/index_glossary.py")]:
        require(sha(contents/"Resources"/directory/name)==p["sources"]["shared/native/"+source_name]["sha256"],"Wrong frozen worker")
    spec,manifest=h.runtime_metadata(p["variant"])
    h.runtime_verify(dict(spec,tree=P(p["owned_runtime"]["tree"])),manifest)
    for pin in (p["owned_runtime"]["manifest"],p["owned_runtime"]["lock"],p["owned_runtime"]["validator"]):verify(pin)
    package_check={}
    for name,pin in manifest["files"].items():
        q=contents/"Resources/IndexPython"/relative(name)
        if not q.is_file():
            reason=h.packaged_omission(name,source/"scripts/bundle-macos-runtimes.py",actual.get("com.apple.security.app-sandbox") is True)
            require(reason is not None,"Lost pinned runtime file "+name);package_check[name]=reason;continue
        if name=="index_mlx.py":package_check[name]="exact-frozen-worker-overlay";continue
        if sha(q)==pin["sha256"]:package_check[name]="byte-identical";continue
        require(q.suffix in (".so",".dylib") and h.arm64_sections(q)==h.arm64_sections(P(p["owned_runtime"]["tree"])/name),"Changed packaged runtime "+name)
        package_check[name]="equal-loadable-sections"
    staged=read(root/"update-control/stage.json");require(staged["host_root"]==str(root),"Wrong owned stage")
    for name,pin in staged["index_model_files"].items():
        path=root/"model"/relative(name)
        require(path.stat().st_size==pin["bytes"] and sha(path)==pin["sha256"],"Index guard clone differs")
    v=spec["version"]
    selected=["IndexPython/index_mlx.py","IndexPython/index_glossary.py","IndexPython/mlx-"+v+".dist-info/METADATA",
        "IndexPython/mlx_metal-"+v+".dist-info/METADATA","IndexPython/mlx/lib/mlx.metallib",
        "IndexPython/omlx/custom_kernels/decode_fast/omlx_decode_fast_kernels.metallib",
        "IndexPython/omlx/custom_kernels/qwen35_prefill/omlx_qwen35_prefill_kernels.metallib",
        "IndexPython/omlx/custom_kernels/qwen35_prefill/omlx_qwen35_prefill_kernels_nax.metallib"]
    resources={}
    for directory in ("Frameworks","Resources/IndexPython","Resources/OpusPython","Resources/python","Resources/WayuPython","MacOS"):
        for q in (contents/directory).rglob("*"):
            if q.is_file():resources[str(q.relative_to(contents))]=sha(q)
    resource=root/"update-control"/(p["phase"]+"-resources.json")
    save(resource,dict(schema=1,expected_mlx_version=v,files={n:sha(contents/"Resources"/n) for n in selected},model_files=staged["index_model_files"]))
    original=P(a.xctestrun).resolve();require(original.is_relative_to(P(p["phase_root"])/"DerivedData"),"Wrong built xctestrun")
    saved=root/"update-control"/(p["phase"]+"-sealed.json")
    save(saved,dict(schema="kat.e11.update-sealed.v1",prepared=rec(a.prepared),stage=rec(root/"update-control/stage.json"),
        app=str(app),app_executable=rec(contents/"MacOS"/info["CFBundleExecutable"]),resources=resources,
        resource_receipt=rec(resource),signed_entitlements=rec(a.signed_entitlements),xctestrun=rec(original),
        package_check=package_check,seal_helper=rec(P(__file__)),status="sealed_not_run"))
    print(str(saved))
def activate(a):
    h=helper();sealed=read(a.sealed);require(sealed["schema"]=="kat.e11.update-sealed.v1","Wrong phase seal")
    for key in ("prepared","stage","resource_receipt","xctestrun","app_executable","signed_entitlements"):verify(sealed[key])
    p=read(sealed["prepared"]["path"]);root=owner(p["host_root"]);h.verify_sources(p)
    require(a.action!="seed" or p["phase"]=="before","Seed requires Bn")
    require(a.action!="verify" or p["phase"]=="after","Verify requires selected")
    require(a.action!="rollback" or p["phase"]=="before","Rollback requires the retained Bn source")
    require(not (root/"update-results"/a.action).exists(),"Result exists; preserve the failed attempt")
    baseline=None;seed_summary=None
    if a.action=="verify":
        require(a.seed_summary is not None,"Verify requires the actual successful seed xcresult summary")
        summary_path=P(a.seed_summary).resolve()
        require(summary_path.is_relative_to(root/"update-launches/seed"),"Keep the actual seed summary with its launch")
        summary=read(summary_path)
        require(summary["totalTestCount"]==1 and summary["passedTests"]==1 and summary["failedTests"]==0 and summary["skippedTests"]==0,
                "Seed did not pass exactly one actual test")
        baseline=rec(root/"update-control/baseline.snapshot.json")
        require(sha(root/"update-results/seed/report.json")==baseline["sha256"],"Seed report and preserved snapshot differ")
        seed_summary=rec(summary_path)
    if a.action=="rollback":
        require(a.verify_summary is not None,"Rollback requires the actual successful candidate xcresult summary")
        summary_path=P(a.verify_summary).resolve()
        require(summary_path.is_relative_to(root/"update-launches/verify"),"Keep candidate summary with its launch")
        summary=read(summary_path)
        require(summary["totalTestCount"]==1 and summary["passedTests"]==1 and summary["failedTests"]==0 and summary["skippedTests"]==0,
                "Candidate phase did not pass exactly one actual test")
        baseline=rec(root/"update-control/candidate.snapshot.json")
        require(sha(root/"update-results/verify/report.json")==baseline["sha256"],"Candidate report and saved state differ")
        seed_summary=rec(summary_path)
    if a.action in ("verify","rollback","cleanup"):
        require((root/"update-control/original-defaults.plist").is_file(),"Original preference backup missing")
    out=root/"update-launches"/a.action;out.mkdir(exist_ok=False)
    stage=read(sealed["stage"]["path"])
    input_data={k:stage[k] for k in ("packages","modelFiles","audio","audioPin","audioText","audioOrigin")}
    input_data.update(schema="kat.e11.update-input.v1",phase=a.action,sourceRole=p["variant"],root=str(root),resources=sealed["resources"])
    input_path=root/"update-control"/(a.action+"-input.json");save(input_path,input_data)
    active=root/"resource-freeze.json";require(not active.is_symlink(),"Active owned receipt cannot be a symlink")
    before_active=rec(active) if active.exists() else None
    if active.exists():
        known=[x["sha256"] for q in (root/"update-control").glob("*-sealed.json") for x in [read(q)["resource_receipt"]]]
        require(sha(active) in known,"Unknown active receipt; do not overwrite")
        shutil.copy2(active,out/"previous-active-resource.json")
    shutil.copy2(sealed["resource_receipt"]["path"],active)
    require(sha(active)==sealed["resource_receipt"]["sha256"],"Active receipt differs")
    x=h.expand(plistlib.loads(P(sealed["xctestrun"]["path"]).read_bytes()),P(sealed["xctestrun"]["path"]).parent)
    target=h.targets(x);require(len(target)==1,"Exactly one Mac test target required");target=target[0]
    app=P(sealed["app"]);require(P(target["TestHostPath"]).resolve()==app,"Wrong XCTest host")
    env=dict(p["base_environment"])
    for key in list(env):
        if key.startswith(("KAT_OPUS_","KAT_E05_","KAT_E06_","KAT_E11_")):del env[key]
    env.update(KAT_ACCEPTANCE_HOST_ROOT=str(root),KAT_ACCEPTANCE_DATA_ROOT=str(root/"test-data"),
        KAT_MLX_MODEL_PATH=str(root/"model"),KAT_ACCEPTANCE_RESOURCE_RECEIPT=str(active),
        KAT_ACCEPTANCE_RESOURCE_SHA256=sha(active),KAT_EXPECTED_MLX_VERSION="0.32.5",
        KAT_E11_UPDATE_ACCEPTANCE="1",KAT_E11_UPDATE_PHASE=a.action,
        KAT_E11_UPDATE_INPUT=str(input_path),KAT_E11_UPDATE_INPUT_SHA256=sha(input_path))
    if baseline is not None:
        env["KAT_E11_UPDATE_BASELINE_SHA256"]=baseline["sha256"]
    for kind in ("EnvironmentVariables","TestingEnvironmentVariables"):
        target.setdefault(kind,{})
        for key in list(target[kind]):
            if key.startswith(("KAT_OPUS_","KAT_E05_","KAT_E06_","KAT_E11_")):del target[kind][key]
        target[kind].update(env)
        for key in ("DYLD_FRAMEWORK_PATH","DYLD_LIBRARY_PATH"):
            previous=target[kind].get(key,"");target[kind][key]=str(app/"Contents/Frameworks")+(":"+previous if previous else "")
        target[kind]["DYLD_PRINT_LIBRARIES"]="1"
    target["OnlyTestIdentifiers"]=[SELECTORS[a.action].split("/",1)[1]];target["IsEnabled"]=True
    if x.get("TestConfigurations"):
        for c in x["TestConfigurations"]:c["TestTargets"]=[t for t in c.get("TestTargets",[]) if t is target]
    else:x={k:v for k,v in x.items() if k.startswith("__") or k=="MacRuntimeTests"}
    run=out/"test.xctestrun";run.write_bytes(plistlib.dumps(x));result=out/"test.xcresult"
    argv=["xcodebuild","test-without-building","-xctestrun",str(run),"-destination","platform=macOS,arch=arm64",
        "-parallel-testing-enabled","NO","-jobs","4","-resultBundlePath",str(result)]
    save(out/"launch.json",dict(schema="kat.e11.update-launch.v1",sealed=rec(a.sealed),action=a.action,
        input=rec(input_path),baseline=baseline,seed_summary=seed_summary,active_resource=rec(active),previous_active=before_active,
        xctestrun=rec(run),argv=argv,environment=p["command_environment"],cwd=p["source_root"],
        report=str(root/"update-results"/a.action/"report.json"),expected_tests=1,expected_skipped=0,
        activation_helper=rec(P(__file__)),status="prepared_not_run",
        requirements=["exclusive disposable container across seed/verify/cleanup","fresh actual app process",
                      "xcresult exactly1 passed,0failed,0skipped","preserve complete outputs and failures",
                      "run explicit cleanup even after a functional failure; retain model/history artifacts",
                      "no production installation or OS update claim"]))
    print(str(out/"launch.json"))
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest="mode",required=True)
    p=sub.add_parser("freeze");p.add_argument("--before-freeze",required=True,type=P);p.add_argument("--after-freeze",required=True,type=P);p.add_argument("--output",required=True,type=P)
    p=sub.add_parser("prepare");p.add_argument("--plan",required=True,type=P)
    p=sub.add_parser("build");p.add_argument("--prepared",required=True,type=P)
    p=sub.add_parser("stage");p.add_argument("--host-root",required=True,type=P);p.add_argument("--fixture-stage",required=True,type=P);p.add_argument("--fixture-stage-sha256",required=True)
    p=sub.add_parser("seal")
    for name in ("prepared","app","xctestrun","signed-entitlements"):p.add_argument("--"+name,required=True,type=P)
    p=sub.add_parser("activate");p.add_argument("--sealed",required=True,type=P);p.add_argument("--action",choices=SELECTORS,required=True);p.add_argument("--seed-summary",type=P);p.add_argument("--verify-summary",type=P)
    a=parser.parse_args();guard();globals()[a.mode](a)
if __name__=="__main__":main()

