#!/usr/bin/env python3
"""Clone an accepted Mac research host without changing project/signing/entitlements.
All modes prepare files/commands only: never invoke build, codesign, test, or model copy.
"""
import argparse, hashlib, json, os, pathlib, plistlib, shutil, struct, sys
P=pathlib.Path
REPO=P(__file__).resolve().parents[3]
OLD_RECEIPT=REPO/'.build/apple-mlx-integration-2026-12-02/mac-acceptance-r3/acceptance.json'
CONFIGS=['apps/macos/KatTranslatorMac.xcodeproj/project.pbxproj',
'apps/macos/KatTranslatorMac.xcodeproj/xcshareddata/xcschemes/KatTranslatorMac.xcscheme',
'.build/acceptance-host.entitlements','.build/macos-signing.xcconfig']
OVERLAYS=[
'shared/packages/OfflineCore/Sources/OfflineCore/SpeechBackends.swift',
'shared/packages/OfflineCore/Sources/OfflineCore/TranslationProgress.swift',
'shared/packages/OfflineCore/Sources/OfflineCore/OpusTextSegments.swift',
'shared/packages/OfflineCore/Sources/OfflineCore/ConversationPipeline.swift',
'shared/packages/OfflineCore/Sources/OfflineCore/ImageTranslation.swift',
'shared/packages/OfflineCore/Sources/OfflineCore/RetainedTranslationBackend.swift',
'shared/apple/Translation/RoutedTranslationBackend.swift',
'shared/apple/Translation/OpusTranslationBackend.swift',
'apps/macos/OpusGPUTranslationBackend.swift',
'shared/native/OpusGPU/opus_gpu.py',
'shared/native/OpusRuntime/OpusRuntime.cpp','shared/native/OpusRuntime/OpusRuntime.h',
'shared/native/OpusRuntime/exports.txt',
'shared/packages/OfflineCore/Tests/OfflineCoreTests/OpusModelTests.swift',
'shared/packages/OfflineCore/Tests/OfflineCoreTests/TranslationProgressTests.swift',
'shared/packages/OfflineCore/Tests/OfflineCoreTests/ConversationPipelineTests.swift',
'shared/packages/OfflineCore/Tests/OfflineCoreTests/ImageTranslationTests.swift',
'shared/packages/OfflineCore/Tests/OfflineCoreTests/RetainedTranslationTests.swift',
'apps/macos/tests/runtime/MacIntegrationTests.swift',
'apps/macos/tests/runtime/OpusRoutingTests.swift',
'apps/macos/tests/runtime/OpusGPUIntegrationTests.swift']
TESTS=[
'MacRuntimeTests/OpusGPUIntegrationTests/testRealReadyBatchesTextOCRAndScalarVoiceParity',
'MacRuntimeTests/OpusGPUIntegrationTests/testRealDirectionsReadyBatchAndScalarParity',
'MacRuntimeTests/OpusGPUIntegrationTests/testRealMetalDirectionsCancellationAndReuse',
'MacRuntimeTests/MacIntegrationTests/testOpusCancellationKeepsWarmWorker',
'MacRuntimeTests/MacIntegrationTests/testOpusReadyBatchWireRetryCancellationAndReuse',
'MacRuntimeTests/MacIntegrationTests/testOpusDirectionRoutingOnQueue',
'MacRuntimeTests/OpusRoutingTests/testSwitchingRoutesTranslationAndUnloadsPreviousEngine']
ROOT_FILE='shared/apple/Models/ModelDownloader.swift'
ENTRY_FILE='apps/macos/KatMacApp.swift'
NATIVE_REL='macos-arm64/OpusRuntime.framework/OpusRuntime'
PACKED_NATIVE='Frameworks/OpusRuntime.framework/OpusRuntime'
PACKED_WORKER='Resources/OpusPython/opus_gpu.py'
def require(ok,message):
    if not ok:raise RuntimeError(message)
def read(p):return json.loads(P(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with P(p).open('rb') as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def write_new(p,value):
    p=P(p);p.parent.mkdir(parents=True,exist_ok=True)
    with p.open('x') as f:f.write(json.dumps(value,ensure_ascii=False,indent=2,sort_keys=True)+'\n')
def relative(name):
    p=P(name);require(not p.is_absolute() and '..' not in p.parts,'Invalid relative input '+name);return p
def record(p):
    p=P(p);return {'path':str(p.resolve()),'bytes':p.stat().st_size,'sha256':sha(p)}
def verify_record(r):
    p=P(r['path']);require(p.is_file() and p.stat().st_size==r['bytes'] and sha(p)==r['sha256'],'Changed input '+str(p))
def source_setting_pins(old):
    src=P(old['source_root']);return {name:record(src/name) for name in CONFIGS}
def old_preflight(receipt):
    old=read(receipt);host=P(old['host_root']).resolve();src=P(old['source_root']).resolve()
    require(old['schema']==1 and src==host/'source','Unexpected parent receipt')
    require(host.name=='KatMLXAcceptance-20261202-r3' and host.parent==P.home()/'Library/Developer/Xcode/DerivedData','Unexpected accepted parent host')
    require(old['bundle_id']=='app.kattranslator.mlxacceptance.e0120261202.r3','Unexpected bundle')
    require(sha(old['resource_receipt'])==old['resource_receipt_sha256'],'Parent runtime receipt changed')
    for name,digest in old['generated_sha256'].items():require(sha(src/name)==digest,'Parent generated settings changed '+name)
    ent=plistlib.loads((src/CONFIGS[2]).read_bytes())
    require(ent.get('com.apple.security.app-sandbox') is True,'Parent is not the accepted sandbox fixture')
    require(str(host)+'/' in ent.get('com.apple.security.temporary-exception.files.absolute-path.read-write',[]),'Parent exception absent')
    require(str(host) not in (src/CONFIGS[0]).read_text(),'Project has absolute parent-host references; cannot copy exactly')
    require('$(PROJECT_DIR)/../..' in (src/CONFIGS[0]).read_text(),'Expected relative project root missing')
    return old,host,src,ent
def owned_output(path,host=None):
    original=P(path).expanduser();p=original.resolve()
    require(not original.is_symlink(),'Output must not be a symlink')
    if host is not None:require(p.parent==host and p.name.startswith('e05-'),'New host must be a direct e05-* child of accepted host')
    else:require(p.is_relative_to(REPO/'.build'),'Evidence output must be under repository .build')
    require(not p.exists(),'Refusing to overwrite '+str(p));return p
def permitted_overlay(name):
    relative(name)
    roots=('shared/packages/OfflineCore/Sources/OfflineCore/','shared/packages/OfflineCore/Tests/OfflineCoreTests/',
        'shared/apple/Translation/','apps/macos/tests/runtime/','shared/native/OpusRuntime/',
        'shared/native/OpusGPU/','tests/fixtures/')
    return name in OVERLAYS or name.startswith(roots)
def macho_sections(path):
    """Fingerprint loadable section bytes; code signing/install_name_tool may alter headers/LINKEDIT."""
    data=P(path).read_bytes()
    require(len(data)>=32 and struct.unpack_from('<I',data)[0]==0xfeedfacf,'Expected thin Mach-O64 '+str(path))
    _,cpu,subcpu,_,ncmds,_,_,_=struct.unpack_from('<IiiIIIII',data)
    result={'cpu':cpu,'subcpu':subcpu,'sections':{}};off=32
    for _ in range(ncmds):
        cmd,size=struct.unpack_from('<II',data,off);require(size>=8 and off+size<=len(data),'Invalid load command')
        if cmd==0x19:
            nsects=struct.unpack_from('<I',data,off+64)[0]
            for i in range(nsects):
                at=off+72+i*80;require(at+80<=off+size,'Invalid section')
                sec,seg,addr,sz,fo,align,ro,nr,flags,r1,r2,r3=struct.unpack_from('<16s16sQQIIIIIIII',data,at)
                name=seg.split(b'\0')[0].decode()+','+sec.split(b'\0')[0].decode()
                if flags&0xff in (1,12,18):continue
                require(fo+sz<=len(data),'Section exceeds file')
                result['sections'][name]={'bytes':sz,'sha256':hashlib.sha256(data[fo:fo+sz]).hexdigest()}
        off+=size
    require('__TEXT,__text' in result['sections'],'No executable text section')
    return result
def template(a):
    old,host,src,ent=old_preflight(a.parent_receipt)
    out=owned_output(a.output)
    proposal={
        'schema':'kat.e05.app-host-template.v1','status':'template_current_sources_not_frozen',
        'parent_receipt':record(a.parent_receipt),'parent_host':str(host),'parent_source':str(src),
        'proposed_host':str(host/'e05-app-r1'),'bundle_id':old['bundle_id'],
        'settings':source_setting_pins(old),'entitlements':ent,'overlay_paths':OVERLAYS,
        'tests':TESTS,'old_resource_receipt':record(old['resource_receipt']),
        'signed_parent_entitlements':record(P(a.parent_receipt).parent/'signed-fixture-entitlements.plist'),
        'source_guards_to_retarget_only':[ROOT_FILE,ENTRY_FILE],
        'existing_temp_root':old['isolation']['temporary_root'],
        'pending':['Final Apple/Python source freeze','Complete isolated E05 OpusRuntime.xcframework',
                   'Big and optional direction public fixture clones under parent host',
                   'Future build, signed-entitlements evidence, resource seal and test run'],
        'claims':['Source preflight only; parent file exception covers descendant path syntactically',
                  'Actual sandbox child read/write still requires real app execution',
                  'No model copy; no project regeneration; no signing-setting edits; no build/test invocation']}
    write_new(out,proposal);print(str(out))
def freeze(a):
    t=read(a.template);require(t['schema']=='kat.e05.app-host-template.v1','Wrong template')
    verify_record(t['parent_receipt']);old,host,src,ent=old_preflight(t['parent_receipt']['path'])
    dest=owned_output(a.host_root,host);out=owned_output(a.output)
    names=list(dict.fromkeys(t['overlay_paths']+a.include))
    require(all(permitted_overlay(n) and not any(x in n for x in ('.xcodeproj','.entitlements','.xcconfig')) for n in names),'Overlay outside E05 source/fixture allowlist')
    require(ROOT_FILE not in names and ENTRY_FILE not in names,'Keep accepted startup adaptations; retarget only fixture path')
    tests=list(dict.fromkeys(t['tests']+a.add_test))
    for ident in tests:
        target,cls,method=ident.split('/')
        require(target=='MacRuntimeTests','Only Mac runtime tests in this host recipe')
        file=REPO/'apps/macos/tests/runtime'/(cls+'.swift')
        require(file.is_file() and ('func '+method+'(') in file.read_text(),'Final test source not ready: '+ident)
    overlays={name:record(REPO/name) for name in names}
    native=a.opus_framework.expanduser().resolve()
    require(native.name in ('OpusRuntime.xcframework','OpusRuntime.framework'),'Supply isolated E05 framework or xcframework')
    kind='xcframework' if native.name.endswith('.xcframework') else 'framework'
    framework=native/'macos-arm64/OpusRuntime.framework' if kind=='xcframework' else native
    container_info=native/'Info.plist' if kind=='xcframework' else framework/'Resources/Info.plist'
    require(container_info.is_file() and (framework/'OpusRuntime').is_file(),'Incomplete isolated native artifact')
    require(native.is_relative_to(REPO/'.build'),'Use the isolated candidate, not product framework replacement')
    require(sha(framework/'Headers/OpusRuntime.h')==overlays['shared/native/OpusRuntime/OpusRuntime.h']['sha256'],'Candidate framework header differs from frozen E05 header')
    native_files={(str(p.relative_to(native)) if kind=='xcframework' else 'macos-arm64/OpusRuntime.framework/'+str(p.relative_to(native))):record(p) for p in native.rglob('*') if p.is_file()}
    native_container=record(src/'Dependencies/build/opus/OpusRuntime.xcframework/Info.plist')
    expected_native=macho_sections(framework/'OpusRuntime')
    # All original accepted snapshot files are read now, but no sources or fixtures are copied.
    for name,digest in old['snapshot_sha256'].items():require(sha(src/name)==digest,'Accepted snapshot changed '+name)
    for row in overlays.values():verify_record(row)
    data={
        'schema':'kat.e05.app-host-freeze.v1','parent_receipt':t['parent_receipt'],'template':record(a.template),
        'host_root':str(dest),'source_root':str(dest/'source'),'bundle_id':old['bundle_id'],
        'settings':source_setting_pins(old),'overlays':overlays,'tests':tests,
        'native_framework':str(native),'native_kind':kind,'native_container_metadata':native_container,
        'native_files':native_files,'native_sections':expected_native,
        'old_resource_receipt':t['old_resource_receipt'],'signed_parent_entitlements':t['signed_parent_entitlements'],
        'status':'frozen_not_copied_not_built'}
    write_new(out,data);print(str(out))
def dependency_overlay(base,dst,parts,replacement):
    dst.mkdir()
    for item in base.iterdir():
        target=dst/item.name
        if item.name==parts[0]:
            if len(parts)==1:target.symlink_to(replacement,target_is_directory=True)
            else:dependency_overlay(item.resolve(),target,parts[1:],replacement)
        else:target.symlink_to(item.resolve(),target_is_directory=item.is_dir())
def prepare(a):
    f=read(a.freeze);require(f['schema']=='kat.e05.app-host-freeze.v1','Wrong freeze')
    verify_record(f['parent_receipt']);old,oldhost,oldsrc,ent=old_preflight(f['parent_receipt']['path'])
    host=owned_output(f['host_root'],oldhost);src=host/'source'
    for row in f['settings'].values():verify_record(row)
    for row in f['overlays'].values():verify_record(row)
    for row in f['native_files'].values():verify_record(row)
    for name,digest in old['snapshot_sha256'].items():require(sha(oldsrc/name)==digest,'Accepted source changed '+name)
    host.mkdir();src.mkdir();(host/'test-data').mkdir()
    # Copy only receipt-listed source/config bytes, never unknown caches or old result products.
    names=sorted(set(old['snapshot_sha256'])|set(CONFIGS))
    copied={}
    for name in names:
        relative(name);source=oldsrc/name;target=src/name;target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(source,target);require(sha(target)==sha(source),'Source copy mismatch '+name);copied[name]=sha(target)
    effective=P(f['native_framework'])
    if f['native_kind']=='framework':
        verify_record(f['native_container_metadata'])
        original=(oldsrc/'Dependencies/build/opus/OpusRuntime.xcframework').resolve()
        effective=src/'.build/e05-native-wrapper/OpusRuntime.xcframework';effective.mkdir(parents=True)
        for item in original.iterdir():
            target=effective/item.name
            if item.name=='Info.plist':shutil.copy2(item,target)
            elif item.name=='macos-arm64':
                target.mkdir()
                for child in item.iterdir():
                    replacement=P(f['native_framework']) if child.name=='OpusRuntime.framework' else child.resolve()
                    (target/child.name).symlink_to(replacement,target_is_directory=child.is_dir())
            else:target.symlink_to(item.resolve(),target_is_directory=item.is_dir())
        require((effective/NATIVE_REL).is_file(),'Native wrapper missing Mac entry')
    dependency_overlay((oldsrc/'Dependencies').resolve(),src/'Dependencies',
        ('build','opus','OpusRuntime.xcframework'),effective)
    require((src/'Dependencies/build/opus/OpusRuntime.xcframework').resolve()==effective.resolve(),'Wrong native dependency overlay')
    (src/'.build/wayu-env').symlink_to((oldsrc/'.build/wayu-env').resolve(),target_is_directory=True)
    for name,row in f['overlays'].items():
        target=src/name;target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(row['path'],target);require(sha(target)==row['sha256'],'Overlay changed '+name);copied[name]=sha(target)
    previous=str(oldhost/'test-data');new=str(host/'test-data')
    for name in (ROOT_FILE,ENTRY_FILE):
        p=src/name;text=p.read_text();require(text.count(previous)==1,'Expected one accepted fixture data path in '+name)
        p.write_text(text.replace(previous,new));copied[name]=sha(p)
    for name,row in f['settings'].items():require(sha(src/name)==row['sha256'],'Cloned setting changed '+name)
    base_resources=host/'base-index-resources.json'
    shutil.copy2(f['old_resource_receipt']['path'],base_resources)
    env=dict(old['test_environment'])
    env.update(KAT_ACCEPTANCE_HOST_ROOT=str(host),KAT_ACCEPTANCE_DATA_ROOT=str(host/'test-data'),
        KAT_ACCEPTANCE_RESOURCE_RECEIPT=str(base_resources),KAT_ACCEPTANCE_RESOURCE_SHA256=sha(base_resources))
    # No Index tests are selected; its old, verified research model stays in place without copying.
    build=[v for v in old['commands']['build'] if not v.startswith('-only-testing:')]
    build=[v.replace(str(oldsrc),str(src)).replace(str(oldhost/'DerivedData'),str(host/'DerivedData')) for v in build]
    build.extend('-only-testing:'+x for x in f['tests'])
    receipt={'schema':'kat.e05.app-host-prepared.v1','freeze':record(a.freeze),'host_root':str(host),
        'source_root':str(src),'parent_host':str(oldhost),'bundle_id':old['bundle_id'],'source_sha256':copied,
        'settings':f['settings'],'command_environment':old['command_environment'],'test_environment':env,
        'build_argv':build,'tests':f['tests'],'base_resources':record(base_resources),'status':'prepared_not_built',
        'native_framework':f['native_framework'],'no_large_model_copy':True,
        'limits':['Same owned acceptance bundle/container; fresh ModelDownloader data root',
                  'Do not select old MLX acceptance tests whose root guard requires direct DerivedData parent',
                  'Build only with printed argv; never regenerate project/settings',
                  'No test run until seal verifies new packed resources and entitlements']}
    write_new(host/'preparation.json',receipt)
    print(json.dumps({'receipt':str(host/'preparation.json'),'build_environment':old['command_environment'],'build_argv':build},indent=2))
def expand(value,testroot):
    if isinstance(value,str):return value.replace('__TESTROOT__',str(testroot))
    if isinstance(value,list):return [expand(x,testroot) for x in value]
    if isinstance(value,dict):return {k:expand(v,testroot) for k,v in value.items()}
    return value
def seal(a):
    r=read(a.prepared);require(r['schema']=='kat.e05.app-host-prepared.v1','Wrong prepared receipt')
    verify_record(r['freeze']);f=read(r['freeze']['path']);host=P(r['host_root']);src=P(r['source_root']);parent=P(r['parent_host'])
    for name,digest in r['source_sha256'].items():require(sha(src/name)==digest,'Frozen build source changed '+name)
    for name,row in r['settings'].items():require(sha(src/name)==row['sha256'],'Signing/project setting changed '+name)
    app=a.app.expanduser().resolve();require(app.is_relative_to(host/'DerivedData'),'App must come from fresh derived data')
    contents=app/'Contents';info=plistlib.loads((contents/'Info.plist').read_bytes())
    require(info['CFBundleIdentifier']==r['bundle_id'],'Built bundle identity changed')
    verify_record(f['signed_parent_entitlements']);verify_record(r['base_resources'])
    expected_ent=plistlib.loads(P(f['signed_parent_entitlements']['path']).read_bytes())
    actual_ent=plistlib.loads(a.signed_entitlements.read_bytes())
    require(actual_ent==expected_ent,'Signed entitlements differ from accepted parent; do not broaden them')
    worker=f['overlays']['shared/native/OpusGPU/opus_gpu.py']['sha256']
    require(sha(contents/PACKED_WORKER)==worker,'Packaged E05 worker differs')
    require(macho_sections(contents/PACKED_NATIVE)==f['native_sections'],'Packaged native code/data differs from frozen E05 framework')
    base=read(r['base_resources']['path'])
    files={PACKED_WORKER:worker,PACKED_NATIVE:sha(contents/PACKED_NATIVE)}
    for rel,digest in base['files'].items():
        path='Resources/'+rel;require(sha(contents/path)==digest,'Unchanged Bn resource differs '+rel);files[path]=digest
    fixture=a.opus_path.expanduser().resolve()
    require(fixture.is_relative_to(parent) and all((fixture/x).is_dir() for x in ('zle-en','en-zle')),'Use public Big fixtures under accepted parent root')
    out=owned_output(a.output,host);out.mkdir()
    resource={'schema':1,'files':files,'bundle_id':r['bundle_id'],'allowed_host_root':str(parent),
        'prepared_receipt_sha256':sha(a.prepared),'native_input_sha256':f['native_files'][NATIVE_REL]['sha256'],
        'native_section_equivalence':True,'signed_entitlements_sha256':sha(a.signed_entitlements)}
    rr=out/'e05-resources.json';write_new(rr,resource)
    testroot=a.xctestrun.resolve().parent
    require(testroot.is_relative_to(host/'DerivedData'),'Use xctestrun produced by fresh host build')
    x=expand(plistlib.loads(a.xctestrun.read_bytes()),testroot)
    env=dict(r['test_environment'])
    env.update(KAT_OPUS_GPU_TEST='1',KAT_OPUS_GPU_PATH=str(fixture),
        KAT_E05_RESOURCE_RECEIPT=str(rr),KAT_E05_RESOURCE_SHA256=sha(rr))
    if any('testRealDirectionsReadyBatchAndScalarParity' in q for q in r['tests']):require(a.directions_path is not None,'Selected real directions test requires prepared fixture root')
    if a.directions_path:
        directions=a.directions_path.expanduser().resolve()
        require(directions.is_relative_to(parent),'Direction fixtures must be under accepted parent')
        env.update(KAT_OPUS_DIRECTIONS_TEST='1',KAT_OPUS_DIRECTIONS_PATH=str(directions))
    count=0
    for config in x.get('TestConfigurations',[]):
        kept=[]
        for target in config.get('TestTargets',[]):
            if target.get('BlueprintName')=='MacRuntimeTests' or target.get('TargetName')=='MacRuntimeTests':
                require(P(target.get('TestHostPath','')).resolve()==app,'Selected test host differs from verified app')
                target.setdefault('EnvironmentVariables',{}).update(env)
                target.setdefault('TestingEnvironmentVariables',{}).update(env)
                target['OnlyTestIdentifiers']=[q.split('/',1)[1] for q in r['tests']]
                target['IsEnabled']=True;kept.append(target);count+=1
        config['TestTargets']=kept
    # Xcode can emit a legacy top-level format; do not silently create an empty selection.
    if not x.get('TestConfigurations'):
        require('MacRuntimeTests' in x,'Unrecognized xctestrun shape')
        x={k:v for k,v in x.items() if k.startswith('__') or k=='MacRuntimeTests'}
        target=x['MacRuntimeTests'];require(P(target.get('TestHostPath','')).resolve()==app,'Selected test host differs from verified app')
        target.setdefault('EnvironmentVariables',{}).update(env)
        target.setdefault('TestingEnvironmentVariables',{}).update(env)
        target['OnlyTestIdentifiers']=[q.split('/',1)[1] for q in r['tests']];count=1
    require(count==1,'Expected exactly one runtime test target')
    run=out/'E05.xctestrun';run.write_bytes(plistlib.dumps(x))
    require(P(a.result_name).name==a.result_name and a.result_name.endswith('.xcresult'),'Use a result bundle basename')
    result=host/a.result_name
    require(not result.exists(),'Result bundle already exists')
    argv=['xcodebuild','test-without-building','-xctestrun',str(run),'-destination','platform=macOS,arch=arm64',
          '-parallel-testing-enabled','NO','-jobs','4','-resultBundlePath',str(result)]
    write_new(out/'launch.json',{'schema':'kat.e05.app-host-launch.v1','environment':r['command_environment'],'argv':argv,
        'prepared':record(a.prepared),'resource_receipt':record(rr),'xctestrun':record(run),'tests':r['tests'],
        'status':'sealed_not_run','functional_success_requires':['selected cases passed','zero skipped','real OPUS marker',
        'new source/resource hashes','sandbox guards passed','retain xcresult and before/after source/fixture receipts']})
    print(str(out/'launch.json'))
def main():
    parser=argparse.ArgumentParser(description=__doc__);sub=parser.add_subparsers(dest='mode',required=True)
    p=sub.add_parser('template');p.add_argument('--parent-receipt',type=P,default=OLD_RECEIPT);p.add_argument('--output',type=P,required=True)
    p=sub.add_parser('freeze');p.add_argument('--template',type=P,required=True);p.add_argument('--host-root',type=P,required=True)
    p.add_argument('--opus-framework',type=P,required=True);p.add_argument('--output',type=P,required=True)
    p.add_argument('--include',action='append',default=[]);p.add_argument('--add-test',action='append',default=[])
    p=sub.add_parser('prepare');p.add_argument('--freeze',type=P,required=True)
    p=sub.add_parser('seal');p.add_argument('--prepared',type=P,required=True);p.add_argument('--app',type=P,required=True)
    p.add_argument('--xctestrun',type=P,required=True);p.add_argument('--signed-entitlements',type=P,required=True)
    p.add_argument('--opus-path',type=P,required=True);p.add_argument('--directions-path',type=P);p.add_argument('--output',type=P,required=True)
    p.add_argument('--result-name',default='E05Acceptance.xcresult')
    a=parser.parse_args();globals()[a.mode](a)
if __name__=='__main__':main()
