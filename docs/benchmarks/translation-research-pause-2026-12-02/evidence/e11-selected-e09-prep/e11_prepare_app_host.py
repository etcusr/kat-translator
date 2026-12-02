#!/usr/bin/env python3
"""E11 isolated host preparation. No build, codesign, test or network invocation.

freeze reads source/metadata only. prepare verifies the pinned runtime and creates
a fresh research host; run it only in the owner's reserved E11 I/O/build window.
Historical arms are fresh reconstructions of frozen source/runtime configuration,
using the same accepted project/signing/entitlement bytes and common test harness.
"""
import argparse, ast, fnmatch, hashlib, importlib.util, io, json, os, pathlib, plistlib, shutil, struct, subprocess
P = pathlib.Path
REPO = P(__file__).resolve().parents[3]
HERE = P(__file__).resolve().parent
PARENT = P.home() / "Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3"
BASE_PREP = PARENT / "e05-e06-20261201-r1/preparation.json"
TEST_SOURCE = "apps/macos/tests/runtime/MacMLXIntegrationTests.swift"
HOOKS = ("shared/apple/Models/ModelDownloader.swift", "apps/macos/KatMacApp.swift")
CONFIGS = (".build/acceptance-host.entitlements", ".build/macos-signing.xcconfig",
 "apps/macos/KatTranslatorMac.xcodeproj/project.pbxproj",
 "apps/macos/KatTranslatorMac.xcodeproj/xcshareddata/xcschemes/KatTranslatorMac.xcscheme")
COMMON_TEST = "MacRuntimeTests/MacMLXIntegrationTests/testE11ClosedAudioSelectedBackendsAndCombinedMemory"
CANDIDATE_TEST = "MacRuntimeTests/MacMLXIntegrationTests/testE11ReadyTextOCRAndLifecycleAfterSpeech"
SELECTED_ORACLES_SHA = "9bb2fcf15813138932a870bf17b0ca7b523057cceed9ef1148d6c66c86b76306"
HELPER_FILES = ("opus_selected_oracles.json", "e11_fullchain_common.swift", "e11_candidate_checks.swift",
 "e11_baseline_factory.swift", "e11_guard_support.swift", "e11_closed_audio_cases.json")
RUNTIME = {
 "b0-reconstruction": dict(revision="50c22c5", version="0.32.2", count=6587,
   tree=REPO/".build/translation-experiments-2026-12-01/baseline/IndexPython",
   manifest=REPO/".build/translation-experiments-2026-12-01/baseline/runtime-files.json",
   manifest_sha="e9bfd114193a06087dab834aed61c8ac7b9f7ecec9424c58f93cf2a8dd2c97de",
   inventory_sha="8301ecd4554047cdd837e7ba6706cb6b2d1a8809c38616ae79f5ad96c53d5059",
   native=REPO/".build/translation-continuation-2026-12-01/e05-native-product-install/before-OpusRuntime.framework",
   native_sha="cf550b3d80e3bf3becbae246b1144e4ea955522a948d383a31bb9d84767a484c", capacity=1),
 "bn-reconstruction": dict(revision="7539b10", version="0.32.5", count=6574,
   tree=REPO/"Dependencies/build/index-mlx/IndexPython",
   manifest=REPO/"Dependencies/build/index-mlx/runtime-files.json",
   manifest_sha="e6757e22b931444b33f5f765245ff982aa151361b3948c7e5ad43f256821f7d0",
   inventory_sha="b898fbe348f151576f9f34dec594921023bc093df5ce01f1bd780fb107f9e8b0",
   native=REPO/".build/translation-continuation-2026-12-01/e05-native-product-install/before-OpusRuntime.framework",
   native_sha="cf550b3d80e3bf3becbae246b1144e4ea955522a948d383a31bb9d84767a484c", capacity=1)}
RUNTIME["selected-combination"] = dict(RUNTIME["bn-reconstruction"],
 revision="HEAD", native=REPO/".build/translation-continuation-2026-12-01/e05-native-production-r2/OpusRuntime.framework",
 native_sha="0006f37353fe34225cc2e0142f639624c19834be053123cdb5abc7f5e5f34233", capacity=2)

def require(value, message):
    if not value: raise RuntimeError(message)
def read(p): return json.loads(P(p).read_text())
def sha(p):
    h = hashlib.sha256()
    with P(p).open("rb") as f:
        while b := f.read(8 * 1024 * 1024): h.update(b)
    return h.hexdigest()
def rec(p): return dict(path=str(P(p).resolve()), bytes=P(p).stat().st_size, sha256=sha(p))
def verify(r):
    p=P(r["path"])
    require(p.is_file() and p.stat().st_size == r["bytes"] and sha(p) == r["sha256"], "Changed input: "+str(p))
def save(p, value):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    with p.open("x") as f:json.dump(value,f,ensure_ascii=False,indent=2,sort_keys=True);f.write("\n")
def rel(s):
    p=P(s);require(not p.is_absolute() and ".." not in p.parts and str(p)!=".", "Unsafe relative path: "+s);return p
def host_path(p, fresh=False):
    original=P(p).expanduser();p=original.resolve()
    require(not original.is_symlink() and p.parent==PARENT and p.name.startswith("KatMLXAcceptance-E11-"),
            "Owned E11 child of the unchanged accepted parent required")
    if fresh:require(not p.exists(), "Refusing to overwrite host: "+str(p))
    return p
def evidence(p):
    p=P(p).resolve();require(p.is_relative_to(REPO/".build") and not p.exists(),"Fresh .build evidence directory required");return p
def runtime_metadata(variant):
    spec=RUNTIME[variant];require(sha(spec["manifest"])==spec["manifest_sha"],"Accepted runtime manifest changed")
    m=read(spec["manifest"])
    require(m["schema_version"]==1 and len(m["files"])==spec["count"],"Runtime inventory shape/count")
    digest=hashlib.sha256(json.dumps(m["files"],sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()).hexdigest()
    require(digest==m["inventory_sha256"]==spec["inventory_sha"],"Canonical inventory hash differs")
    require(m["runtime_identity"]["mlx_version"]==spec["version"] and
            m["runtime_identity"]["mlx_metal_version"]==spec["version"],"Runtime version differs")
    return spec,m
def runtime_verify(spec, manifest):
    tree=P(spec["tree"])
    require(tree.is_dir() and not tree.is_symlink(),"Expected a real pinned runtime directory")
    entries=list(tree.rglob("*"))
    require(all(not x.is_symlink() and (x.is_file() or x.is_dir()) for x in entries),
            "Pinned runtime contains a symlink or unsupported entry")
    actual={str(x.relative_to(tree)) for x in entries if x.is_file()}
    require(actual==set(manifest["files"]),"Runtime path set differs")
    for name,pin in manifest["files"].items():
        p=tree/rel(name)
        require(p.is_file() and p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Runtime file differs: "+name)
def base_preflight(path):
    base=read(path);require(base["schema"]=="kat.e05.app-host-prepared.v1","Use accepted E06 prepared source receipt")
    require(P(base["parent_host"]).resolve()==PARENT and P(base["host_root"]).resolve().parent==PARENT,"Wrong base host")
    src=P(base["source_root"]);require(src==P(base["host_root"])/"source","Wrong source root")
    for name in CONFIGS:require(sha(src/name)==base["settings"][name]["sha256"],"Existing signing/project settings changed")
    ent=plistlib.loads((src/CONFIGS[0]).read_bytes())
    require(ent.get("com.apple.security.app-sandbox") is True and str(PARENT)+"/" in
      ent.get("com.apple.security.temporary-exception.files.absolute-path.read-write",[]),"Existing parent exception absent")
    require(base["bundle_id"]=="app.kattranslator.mlxacceptance.e0120261202.r3","Disposable identity differs")
    return base,src,ent
def git_blobs(revision,names):
    """One read-only cat-file process, no checkout/index/worktree changes."""
    queries="".join(revision+":"+name+"\n" for name in names).encode()
    raw=subprocess.run(["git","cat-file","--batch"],cwd=REPO,input=queries,stdout=subprocess.PIPE,check=True).stdout
    stream=io.BytesIO(raw);result={};omitted=[]
    for name in names:
        header=stream.readline().decode().rstrip("\n")
        if header.endswith(" missing"):
            require(name.startswith(("scripts/research/","scripts/validation/")),
                    "Historical production/build input missing: "+name)
            omitted.append(name);continue
        oid,kind,size=header.split();require(kind=="blob","Expected source blob "+name)
        b=stream.read(int(size));require(len(b)==int(size) and stream.read(1)==b"\n","Malformed cat-file response")
        result[name]=b
    require(stream.read()==b"","Unexpected git response suffix")
    return result,omitted
def packaged_omission(name, bundler_source, sandboxed):
    """Match the exact rsync and sandbox omissions in the frozen historical/current bundler."""
    tree=ast.parse(P(bundler_source).read_text());excludes=None;store_omit=None
    for node in ast.walk(tree):
        if isinstance(node,ast.Assign):
            for target in node.targets:
                if isinstance(target,ast.Name) and target.id=="excludes":excludes=ast.literal_eval(node.value)
                if isinstance(target,ast.Name) and target.id=="STORE_OMIT_INDEX":store_omit=ast.literal_eval(node.value)
    require(isinstance(excludes,list) and isinstance(store_omit,tuple),"Frozen bundler omission policy not recognized")
    parts=P(name).parts
    if any(fnmatch.fnmatchcase(part,pattern) for part in parts for pattern in excludes):return "frozen-rsync-exclusion"
    if sandboxed and parts[0].split("-")[0] in store_omit:return "frozen-sandbox-omission"
    if P(name).name==".DS_Store":return "noncode-filesystem-metadata"
    return None

def arm64_sections(path):
    """Compare loadable arm64 section bytes after ordinary bundle relocation/signing."""
    data=P(path).read_bytes();require(len(data)>=32,"Truncated Mach-O")
    magic=struct.unpack_from(">I",data)[0]
    if magic in (0xcafebabe,0xbebafeca,0xcafebabf,0xbfbafeca):
        endian=">" if magic in (0xcafebabe,0xcafebabf) else "<"
        wide=magic in (0xcafebabf,0xbfbafeca);count=struct.unpack_from(endian+"I",data,4)[0]
        matches=[]
        for i in range(count):
            values=struct.unpack_from(endian+("iiQQII" if wide else "iiIII"),data,8+i*(32 if wide else 20))
            if values[0]==0x100000c:matches.append((values[2],values[3]))
        require(len(matches)==1,"Expected one arm64 slice")
        off,size=matches[0];require(off+size<=len(data),"Fat slice exceeds input");data=data[off:off+size]
    require(struct.unpack_from("<I",data)[0]==0xfeedfacf,"Expected arm64 Mach-O64")
    _,cpu,subcpu,_,ncmds,_,_,_=struct.unpack_from("<IiiIIIII",data)
    require(cpu==0x100000c,"Wrong native architecture")
    result=dict(cpu=cpu,subcpu=subcpu,sections={});off=32
    for _ in range(ncmds):
        cmd,size=struct.unpack_from("<II",data,off);require(size>=8 and off+size<=len(data),"Bad load command")
        if cmd==0x19:
            for i in range(struct.unpack_from("<I",data,off+64)[0]):
                at=off+72+i*80;require(at+80<=off+size,"Bad section")
                sec,seg,addr,sz,fo,align,ro,nr,flags,r1,r2,r3=struct.unpack_from("<16s16sQQIIIIIIII",data,at)
                if flags&0xff in (1,12,18):continue
                require(fo+sz<=len(data),"Section exceeds slice")
                name=seg.split(b"\0")[0].decode()+","+sec.split(b"\0")[0].decode()
                result["sections"][name]=dict(bytes=sz,sha256=hashlib.sha256(data[fo:fo+sz]).hexdigest())
        off+=size
    require("__TEXT,__text" in result["sections"],"Missing text section")
    return result

def e05_module():
    path=REPO/"scripts/research/mac-index-runtime/e05_prepare_app_host.py"
    require(sha(path)=="9c328a243ca5e308d9b203cdb141f9f7cbbe85c7113041312c5566366b52c936","Frozen E05 helper changed")
    s=importlib.util.spec_from_file_location("e11_unchanged_e05",path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
def selected_oracles():
    path=HERE/"opus_selected_oracles.json"
    require(sha(path)==SELECTED_ORACLES_SHA,"Versioned selected oracle changed")
    value=read(path)
    require(value["schema"]=="kat.e11.opus-selected-oracles.v1" and
            value["policy"]["workerSHA256"]=="db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8",
            "Wrong selected oracle policy")
    return value
def freeze(a):
    require(a.variant=="selected-combination","This versioned adapter is selected-only; reuse old helpers for B0/Bn")
    oracle=selected_oracles()
    base,base_source,ent=base_preflight(a.base_prepared);spec,manifest=runtime_metadata(a.variant)
    out=evidence(a.output);host=host_path(a.host_root,True)
    revision=subprocess.run(["git","rev-parse",spec["revision"]+"^{commit}"],cwd=REPO,
                            text=True,capture_output=True,check=True).stdout.strip()
    names=sorted(set(base["source_sha256"])-set(CONFIGS)-set(HOOKS))
    blobs,omitted=git_blobs(revision,names)
    for name in CONFIGS+HOOKS:blobs[name]=(base_source/name).read_bytes()
    originals={name:hashlib.sha256(b).hexdigest() for name,b in blobs.items()}
    require(originals["shared/native/OpusGPU/opus_gpu.py"]==oracle["policy"]["workerSHA256"],
            "Committed HEAD does not contain the exact admitted E09 worker; do not use a live overlay")
    text=blobs[TEST_SOURCE].decode()
    if "// BEGIN E11 COMMON HARNESS" in text:
        require(a.variant=="selected-combination","Historical source unexpectedly contains E11")
        text=text.split("// BEGIN E11 COMMON HARNESS",1)[0].rstrip()+"\n"
    if "private func mlxAcceptanceModel()" not in text:
        text+="\n"+(HERE/"e11_guard_support.swift").read_text()
    text+="\n// BEGIN E11 COMMON HARNESS\n"+(HERE/"e11_fullchain_common.swift").read_text()+"\n// END E11 COMMON HARNESS\n"
    factory="e11_candidate_checks.swift" if a.variant=="selected-combination" else "e11_baseline_factory.swift"
    text+="\n// BEGIN E11 VARIANT SUPPORT\n"+(HERE/factory).read_text()+"\n// END E11 VARIANT SUPPORT\n"
    blobs[TEST_SOURCE]=text.encode()
    # The post-E01 bundler validates the actual directory, sibling inventory and lock.
    # Pin the lock from the chosen revision separately; never inherit a live repository link.
    validation_lock_bytes=None
    if a.variant!="b0-reconstruction":
        locked,_=git_blobs(revision,["Dependencies/index-mlx.lock.json"])
        validation_lock_bytes=locked["Dependencies/index-mlx.lock.json"]
        locked_metadata=json.loads(validation_lock_bytes);profile=locked_metadata["runtime_profiles"]["modern"]
        require(profile["frozen_inventory_sha256"]==spec["inventory_sha"] and
                profile["file_count"]==spec["count"] and profile["mlx_version"]==spec["version"] and
                profile["mlx_metal_version"]==spec["version"],"Frozen source lock differs from the accepted runtime")
        require(locked_metadata["preserved_metallibs"],"Frozen shader pins missing")
        for shader in locked_metadata["preserved_metallibs"]:
            require(manifest["files"].get(shader["path"])=={k:shader[k] for k in ("bytes","sha256")},
                    "Frozen lock shader differs from accepted inventory: "+shader["path"])
        require("scripts/prepare-index-mlx.py" in blobs,"Frozen runtime validator missing")
    out.mkdir();tree=out/"tree";tree.mkdir()
    validation_lock=None
    if validation_lock_bytes is not None:
        lock_path=out/"runtime-validation/index-mlx.lock.json";lock_path.parent.mkdir()
        lock_path.write_bytes(validation_lock_bytes);validation_lock=rec(lock_path)
    for name,b in blobs.items():
        p=tree/rel(name);p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b)
    verify(base["base_resources"]);model_pins=read(base["base_resources"]["path"])["model_files"]
    verify(base["freeze"]);base_freeze=read(base["freeze"]["path"])
    verify(base_freeze["signed_parent_entitlements"])
    require(len(model_pins)==8,"Expected eight Index files")
    native=P(spec["native"])
    # Only framework metadata plus the small native binary; no runtime-tree hash in freeze.
    require(sha(native/"OpusRuntime")==spec["native_sha"],"Exact retained native artifact changed")
    f=dict(schema="kat.e11.host-freeze.v1",variant=a.variant,source_revision=revision,host_root=str(host),
      base_prepared=rec(a.base_prepared),base_source_root=str(base_source),source_tree=str(tree),
      sources={name:dict(bytes=len(b),sha256=hashlib.sha256(b).hexdigest()) for name,b in blobs.items()},
      historical_source_sha256=originals,omitted_later_research_files=omitted,
      helper_inputs={name:rec(HERE/name) for name in HELPER_FILES if name !=
        ("e11_baseline_factory.swift" if a.variant=="selected-combination" else "e11_candidate_checks.swift")},
      preparation_helpers={name:rec(HERE/name) for name in ("e11_prepare_app_host.py","e11_prepare_fixtures.py")},
      signed_parent_entitlements=base_freeze["signed_parent_entitlements"],
      config_sha256={name:sha(tree/name) for name in CONFIGS},bundle_id=base["bundle_id"],
      index_model_source=str(PARENT/"model"),index_model_files=model_pins,
      runtime=dict(tree=str(spec["tree"]),manifest=rec(spec["manifest"]),inventory_sha256=spec["inventory_sha"],
                   count=spec["count"],version=spec["version"],verified_tree=False,
                   validation_lock=validation_lock,
                   prepared_layout="historical-symlink-input" if a.variant=="b0-reconstruction" else "real-apfs-clone"),
      native=dict(root=str(native),binary=rec(native/"OpusRuntime"),
                  sections=arm64_sections(native/"OpusRuntime")),
      opus_policy=oracle["policy"],direction_capacity=spec["capacity"],tests=[COMMON_TEST]+([CANDIDATE_TEST] if a.variant=="selected-combination" else []),
      command_environment=base["command_environment"],base_environment=base["test_environment"],
      base_build_argv=base["build_argv"],entitlements=ent,
      scope="fresh reconstruction of frozen configuration; common test-only adaptations; not the historical app binary",
      accepted_fixture_exceptions=list(CONFIGS+HOOKS),status="source_frozen_not_prepared")
    save(out/"freeze.json",f);print(str(out/"freeze.json"))
def overlay_tree(base,destination,replacements):
    destination.mkdir()
    for item in base.iterdir():
        exact=replacements.get(item.name)
        nested={k.split("/",1)[1]:v for k,v in replacements.items() if k.startswith(item.name+"/")}
        target=destination/item.name
        if exact is not None:target.symlink_to(exact,target_is_directory=P(exact).is_dir())
        elif nested:overlay_tree(item.resolve(),target,nested)
        else:target.symlink_to(item.resolve(),target_is_directory=item.is_dir())
    require(all((destination/rel(name)).exists() for name in replacements),"Dependency overlay missing path")
def clone_validated_runtime(source, f, spec, manifest):
    """Only a fresh owned overlay is mutated. Called by explicit prepare, never by freeze."""
    parent=source/"Dependencies/build/index-mlx";destination=parent/"IndexPython"
    require(parent.is_dir() and not parent.is_symlink(),"Owned runtime parent must be real")
    require(destination.is_symlink() and destination.resolve()==P(spec["tree"]).resolve(),
            "Expected the just-created pinned runtime alias")
    verify(f["runtime"]["manifest"]);verify(f["runtime"]["validation_lock"])
    sibling=parent/"runtime-files.json";lock=source/"Dependencies/index-mlx.lock.json"
    require(sibling.is_symlink() and lock.is_symlink(),"Expected fresh overlay metadata aliases")
    # These are only links just created inside this new host, never the source targets.
    destination.unlink();sibling.unlink();lock.unlink()
    argv=["/bin/cp","-cRp",str(P(spec["tree"])),str(destination)]
    subprocess.run(argv,check=True)
    require(destination.is_dir() and not destination.is_symlink(),"APFS clone did not produce a real directory")
    shutil.copy2(f["runtime"]["manifest"]["path"],sibling)
    shutil.copy2(f["runtime"]["validation_lock"]["path"],lock)
    require(sha(sibling)==f["runtime"]["manifest"]["sha256"] and
            sha(lock)==f["runtime"]["validation_lock"]["sha256"],"Copied runtime metadata differs")
    validator=source/"scripts/prepare-index-mlx.py"
    require(sha(validator)==f["sources"]["scripts/prepare-index-mlx.py"]["sha256"],"Frozen validator changed")
    # This unchanged script imports only stdlib; validate_prepared performs the full
    # inventory/version/ABI/shader checks without importing or executing an ML runtime.
    namespace={"__file__":str(validator),"__name__":"e11_frozen_runtime_validator"}
    exec(compile(validator.read_text(),str(validator),"exec"),namespace)
    validated=namespace["validate_prepared"](parent,"modern",source)
    require(validated["files"]==manifest["files"] and
            validated["inventory_sha256"]==f["runtime"]["inventory_sha256"],
            "Unchanged validator accepted a different inventory")
    runtime_verify(spec,manifest) # Source remains exactly pinned after cloning/validation.
    return dict(tree=str(destination),copy_argv=argv,mode="APFS-clone",
        manifest=rec(sibling),lock=rec(lock),validator=rec(validator),
        validated_profile="modern",validated_files=len(validated["files"]),
        inventory_sha256=validated["inventory_sha256"],exact_validate_prepared_passed=True,
        source_reverified_after_copy=True)

def verify_sources(receipt):
    src=P(receipt["source_root"])
    for name,pin in receipt["sources"].items():
        p=src/rel(name);require(p.stat().st_size==pin["bytes"] and sha(p)==pin["sha256"],"Build source changed "+name)
def prepare(a):
    f=read(a.freeze);require(f["schema"]=="kat.e11.host-freeze.v1","Wrong E11 freeze")
    require(f["variant"]=="selected-combination" and f["opus_policy"]==selected_oracles()["policy"],
            "Only this selected revision can be prepared")
    verify(f["base_prepared"]);base,base_source,ent=base_preflight(f["base_prepared"]["path"])
    for row in list(f["helper_inputs"].values())+list(f["preparation_helpers"].values()):verify(row)
    verify(f["runtime"]["manifest"]);spec,manifest=runtime_metadata(f["variant"])
    require(str(spec["tree"])==f["runtime"]["tree"],"Runtime source root differs")
    runtime_verify(spec,manifest) # Heavy I/O, explicitly reserved to the owner's E11 window.
    verify(f["native"]["binary"])
    host=host_path(f["host_root"],True);source=host/"source";source.mkdir(parents=True);(host/"test-data").mkdir()
    copied={}
    for name,pin in f["sources"].items():
        original=P(f["source_tree"])/rel(name)
        require(original.stat().st_size==pin["bytes"] and sha(original)==pin["sha256"],"Frozen source changed "+name)
        target=source/name;target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(original,target)
        copied[name]=pin.copy()
    for name in HOOKS:
        p=source/name;text=p.read_text();old=str(P(base["host_root"])/"test-data")
        require(text.count(old)==1,"Expected exact accepted data-root hook in "+name)
        p.write_text(text.replace(old,str(host/"test-data")));copied[name]=dict(bytes=p.stat().st_size,sha256=sha(p))
    for name,pin in f["config_sha256"].items():require(sha(source/name)==pin,"Cloned signing/project settings changed")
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
    overlay_tree((base_source/"Dependencies").resolve(),source/"Dependencies",{
      "build/opus/OpusRuntime.xcframework":wrapper,"build/index-mlx/IndexPython":P(f["runtime"]["tree"])})
    owned_runtime=None
    if f["variant"]!="b0-reconstruction":
        owned_runtime=clone_validated_runtime(source,f,spec,manifest)
        for row in (owned_runtime["manifest"],owned_runtime["lock"]):
            copied[str(P(row["path"]).relative_to(source))]={k:row[k] for k in ("bytes","sha256")}
    (source/".build/wayu-env").symlink_to((base_source/".build/wayu-env").resolve(),target_is_directory=True)
    env=dict(f["base_environment"])
    for key in list(env):
        if key.startswith("KAT_OPUS_") or key.startswith("KAT_E05_") or key.startswith("KAT_E06_"):del env[key]
    env.update(KAT_ACCEPTANCE_HOST_ROOT=str(host),KAT_ACCEPTANCE_DATA_ROOT=str(host/"test-data"),
      KAT_MLX_MODEL_PATH=str(host/"model"),KAT_ACCEPTANCE_RESOURCE_RECEIPT=str(host/"resource-freeze.json"),
      KAT_EXPECTED_MLX_VERSION=f["runtime"]["version"],KAT_E11_ACCEPTANCE="1")
    env.pop("KAT_ACCEPTANCE_RESOURCE_SHA256",None)
    argv=[x for x in f["base_build_argv"] if not x.startswith("-only-testing:")]
    argv=[x.replace(str(base_source),str(source)).replace(str(P(base["host_root"])/"DerivedData"),str(host/"DerivedData")) for x in argv]
    argv+=["-only-testing:"+x for x in f["tests"]]
    result=dict(schema="kat.e11.host-prepared.v1",freeze=rec(a.freeze),host_root=str(host),source_root=str(source),
       variant=f["variant"],source_revision=f["source_revision"],sources=copied,config_sha256=f["config_sha256"],
       tests=f["tests"],bundle_id=f["bundle_id"],command_environment=f["command_environment"],
       test_environment=env,build_argv=argv,runtime_input_verified=True,owned_runtime=owned_runtime,index_model_files=f["index_model_files"],
       index_model_source=f["index_model_source"],direction_capacity=f["direction_capacity"],
       status="prepared_not_built_no_models_copied",scope=f["scope"])
    save(host/"preparation.json",result);print(str(host/"preparation.json"));print(json.dumps(argv))
def expand(value,testroot):
    if isinstance(value,str):return value.replace("__TESTROOT__",str(testroot))
    if isinstance(value,list):return [expand(x,testroot) for x in value]
    if isinstance(value,dict):return {k:expand(v,testroot) for k,v in value.items()}
    return value
def targets(x):
    if x.get("TestConfigurations"):
        return [t for c in x["TestConfigurations"] for t in c.get("TestTargets",[])
                if t.get("BlueprintName")=="MacRuntimeTests" or t.get("TargetName")=="MacRuntimeTests"]
    return [x["MacRuntimeTests"]] if "MacRuntimeTests" in x else []
def seal(a):
    p=read(a.prepared);require(p["schema"]=="kat.e11.host-prepared.v1","Wrong prepared host")
    require(p["variant"]=="selected-combination","Do not reseal historical controls with the selected adapter")
    oracle=selected_oracles()
    verify(p["freeze"]);f=read(p["freeze"]["path"]);verify_sources(p)
    host=host_path(p["host_root"]);source=P(p["source_root"])
    for name,digest in p["config_sha256"].items():require(sha(source/name)==digest,"Signing/project setting changed")
    verify(f["signed_parent_entitlements"])
    expected=plistlib.loads(P(f["signed_parent_entitlements"]["path"]).read_bytes());actual=plistlib.loads(P(a.signed_entitlements).read_bytes())
    require(actual==expected,"Signed entitlements changed; preserve settings and investigate")
    app=P(a.app).resolve();require(app.is_relative_to(host/"DerivedData"),"Built app must be in the fresh host")
    contents=app/"Contents";info=plistlib.loads((contents/"Info.plist").read_bytes())
    require(info["CFBundleIdentifier"]==p["bundle_id"],"App bundle ID changed")
    require(arm64_sections(contents/"Frameworks/OpusRuntime.framework/OpusRuntime")==f["native"]["sections"],"Wrong packaged native sections")
    require(sha(contents/"Resources/OpusPython/opus_gpu.py")==p["sources"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"],"Wrong historical/current worker")
    # Verify all accepted runtime input files; package differences are explicitly checked below.
    spec,manifest=runtime_metadata(p["variant"]);runtime_verify(spec,manifest)
    if p.get("owned_runtime") is not None:
        owned=p["owned_runtime"]
        require(P(owned["tree"])==source/"Dependencies/build/index-mlx/IndexPython","Wrong owned runtime clone")
        verify(owned["manifest"]);verify(owned["lock"]);verify(owned["validator"])
        require(owned["exact_validate_prepared_passed"] and owned["inventory_sha256"]==spec["inventory_sha"],
                "Owned runtime validation receipt differs")
        runtime_verify(dict(spec,tree=P(owned["tree"])),manifest)
    packaged=contents/"Resources/IndexPython";source_runtime=P(spec["tree"])
    checked={};omitted=[]
    for name,pin in manifest["files"].items():
        q=packaged/rel(name)
        if not q.is_file():
            reason=packaged_omission(name,source/"scripts/bundle-macos-runtimes.py",expected.get("com.apple.security.app-sandbox") is True)
            require(reason is not None,"Packaged runtime lost a pinned input: "+name)
            omitted.append(dict(path=name,reason=reason));continue
        digest=sha(q)
        if name=="index_mlx.py":
            # The frozen bundle script explicitly overlays this app worker after copying
            # the runtime. E08 may change the selected worker while B0/Bn stay frozen.
            require(digest==p["sources"]["shared/native/IndexMLX/index_mlx.py"]["sha256"],
                    "Packaged app worker does not match the chosen source revision")
            checked[name]="exact-frozen-app-worker-overlay";continue
        if digest!=pin["sha256"]:
            require(q.suffix in (".so",".dylib") and arm64_sections(q)==arm64_sections(source_runtime/name),
                    "Packaged runtime content differs: "+name)
            checked[name]="equal-loadable-sections-after-packaging"
        else:checked[name]="byte-identical"
    # Exact additional workers come from the frozen source, not a pre-E05 global cache.
    for name in ("index_mlx.py","index_glossary.py"):
        require(sha(packaged/name)==p["sources"]["shared/native/IndexMLX/"+name]["sha256"],"Wrong Index worker")
    version=spec["version"]
    selected=["IndexPython/index_mlx.py","IndexPython/index_glossary.py",
      "IndexPython/mlx-"+version+".dist-info/METADATA","IndexPython/mlx_metal-"+version+".dist-info/METADATA",
      "IndexPython/mlx/lib/mlx.metallib",
      "IndexPython/omlx/custom_kernels/decode_fast/omlx_decode_fast_kernels.metallib",
      "IndexPython/omlx/custom_kernels/qwen35_prefill/omlx_qwen35_prefill_kernels.metallib",
      "IndexPython/omlx/custom_kernels/qwen35_prefill/omlx_qwen35_prefill_kernels_nax.metallib"]
    resource=dict(schema=1,expected_mlx_version=version,
      files={name:sha(contents/"Resources"/name) for name in selected},model_files=p["index_model_files"])
    resource_path=host/"resource-freeze.json";save(resource_path,resource)
    staged=read(a.fixture_stage);require(staged["schema"]=="kat.e11.fixture-stage.v1" and staged["host_root"]==str(host),"Wrong fixture stage")
    require(f["opus_policy"]==oracle["policy"] and
            f["helper_inputs"]["opus_selected_oracles.json"]==rec(HERE/"opus_selected_oracles.json") and
            p["sources"]["shared/native/OpusGPU/opus_gpu.py"]["sha256"]==oracle["policy"]["workerSHA256"],
            "Frozen selected source/policy/oracle linkage differs")
    big_prefix=staged["paths"]["big"]+"/"
    actual_big={name[len(big_prefix):]:pin for name,pin in staged["files"].items() if name.startswith(big_prefix)}
    require(actual_big==oracle["modelFiles"] and len(actual_big)==18,"Oracle and actual staged Big weights differ")
    for name,pin in staged["files"].items():
        q=host/rel(name);require(q.is_relative_to(host/"e11-inputs") and q.stat().st_size==pin["bytes"] and sha(q)==pin["sha256"],"Changed staged fixture")
    for name,pin in p["index_model_files"].items():
        q=host/"model"/rel(name)
        require(q.stat().st_size==pin["bytes"] and sha(q)==pin["sha256"],"Staged Index model differs")
    # Seal all packaged files used by this research host, including linked ASR/TTS libraries
    # and the app binary containing statically linked Whisper and the Swift harness.
    resources={}
    roots=[contents/"Frameworks",contents/"Resources/IndexPython",contents/"Resources/OpusPython",
           contents/"Resources/python",contents/"Resources/WayuPython",contents/"MacOS"]
    for root in roots:
        for q in root.rglob("*"):
            if q.is_file():resources[str(q.relative_to(contents))]=sha(q)
    inputs=dict(schema="kat.e11.inputs.v1",variant=p["variant"],sourceRevision=p["source_revision"],mlxVersion=version,
      directionCapacity=p["direction_capacity"],paths=staged["paths"],files=staged["files"],resources=resources,
      fixtures=staged["fixtures"],textSegments=staged["textSegments"],ocrText=staged["ocrText"],
      opusOracles=oracle) # Inline metadata only: shared audio/model file inventory remains byte-identical to B0/Bn.
    inputs_path=host/"e11-inputs/receipt.json";save(inputs_path,inputs)
    out=host/P(a.output_name);require(out.parent==host and out.name.startswith("e11-") and not out.exists(),"Fresh E11 launch directory required");out.mkdir()
    original=P(a.xctestrun).resolve();require(original.is_relative_to(host/"DerivedData"),"Wrong xctestrun root")
    x=expand(plistlib.loads(original.read_bytes()),original.parent);selected_targets=targets(x);require(len(selected_targets)==1,"Exactly one Mac test target required")
    env=dict(p["test_environment"]);env.update(KAT_ACCEPTANCE_RESOURCE_SHA256=sha(resource_path),
       KAT_E11_INPUT_RECEIPT=str(inputs_path),KAT_E11_INPUT_SHA256=sha(inputs_path))
    launches=[]
    for test in p["tests"]:
        y=json.loads(json.dumps(x));target=targets(y)[0];require(P(target["TestHostPath"]).resolve()==app,"Wrong XCTest host")
        method="fullchain" if test==COMMON_TEST else "interactions"
        run_env=dict(env,KAT_E11_OUTPUT=str(host/"e11-results"/a.output_name/method))
        for kind in ("EnvironmentVariables","TestingEnvironmentVariables"):
            target.setdefault(kind,{}).update(run_env)
            for variable in ("DYLD_FRAMEWORK_PATH","DYLD_LIBRARY_PATH"):
                previous=target[kind].get(variable,"")
                target[kind][variable]=str(contents/"Frameworks")+(":"+previous if previous else "")
            target[kind]["DYLD_PRINT_LIBRARIES"]="1"
        target["OnlyTestIdentifiers"]=[test.split("/",1)[1]];target["IsEnabled"]=True
        if y.get("TestConfigurations"):
            for config in y["TestConfigurations"]:config["TestTargets"]=[t for t in config.get("TestTargets",[]) if t is target]
        else:y={k:v for k,v in y.items() if k.startswith("__") or k=="MacRuntimeTests"}
        run=out/(method+".xctestrun");run.write_bytes(plistlib.dumps(y));result=out/(method+".xcresult")
        argv=["xcodebuild","test-without-building","-xctestrun",str(run),"-destination","platform=macOS,arch=arm64",
          "-parallel-testing-enabled","NO","-jobs","4","-resultBundlePath",str(result)]
        launches.append(dict(test=test,method=method,argv=argv,environment=p["command_environment"],
          xctestrun=rec(run),result=str(result),output=run_env["KAT_E11_OUTPUT"],expected_tests=1,expected_skipped=0))
    save(out/"launch.json",dict(schema="kat.e11.launch.v1",prepared=rec(a.prepared),input_receipt=rec(inputs_path),
      resource_receipt=rec(resource_path),app=str(app),native=rec(contents/"Frameworks/OpusRuntime.framework/OpusRuntime"),
      launches=launches,status="sealed_not_run",runtime_package_check=checked,omitted_cache_inputs=omitted,
      scope=p["scope"],requirements=["fresh AppPID per invocation","xcresult 1 passed, zero skipped",
       "actual DYLD_PRINT_LIBRARIES embedded-native path for AppPID","preserve raw report/PCM/event/memory",
       "reverify source/resource/input receipt pins after runs","no automatic promotion"]))
    print(str(out/"launch.json"))
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest="mode",required=True)
    q=sub.add_parser("freeze");q.add_argument("--variant",choices=["selected-combination"],required=True);q.add_argument("--base-prepared",type=P,default=BASE_PREP)
    q.add_argument("--host-root",type=P,required=True);q.add_argument("--output",type=P,required=True)
    q=sub.add_parser("prepare");q.add_argument("--freeze",type=P,required=True)
    q=sub.add_parser("seal")
    for key in ("prepared","app","xctestrun","signed-entitlements","fixture-stage"):q.add_argument("--"+key,type=P,required=True)
    q.add_argument("--output-name",default="e11-functional-r1")
    a=parser.parse_args()
    require(subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max","M1 Max only")
    globals()[a.mode](a)
if __name__=="__main__":main()
