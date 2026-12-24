#!/usr/bin/env python3
"""Bundle and relocate all non-system runtime dependencies; destination needs no Python/Homebrew."""
from pathlib import Path
import subprocess, shutil, sys, os, runpy
root=Path(__file__).resolve().parent.parent
store_sandbox=os.environ.get('ENABLE_APP_SANDBOX') == 'YES'
profile_name=os.environ.get('KAT_MAC_PROFILE','modern')
mac_profile=runpy.run_path(str(root/'scripts/mac-build-profile.py'))['profile'](profile_name, store=store_sandbox)
public_native_value=os.environ.get('KAT_MAC_PUBLIC_NATIVE_ROOT')
public_native=Path(public_native_value).resolve() if public_native_value else None
if public_native and (store_sandbox or profile_name!='modern' or root/'.build' not in public_native.parents
                      or 'KAT_DIRECT_UPDATES' not in os.environ.get('SWIFT_ACTIVE_COMPILATION_CONDITIONS','').split()):
 raise RuntimeError('Remapped native inputs are for isolated public modern Direct builds only')

# Fail before changing a build product when a frozen runtime is missing, stale, or mixed.
index_checks=runpy.run_path(str(root/'scripts/prepare-index-mlx.py'))
try:
 index_checks['validate_prepared'](root/'Dependencies/build'/mac_profile['runtime'], profile_name, root)
except (RuntimeError, OSError, ValueError, KeyError) as error:
 raise RuntimeError('Prepare the verified '+profile_name+' Index runtime before bundling: '+str(error)) from error
contents=Path(sys.argv[1]); fw=contents/'Frameworks';res=contents/'Resources'
fw.mkdir(parents=True,exist_ok=True);res.mkdir(parents=True,exist_ok=True)
# Mac App Store build (sandboxed): ship no TLS/crypto libraries. Downloads use URLSession,
# The Index worker loads local files only (index_mlx.py stubs ssl for import-time use).
STORE_OMIT_DYNLOAD=('_ssl','_hashlib')
STORE_OMIT_INDEX=('hf_xet',)
def copyfile(a,b):
 if b.exists(): b.chmod(b.stat().st_mode | 0o200)
 shutil.copy2(a,b)
def copytree(a,b):
 b.mkdir(parents=True,exist_ok=True)
 # Do not copy protected provenance xattrs onto an already signed build product.
 excludes=['__pycache__','*.pyc','site-packages','test','tests','idlelib','tkinter','ensurepip','config-*-darwin']
  # --delete: files removed upstream must not keep shipping from an earlier incremental build.
 subprocess.run(['rsync','-aL','--delete','--chmod=u+w',*[arg for item in excludes for arg in ('--exclude',item)],str(a)+'/',str(b)+'/'],check=True)
py=root/mac_profile['python']
py_library=py/'lib/libpython3.11.dylib'
if not py_library.is_file():
 raise RuntimeError('Prepare Python: python3 scripts/'+('prepare-macos-store-python.py' if store_sandbox else 'prepare-macos15-runtime.py'))
# Drop libraries/extensions retained by an earlier (host or standalone) build; inputs are copied again below.
if (res/'python').exists(): shutil.rmtree(res/'python')
for previous in fw.glob('*.dylib'): previous.unlink()
copytree(py/'lib/python3.11',res/'python/lib/python3.11')
for extension in (res/'python/lib/python3.11/lib-dynload').glob('_tkinter*.so'):
 extension.unlink()  # GUI toolkit is unused; do not carry its optional dependencies.
# Build configuration archives contain host framework links, never needed by the frontend.
for config in (res/'python/lib/python3.11').glob('config-*-darwin'):
 if config.is_dir(): shutil.rmtree(config)
if store_sandbox:
 for extension in (res/'python/lib/python3.11/lib-dynload').glob('*.so'):
  if extension.name.split('.')[0] in STORE_OMIT_DYNLOAD: extension.unlink()
 for stale in ('libssl.3.dylib','libcrypto.3.dylib'):
  if (fw/stale).exists(): (fw/stale).unlink()
copytree(root/'Dependencies/build/wayu/WayuPython',res/'WayuPython')
shutil.copy2(root/'shared/native/Wayu/wayu_frontend.py',res/'WayuPython/wayu_frontend.py')
index_source=root/'Dependencies/build'/mac_profile['runtime']/'IndexPython'
if not index_source.is_dir(): raise RuntimeError('Prepare verified Index runtime inputs: see docs/macos/README.md#verified-index-runtime-inputs')
copytree(index_source,res/'IndexPython')
if store_sandbox:
 # SwiftPM resource bundles carry no executable but arrive development-signed; export does
 # not re-sign inside Resources (ITMS-90284). The app signature seals them as resources.
 for resource_bundle in res.glob('*.bundle'):
  info=resource_bundle/'Contents/Info.plist'
  if info.exists() and b'CFBundleExecutable' not in info.read_bytes() and (resource_bundle/'Contents/_CodeSignature').exists():
   shutil.rmtree(resource_bundle/'Contents/_CodeSignature')
 for omitted in res.glob('IndexPython/*'):
  if omitted.name.split('-')[0] in STORE_OMIT_INDEX: shutil.rmtree(omitted)
shutil.copy2(root/'shared/native/IndexMLX/index_mlx.py',res/'IndexPython/index_mlx.py')
shutil.copy2(root/'shared/native/IndexMLX/index_glossary.py',res/'IndexPython/index_glossary.py')
# Prepared separately; builds never install packages or fetch model/runtime code.
import hashlib, json
glossary = root/'Dependencies/build/mac-glossary'
if not (glossary/'files.json').is_file(): raise RuntimeError('Run python3 scripts/prepare-mac-glossary.py')
for row in json.loads((glossary/'files.json').read_text()):
 relative = Path(row['path'])
 if relative.is_absolute() or '..' in relative.parts: raise RuntimeError('Unsafe glossary path')
 source = glossary/'libraries'/relative
 if hashlib.sha256(source.read_bytes()).hexdigest() != row['sha256']: raise RuntimeError('Glossary dependency changed: '+str(relative))
 target = res/'IndexPython'/relative
 target.parent.mkdir(parents=True,exist_ok=True)
 copyfile(source,target)

omni_root=(public_native/'OmniVoiceRuntime.xcframework' if public_native else root/'Dependencies/build/omnivoice/OmniVoiceRuntime.xcframework')
translation_root=public_native if public_native else root/'Dependencies/build/macos'
subprocess.run(['rsync','-a',str(omni_root/'macos-arm64/OmniVoiceRuntime.framework')+'/',str(fw/'OmniVoiceRuntime.framework')+'/'],check=True)
inputs=[(translation_root/'libTranslationRuntime.dylib','libTranslationRuntime.dylib'),(root/'Dependencies/build/speech-macos/sherpa-onnx.xcframework/macos-arm64_x86_64/libsherpa-onnx-c-api.dylib','libsherpa-onnx-c-api.dylib'),(root/'.build/wayu-env/lib/python3.11/site-packages/onnxruntime/capi/libonnxruntime.1.30.0.dylib','libonnxruntime.dylib'),(py_library,'libpython3.11.dylib')]
queue=[];known={}
for src,name in inputs:
 copyfile(src,fw/name);queue.append((src,fw/name));known[str(src.resolve())]=name
# Python extensions need their original absolute dependencies rewritten too.
queue += [(py/'lib/python3.11/lib-dynload'/p.name,p) for p in (res/'python/lib/python3.11/lib-dynload').glob('*.so')]
for source in index_source.rglob('*'):
 if store_sandbox and source.relative_to(index_source).parts[0].split('-')[0] in STORE_OMIT_INDEX: continue
 if source.is_file() and source.suffix in {'.so','.dylib'}:
  queue.append((source,res/'IndexPython'/source.relative_to(index_source)))
queue += [(fw/'OmniVoiceRuntime.framework/OmniVoiceRuntime',fw/'OmniVoiceRuntime.framework/OmniVoiceRuntime')]
seen=set()
while queue:
 src,dst=queue.pop(0)
 if str(dst) in seen: continue
 seen.add(str(dst));os.chmod(dst,0o755)
 subprocess.run(['codesign','--remove-signature',str(dst)],capture_output=True)
 # Native MLX wheels/kernels must resolve only from this app, not the lab or Homebrew.
 commands=subprocess.check_output(['otool','-l',str(dst)],text=True)
 if len(subprocess.check_output(['lipo','-archs',str(dst)],text=True).split()) > 1:
  thin=str(dst)+'.arm64'; subprocess.run(['lipo',str(dst),'-thin','arm64','-output',thin],check=True); os.replace(thin,dst)
 import re
 for rpath in re.findall(r'cmd LC_RPATH\n.*?\n\s*path (.*?) \(offset',commands):
  if rpath.startswith('/') and not rpath.startswith(('/System/','/usr/lib/')):
   subprocess.run(['install_name_tool','-delete_rpath',rpath,str(dst)],check=True)
 deps=subprocess.check_output(['otool','-L',str(src)],text=True).splitlines()[1:]
 install_ids=subprocess.check_output(['otool','-D',str(src)],text=True).splitlines()[1:]
 if dst.suffix=='.dylib': subprocess.run(['install_name_tool','-id','@rpath/'+dst.name,str(dst)],check=True)
 for line in deps:
  dep=line.strip().split(' (')[0]
  if dep in install_ids: continue
  if not dep.startswith('/') or dep.startswith(('/System/','/usr/lib/')): continue
  resolved=str(Path(dep).resolve())
  # Preserve the liblzma ABI while avoiding the host library's macOS27 floor.
  dependency_source=Path(dep)
  if mac_profile['suffix'] and dependency_source.name.startswith('liblzma.'):
   dependency_source=root/'Dependencies/build/macos15/liblzma.5.dylib'
   if not dependency_source.is_file():raise RuntimeError('Prepare macOS15 liblzma first')
  if resolved==str(src.resolve()): continue
  if resolved in known: name=known[resolved]
  else:
   name=Path(dep).name
   if name in known.values(): raise RuntimeError('Duplicate runtime name '+name)
   known[resolved]=name;copyfile(dependency_source,fw/name);queue.append((dependency_source,fw/name))
  subprocess.run(['install_name_tool','-change',dep,'@rpath/'+name,str(dst)],check=True)
 # Original ONNX install name is versioned; consumers and library use stable bundle name.
 if dst.name=='libonnxruntime.dylib': subprocess.run(['install_name_tool','-id','@rpath/libonnxruntime.dylib',str(dst)],check=True)
 subprocess.run(['codesign','--force','--sign',os.environ.get('EXPANDED_CODE_SIGN_IDENTITY') or '-',str(dst)],check=True,capture_output=True)
subprocess.run(['codesign','--force','--sign',os.environ.get('EXPANDED_CODE_SIGN_IDENTITY') or '-',str(fw/'OmniVoiceRuntime.framework')],check=True,capture_output=True)

# Precompile the embedded Python trees with checked-hash invalidation.
compile_env=dict(os.environ, PYTHONHOME=str(py), PYTHONNOUSERSITE='1')
compile_prefix=['-s',str(res),'-p','/KatResources'] if public_native else []
compiled=subprocess.run([str(py/'bin/python3.11'),'-S','-m','compileall','-q','-j0','--invalidation-mode','checked-hash',
  *compile_prefix,
  str(res/'python/lib/python3.11'),str(res/'IndexPython'),str(res/'WayuPython')],
  env=compile_env,capture_output=True,text=True)
# Third-party trees contain a few intentionally invalid test/template files; report, do not fail.
if compiled.returncode: print('compileall: some files were skipped\n'+compiled.stdout[-2000:]+compiled.stderr[-2000:])

if (root/'Dependencies/build/compact-translation/NOTICE').is_file():
 compact_env=dict(os.environ)
 if public_native: compact_env['KAT_VOX_RUNTIME_ROOT']=str(public_native/'vox')
 subprocess.run([sys.executable, str(root/'scripts/compact-translation.py'), 'bundle', str(contents.parent), 'macosx'], check=True, env=compact_env)

# Declare repackaged SDKs after all runtime copies, before the app is signed.
subprocess.run([sys.executable, str(root/"scripts/install-sdk-privacy-manifests.py"),
                "--platform", "macos", "--app", str(contents.parent)], check=True)
