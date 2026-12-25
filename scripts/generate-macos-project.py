#!/usr/bin/env python3
"""Generate a separate native macOS project without changing the iOS project."""
from pathlib import Path
import plistlib, shutil, sys, subprocess, os, runpy, re
root=Path(__file__).resolve().parent.parent
store_project=os.environ.get('KAT_MAC_STORE_PROJECT')
profile_name=os.environ.get('KAT_MAC_PROFILE','modern')
project_dir=os.environ.get('KAT_MAC_PROJECT_DIR')
direct_updates=os.environ.get('KAT_MAC_DIRECT_UPDATES') == '1'
provisioned_direct=os.environ.get('KAT_MAC_PROVISIONED_DIRECT') == '1'
if provisioned_direct:
    direct_team=os.environ.get('KAT_APPLE_TEAM_ID', '')
    if store_project or not project_dir or not re.fullmatch(r'[A-Z0-9]{10}',direct_team):
        raise SystemExit('Provisioned Direct requires an isolated non-Store project and existing Apple team')
    if Path(project_dir).resolve().parent != root/'.build':
        raise SystemExit('Provisioned Direct must be generated in .build/')
if direct_updates and (store_project or profile_name != 'modern' or not project_dir):
    raise SystemExit('Direct updates require an isolated modern public Direct project')
if direct_updates:
    update_dir=Path(project_dir).resolve()
    if update_dir.parent != root/'.build':
        raise SystemExit('Direct updater project must be in .build/')

public_native_value=os.environ.get('KAT_MAC_PUBLIC_NATIVE_ROOT')
public_native=None
if public_native_value:
    public_native=Path(public_native_value).resolve()
    if not direct_updates or root/'.build' not in public_native.parents:
        raise SystemExit('Public remapped runtimes require an isolated modern Direct project under .build/')
    for item in ('libwhisper.a','libTranslationRuntime.dylib','vox/macosx/KatVoxRuntime','OmniVoiceRuntime.xcframework'):
        if not (public_native/item).exists():
            raise SystemExit('Missing public remapped runtime: '+item)

if not store_project and not provisioned_direct:
    signing_identity=runpy.run_path(str(root/'scripts/mac-signing.py'))['resolve_identity']()
    signing_config=(update_dir/'macos-signing.xcconfig' if direct_updates else root/'.build/macos-signing.xcconfig')
    signing_config.parent.mkdir(parents=True,exist_ok=True)
    signing_config.write_text('// Local signing identity; regenerate with generate-macos-project.py.\nKAT_MAC_SIGNING_IDENTITY = '+signing_identity+'\n')

# The tracked project is always the modern one; other profiles are generated into an untracked directory,
# so an interrupted compatibility build cannot leave apps/macos modified.
if profile_name != 'modern' and not store_project and not project_dir:
    raise SystemExit('KAT_MAC_PROFILE='+profile_name+' requires KAT_MAC_PROJECT_DIR (for example .build/macos15-project)')
mac_profile=runpy.run_path(str(root/'scripts/mac-build-profile.py'))['profile'](profile_name, store=bool(store_project))
mac_info='$(KAT_REPO_ROOT)/apps/macos/Info.plist'
if profile_name != 'modern':
    generated=root/'.build/macos15-config/Info.plist'
    generated.parent.mkdir(parents=True,exist_ok=True)
    data=plistlib.loads((root/'apps/macos/Info.plist').read_bytes())
    data['LSMinimumSystemVersion']=mac_profile['minimum']
    data['KatBuildProfile']=profile_name
    generated.write_bytes(plistlib.dumps(data,sort_keys=False))
    mac_info='$(KAT_REPO_ROOT)/.build/macos15-config/Info.plist' 
if direct_updates:
    config=runpy.run_path(str(root/'scripts/macos-direct-update.py'))
    sparkle=root/'Dependencies/build/sparkle/2.11.1'
    if not (sparkle/'Sparkle.xcframework').is_dir() or not (sparkle/'Sparkle-LICENSE.txt').is_file():
        raise SystemExit('Run scripts/prepare-sparkle.sh first.')
    config['verify_sparkle_artifact'](sparkle)
    data=config['direct_update_info'](plistlib.loads((root/'apps/macos/Info.plist').read_bytes()), os.environ.get('KAT_MAC_DIRECT_UPDATE_PUBLIC_KEY',''))
    if os.environ.get('KAT_MAC_DIRECT_UPDATE_BUILD'):
        data['CFBundleVersion']=os.environ['KAT_MAC_DIRECT_UPDATE_BUILD']
    if os.environ.get('KAT_MAC_DIRECT_UPDATE_VERSION'):
        data['CFBundleShortVersionString']=os.environ['KAT_MAC_DIRECT_UPDATE_VERSION']
    update_dir.mkdir(parents=True,exist_ok=True)
    generated=update_dir/'DirectUpdateInfo.plist'
    generated.write_bytes(plistlib.dumps(data,sort_keys=False))
    mac_info='$(KAT_REPO_ROOT)/'+str(generated.relative_to(root))
ns={'__file__':str(root/'scripts/generate-project.py')}
source=(root/'scripts/generate-project.py').read_text().split('# WRITE_IOS_PROJECT')[0]
exec(compile(source,ns['__file__'],'exec'),ns)
objects=ns['objects']; obj=ns['obj']; q=ns['q']; uid=ns['uid']
# Platform-specific views, App Intents and widgets belong to the iOS target.
# Mac-compatible Swift sources live in shared/apple or apps/macos.
def path_for_build(key): return objects.get(objects[key].get('fileRef'),{}).get('path','')
objects[ns['sources']]['files']=[k for k in objects[ns['sources']]['files'] if not path_for_build(k).startswith('apps/ios/')]
objects[ns['resources']]['files']=[k for k in objects[ns['resources']]['files'] if not path_for_build(k).endswith('.xcassets') and path_for_build(k) not in {'apps/ios/Resources/InfoPlist.xcstrings', 'apps/ios/Resources/PrivacyInfo.xcprivacy'}]
for p in sorted((root/'apps/macos').rglob('*')):
 if 'tests' in p.relative_to(root/'apps/macos').parts or any(v.endswith('.xcodeproj') for v in p.parts): continue
 if p.suffix not in ['.swift','.icns','.strings']: continue
 rel=str(p.relative_to(root));ref=obj('mac:'+rel,isa='PBXFileReference',lastKnownFileType='sourcecode.swift' if p.suffix=='.swift' else 'file',path=rel,sourceTree='<group>')
 objects[ns['main']]['children'].append(ref)
 phase=ns['sources'] if p.suffix=='.swift' else ns['resources']
 objects[phase]['files'].append(obj('macbuild:'+rel,isa='PBXBuildFile',fileRef=ref))
frameworks=[]
for name,path in [('Whisper','macos/libwhisper.a'),('Translation','macos/libTranslationRuntime.dylib'),('Sherpa','speech-macos/sherpa-onnx.xcframework'),('Onnx','macos/libonnxruntime.dylib'),('Python','macos/libpython3.11.dylib'),('Omni','omnivoice/OmniVoiceRuntime.xcframework')]:
 if name=='Python':path=mac_profile['python'].removeprefix('Dependencies/build/')+'/lib/libpython3.11.dylib'
 path='Dependencies/build/'+path
 if public_native and name in ('Whisper','Translation','Omni'):
  path=str((public_native/Path(path).name).relative_to(root))
 ref=obj('macfw:'+name,isa='PBXFileReference',lastKnownFileType='wrapper.xcframework' if path.endswith('.xcframework') else 'archive.ar' if path.endswith('.a') else 'compiled.mach-o.dylib',path=path,sourceTree='<group>')
 objects[ns['main']]['children'].append(ref);frameworks.append(obj('maclink:'+name,isa='PBXBuildFile',fileRef=ref))
objects[ns['frameworks']]['files']=[ns['packagebuild'],uid('recognition-build')]+frameworks
bundle=obj('macbundle',isa='PBXShellScriptBuildPhase',buildActionMask='2147483647',files=[],inputPaths=[],outputPaths=[],name='Bundle standalone Mac runtimes',shellPath='/bin/bash',shellScript='python3 "$KAT_REPO_ROOT/scripts/bundle-macos-runtimes.py" "$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"',alwaysOutOfDate='1',runOnlyForDeploymentPostprocessing='0')
objects[ns['target']]['buildPhases']=[ns['sources'],ns['frameworks'],ns['resources'],bundle,ns['identity_phase']]
if direct_updates:
 ref=obj('sparklefw',isa='PBXFileReference',lastKnownFileType='wrapper.xcframework',path='Dependencies/build/sparkle/2.11.1/Sparkle.xcframework',sourceTree='<group>')
 objects[ns['main']]['children'].append(ref)
 objects[ns['frameworks']]['files'].append(obj('sparklelink',isa='PBXBuildFile',fileRef=ref))
 embed=obj('sparkleembed',isa='PBXBuildFile',fileRef=ref,settings={'ATTRIBUTES':['CodeSignOnCopy','RemoveHeadersOnCopy']})
 phase=obj('sparklephase',isa='PBXCopyFilesBuildPhase',buildActionMask='2147483647',files=[embed],name='Embed Sparkle',dstPath='',dstSubfolderSpec='10',runOnlyForDeploymentPostprocessing='0')
 objects[ns['target']]['buildPhases'].insert(-1,phase)
 ref=obj('sparklelicense',isa='PBXFileReference',lastKnownFileType='text',path='Dependencies/build/sparkle/2.11.1/Sparkle-LICENSE.txt',sourceTree='<group>')
 objects[ns['main']]['children'].append(ref)
 objects[ns['resources']]['files'].append(obj('sparklelicensebuild',isa='PBXBuildFile',fileRef=ref))
objects[ns['target']]['dependencies']=[];objects[ns['target']]['name']='KatTranslatorMac';objects[ns['target']]['productName']='Kat translator'
objects[ns['product']]['path']='Kat translator.app'
objects[ns['project']]['targets']=[ns['target']]
objects[ns['products']]['children']=[ns['product']]
python_include='$(KAT_REPO_ROOT)/'+mac_profile['python']+'/include/python3.11'
if not store_project and not provisioned_direct:
 signing_ref=obj('mac-signing-config',isa='PBXFileReference',lastKnownFileType='text.xcconfig',path=str(signing_config.relative_to(root)),sourceTree='<group>')
 objects[ns['main']]['children'].append(signing_ref)
for name in ['Debug','Release']:
 settings=objects[uid('project'+name)]['buildSettings'];settings.pop('IPHONEOS_DEPLOYMENT_TARGET',None);settings.update(SDKROOT='macosx',MACOSX_DEPLOYMENT_TARGET=mac_profile['deployment'],ARCHS='arm64')
 objects[uid('target'+name)].pop('baseConfigurationReference',None)
 if not store_project and not provisioned_direct:objects[uid('target'+name)]['baseConfigurationReference']=signing_ref
 objects[uid('target'+name)]['buildSettings']={
 'PRODUCT_NAME':'Kat translator','PRODUCT_BUNDLE_IDENTIFIER':'org.openoffline.translator.mac','INFOPLIST_FILE':mac_info,'KAT_MAC_PROFILE':profile_name,'GENERATE_INFOPLIST_FILE':'NO','CODE_SIGN_IDENTITY':'$(KAT_MAC_SIGNING_IDENTITY)','CODE_SIGN_STYLE':'Manual','ENABLE_HARDENED_RUNTIME':'NO','CODE_SIGN_ENTITLEMENTS':'$(KAT_REPO_ROOT)/apps/macos/KatMac.entitlements','SUPPORTED_PLATFORMS':'macosx','ENABLE_APP_SANDBOX':'NO','SWIFT_OBJC_BRIDGING_HEADER':'$(KAT_REPO_ROOT)/shared/apple/ASR/BridgingHeader.h','ENABLE_USER_SCRIPT_SANDBOXING':'NO',
 'HEADER_SEARCH_PATHS':['$(inherited)','$(KAT_REPO_ROOT)/Dependencies/build/headers','$(KAT_REPO_ROOT)/shared/native/TranslationRuntime','$(KAT_REPO_ROOT)/Dependencies/build/macos/headers','$(KAT_REPO_ROOT)/Dependencies/build/macos/headers',python_include],
 'LIBRARY_SEARCH_PATHS':['$(inherited)','$(KAT_REPO_ROOT)/Dependencies/build/macos'],
 'GCC_PREPROCESSOR_DEFINITIONS':['$(inherited)','OT_MACOS=1'],
 'OTHER_LDFLAGS':['$(inherited)','-lc++','-framework','Accelerate','-framework','Metal','-framework','Foundation','-framework','CoreML'],
 'LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/../Frameworks']}
ns['attach_tinyasr']([objects[uid('target'+n)]['buildSettings'] for n in ('Debug','Release')], ['macosx'])
if provisioned_direct:
 for name in ('Debug','Release'):
  objects[uid('target'+name)]['buildSettings'].update({
    'CODE_SIGN_STYLE':'Automatic','CODE_SIGN_IDENTITY':'Apple Development',
    'DEVELOPMENT_TEAM':direct_team,'ENABLE_HARDENED_RUNTIME':'YES',
    'CODE_SIGN_ENTITLEMENTS':'$(KAT_REPO_ROOT)/apps/macos/KatMacDirectProvisioned.entitlements'})
 # Official Direct archive only: unlink debug/OSO paths from the already
 # generated main executable, after link/dSYM and before final CodeSign.
 # Do not edit a previously signed artifact or remove global exports.
 phase=objects[ns['identity_phase']]
 phase['shellScript']='set -e\n'+phase['shellScript']+'\nif [ "$ACTION" = install ] && [ "$CONFIGURATION" = Release ]; then\n    binary="$TARGET_BUILD_DIR/$EXECUTABLE_PATH"\n    test -f "$binary"\n    /usr/bin/xcrun strip -S -x "$binary"\n    echo "Kat Direct main pre-sign privacy strip complete"\nfi\n'
if direct_updates:
 for name in ['Debug','Release']:
  settings=objects[uid('target'+name)]['buildSettings']
  settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS']=settings.get('SWIFT_ACTIVE_COMPILATION_CONDITIONS','$(inherited)')+' KAT_DIRECT_UPDATES'
  if public_native:
   settings['KAT_MAC_PUBLIC_NATIVE_ROOT']='$(KAT_REPO_ROOT)/'+str(public_native.relative_to(root))
   # Xcode converts static/dylib file references into -l flags. Put the
   # remapped artifacts first, not the pre-existing local native cache.
   settings['LIBRARY_SEARCH_PATHS'].insert(1,'$(KAT_MAC_PUBLIC_NATIVE_ROOT)')
   settings['OTHER_SWIFT_FLAGS']='$(inherited) -debug-prefix-map $(KAT_REPO_ROOT)=/KatBuild/source -file-prefix-map $(KAT_REPO_ROOT)=/KatBuild/source'

# Hosted runtime tests and native UI tests exercise the actual packaged application.
for name in ['Debug','Release']:
 objects[uid('target'+name)]['buildSettings']['ENABLE_TESTABILITY']='YES'
# Mac App Store variant: identity, sandbox and Info.plist apply to the app target only.
# Command-line overrides would also reach SwiftPM resource bundles (duplicate bundle IDs).
if store_project:
 for name in ['Debug','Release']:
  objects[uid('target'+name)]['buildSettings'].update({
   'PRODUCT_BUNDLE_IDENTIFIER':os.environ.get('KAT_MAC_STORE_BUNDLE_ID','app.kattranslator'),
   'INFOPLIST_FILE':os.environ['KAT_MAC_STORE_INFOPLIST'],
   'CODE_SIGN_ENTITLEMENTS':'$(KAT_REPO_ROOT)/apps/macos/KatMacStore.entitlements','ENABLE_APP_SANDBOX':'YES',
   'CODE_SIGN_STYLE':'Automatic','CODE_SIGN_IDENTITY':'Apple Development','DEVELOPMENT_TEAM':os.environ['KAT_APPLE_TEAM_ID'],
   'ENABLE_TESTABILITY':'NO'})
test_targets=[]
for name,folder,kind in [('MacRuntimeTests','runtime','unit-test'),('MacUITests','ui','ui-testing')]:
 refs=[]
 test_files = sorted((root/'apps/macos/tests'/folder).glob('*.swift'))
 if name == 'MacRuntimeTests': test_files.append(root/'tests/benchmarks/VoiceOriginalIntegrationTests.swift')
 if name == 'MacRuntimeTests' and os.environ.get('KAT_ARTICLE_BENCHMARK_BUILD') == '1':
  test_files.append(root/'tests/benchmarks/ArticleDeviceBenchmarkTests.swift')
 if name == 'MacRuntimeTests' and os.environ.get('KAT_AUDIO_IMPORT_TEST_BUILD') == '1':
  test_files.append(root/'tests/benchmarks/AudioImportIntegrationTests.swift')
 for file in test_files:
  rel=str(file.relative_to(root));ref=obj(rel,isa='PBXFileReference',lastKnownFileType='sourcecode.swift',path=rel,sourceTree='<group>')
  objects[ns['main']]['children'].append(ref);refs.append(obj('build:'+rel,isa='PBXBuildFile',fileRef=ref))
 product=obj(name+'product',isa='PBXFileReference',explicitFileType='wrapper.cfbundle',path=name+'.xctest',sourceTree='BUILT_PRODUCTS_DIR')
 objects[ns['products']]['children'].append(product)
 sources=obj(name+'sources',isa='PBXSourcesBuildPhase',buildActionMask='2147483647',files=refs,runOnlyForDeploymentPostprocessing='0')
 settings={'PRODUCT_NAME':name,'PRODUCT_BUNDLE_IDENTIFIER':'org.openoffline.translator.mac.'+name,'GENERATE_INFOPLIST_FILE':'YES','CODE_SIGN_IDENTITY':'-','CODE_SIGN_STYLE':'Manual','SWIFT_VERSION':'5.0','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@loader_path/../Frameworks','@executable_path/../Frameworks']}
 if kind=='unit-test':
  settings['HEADER_SEARCH_PATHS']=objects[uid('targetRelease')]['buildSettings']['HEADER_SEARCH_PATHS']
  settings['GCC_PREPROCESSOR_DEFINITIONS']=['$(inherited)','OT_MACOS=1']
  settings.update(TEST_HOST='$(BUILT_PRODUCTS_DIR)/Kat translator.app/Contents/MacOS/Kat translator',BUNDLE_LOADER='$(TEST_HOST)')
 else: settings['TEST_TARGET_NAME']='KatTranslatorMac'
 configs=[obj(name+n,isa='XCBuildConfiguration',name=n,buildSettings=settings) for n in ['Debug','Release']]
 cl=obj(name+'configs',isa='XCConfigurationList',buildConfigurations=configs,defaultConfigurationName='Release',defaultConfigurationIsVisible='0')
 phases=[sources]
 for flag,fixture in [('KAT_ARTICLE_BENCHMARK_BUILD','article-device-benchmark.json'),('KAT_AUDIO_IMPORT_TEST_BUILD','audio-import.m4a')]:
  if name != 'MacRuntimeTests' or os.environ.get(flag) != '1': continue
  rel='tests/fixtures/'+fixture
  ref=obj(rel,isa='PBXFileReference',lastKnownFileType='file',path=rel,sourceTree='<group>')
  objects[ns['main']]['children'].append(ref)
  phases.append(obj(name+'resources'+fixture,isa='PBXResourcesBuildPhase',buildActionMask='2147483647',files=[obj('build:'+rel,isa='PBXBuildFile',fileRef=ref)],runOnlyForDeploymentPostprocessing='0'))
 target=obj(name+'target',isa='PBXNativeTarget',buildConfigurationList=cl,buildPhases=phases,buildRules=[],dependencies=[obj(name+'dependency',isa='PBXTargetDependency',target=ns['target'])],name=name,productName=name,productReference=product,productType='com.apple.product-type.bundle.'+kind)
 objects[ns['project']]['targets'].append(target);test_targets.append((name,target))
out=root/'apps/macos/KatTranslatorMac.xcodeproj'
if project_dir and not store_project:
 out=Path(project_dir).resolve()/'KatTranslatorMac.xcodeproj'
 if out.parent.parent.parent != root: raise RuntimeError('KAT_MAC_PROJECT_DIR must be two levels below the repository root')
if store_project:
 # Relative references ('../..') require the same depth below the repository as apps/macos.
 out=Path(store_project).resolve()/'KatTranslatorMac.xcodeproj'
 if out.parent.parent.parent != root: raise RuntimeError('Store project must be two levels below the repository root')
out.mkdir(parents=True,exist_ok=True)
(out/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(f'{key} = {q(value)};' for key,value in objects.items())+'\n}; rootObject = '+ns['project']+'; }\n')
scheme=out/'xcshareddata/xcschemes';scheme.mkdir(parents=True,exist_ok=True)
ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ns["target"]}" BuildableName="Kat translator.app" BlueprintName="KatTranslatorMac" ReferencedContainer="container:KatTranslatorMac.xcodeproj"/>'
(scheme/'KatTranslatorMac.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?><Scheme LastUpgradeVersion="2700" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction><LaunchAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
print(out)

schemefile=scheme/'KatTranslatorMac.xcscheme'
testables=''.join(f'<TestableReference skipped="NO"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{tid}" BuildableName="{name}.xctest" BlueprintName="{name}" ReferencedContainer="container:KatTranslatorMac.xcodeproj"/></TestableReference>' for name,tid in test_targets)
testaction=f'<TestAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB"><Testables>{testables}</Testables></TestAction>'
schemefile.write_text(schemefile.read_text().replace('<LaunchAction',testaction+'<LaunchAction'))
