#!/usr/bin/env python3
"""Explicit local-only Psy2 build and staging. No downloads or changes to signing."""
from pathlib import Path
import argparse,hashlib,json,os,plistlib,shutil,subprocess
ROOT=Path(__file__).resolve().parents[1]
PIN=ROOT/'Dependencies/patches/psy2-experimental'
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
    return h.hexdigest()
def run(a,**kw):
    subprocess.run([str(x) for x in a],check=True,**kw)
def output(a):
    return subprocess.check_output([str(x) for x in a],text=True).strip()
def require(condition,message):
    if not condition:raise ValueError(message)
def copy_verified(src,dst,name):
    manifest=json.loads((PIN/name).read_text())
    for row in manifest['files']:
        rel=Path(row['path'])
        require(not rel.is_absolute() and '..' not in rel.parts,'Unsafe source path: '+str(rel))
        p=src/rel
        require(p.is_file() and not p.is_symlink() and p.stat().st_size==row['bytes'] and sha(p)==row['sha256'],'Pinned source mismatch: '+str(rel))
        d=dst/rel;d.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(p,d)
    print('Verified',name,len(manifest['files']),'files',flush=True)
def build(a):
    if a.output.exists():raise ValueError('Output directory must not exist')
    a.output.mkdir(parents=True);root=a.output.resolve()
    source=root/'source'
    copy_verified(a.engine,source,'engine-manifest.json')
    copy_verified(a.ggml,source/'engines/parakeet/ggml','ggml-build-manifest.json')
    run(['patch','-p1','-i',PIN/'runtime.patch'],cwd=source)
    ios=a.platform=='ios'
    sdk='iphoneos' if ios else 'macosx'
    triple='arm64-apple-ios18.0' if ios else 'arm64-apple-macos15.0'
    sysroot=output(['xcrun','--sdk',sdk,'--show-sdk-path'])
    b=root/'build';e=source/'engines/parakeet'
    flags=[
        '-DCMAKE_BUILD_TYPE=Release','-DCMAKE_OSX_ARCHITECTURES=arm64',
        '-DCMAKE_OSX_SYSROOT='+sysroot,'-DCMAKE_OSX_DEPLOYMENT_TARGET='+('18.0' if ios else '15.0'),
        '-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY','-DCMAKE_POSITION_INDEPENDENT_CODE=ON','-DBUILD_SHARED_LIBS=OFF',
        '-DPARAKEET_BUILD_LIBRARY=ON','-DPARAKEET_BUILD_EXECUTABLES=OFF','-DPARAKEET_BUILD_TESTS=OFF','-DPARAKEET_BUILD_EXAMPLES=OFF',
        '-DPARAKEET_INSTALL=OFF','-DPARAKEET_CCACHE=OFF','-DPARAKEET_COREML=ON','-DPARAKEET_COREML_GENERATE=OFF',
        '-DPARAKEET_OPENMP=OFF','-DPARAKEET_USE_SYSTEM_GGML=OFF','-DGGML_NATIVE=OFF','-DGGML_METAL=ON',
        '-DGGML_METAL_EMBED_LIBRARY=ON','-DGGML_BACKEND_DL=OFF','-DGGML_CCACHE=OFF','-DGGML_OPENMP=OFF',
        '-DGGML_BUILD_TESTS=OFF','-DGGML_BUILD_EXAMPLES=OFF']
    if ios:flags+=['-DCMAKE_SYSTEM_NAME=iOS']
    run([a.cmake,'-S',e,'-B',b,'-G','Unix Makefiles',*flags])
    run([a.cmake,'--build',b,'--target','qvac-parakeet','--parallel',str(a.jobs)])
    link(root,a.platform)

def link(root,platform):
    ios=platform=='ios'
    sdk='iphoneos' if ios else 'macosx'
    triple='arm64-apple-ios18.0' if ios else 'arm64-apple-macos15.0'
    sysroot=output(['xcrun','--sdk',sdk,'--show-sdk-path'])
    b=root/'build';e=root/'source/engines/parakeet'
    exports=['_kat_psy2_'+n for n in ('abi_version','load','begin','run','cancel','free')]
    exp=root/'exports.txt';exp.write_text('\n'.join(exports)+'\n')
    if ios:
        f=root/'KatPsy2Experimental.framework';f.mkdir();bin=f/'KatPsy2Experimental'
        (f/'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable=bin.name,CFBundleIdentifier='org.kattranslator.psy2.experimental',CFBundleName=bin.name,CFBundlePackageType='FMWK',CFBundleShortVersionString='2.0',CFBundleVersion='2',MinimumOSVersion='18.0',CFBundleSupportedPlatforms=['iPhoneOS'])))
        install='@rpath/KatPsy2Experimental.framework/KatPsy2Experimental'
    else:
        bin=root/'libKatPsy2Experimental.dylib';install='@rpath/'+bin.name
    libs=[b/'libqvac-parakeet.a',b/'ggml/src/libqvac-speech-ggml.a',b/'ggml/src/ggml-metal/libqvac-speech-ggml-metal.a',b/'ggml/src/libqvac-speech-ggml-cpu.a',b/'ggml/src/libqvac-speech-ggml-base.a']
    # Apple's iOS ggml configuration disables BLAS, unlike the Mac build.
    cache=(b/'CMakeCache.txt').read_text()
    if 'GGML_BLAS:BOOL=ON' in cache:
        libs.insert(3,b/'ggml/src/ggml-blas/libqvac-speech-ggml-blas.a')
    require(all(p.is_file() for p in libs),'Missing static library')
    run(['xcrun','--sdk',sdk,'clang++','-O3','-std=c++17','-target',triple,'-isysroot',sysroot,'-dynamiclib',PIN/'KatPsy2.cpp','-I'+str(e/'include'),*libs,*[v for f in ('Accelerate','Metal','MetalKit','CoreML','Foundation','Security') for v in ('-framework',f)],'-Wl,-exported_symbols_list,'+str(exp),'-Wl,-install_name,'+install,'-o',bin])
    actual=output(['nm','-gU','-j',bin]).splitlines()
    require(sorted(actual)==sorted(exports),'Unexpected native exports')
    info=output(['xcrun','vtool','-show-build',bin])
    record=dict(schema=2,platform=platform,source_manifest_sha256=sha(PIN/'engine-manifest.json'),ggml_manifest_sha256=sha(PIN/'ggml-build-manifest.json'),patch_sha256=sha(PIN/'runtime.patch'),bridge_sha256=sha(PIN/'KatPsy2.cpp'),binary=str(bin.relative_to(root)),sha256=sha(bin),bytes=bin.stat().st_size,exports=sorted(actual),build=info)
    (root/'receipt.json').write_text(json.dumps(record,indent=2)+'\n')
    print('PSY2_BUILD_COMPLETE',platform,record['bytes'],record['sha256'],flush=True)
def stage(a):
    """Stage ONLY into a separate unsigned local test app, never installed Kat."""
    root=a.runtime.resolve();record=json.loads((root/'receipt.json').read_text())
    require(record['schema']==2 and record['platform'] in ('ios','mac'),'Invalid runtime receipt')
    for key,name in [('source_manifest_sha256','engine-manifest.json'),('ggml_manifest_sha256','ggml-build-manifest.json'),('patch_sha256','runtime.patch'),('bridge_sha256','KatPsy2.cpp')]:
        require(record[key]==sha(PIN/name),'Pinned runtime source mismatch: '+name)
    ios=record['platform']=='ios'
    expected='KatPsy2Experimental.framework/KatPsy2Experimental' if ios else 'libKatPsy2Experimental.dylib'
    require(record['binary']==expected,'Unexpected binary path')
    bin=root/expected
    require(bin.is_file() and not bin.is_symlink() and sha(bin)==record['sha256'] and bin.stat().st_size==record['bytes'],'Runtime binary mismatch')
    exports=sorted('_kat_psy2_'+x for x in ('abi_version','load','begin','run','cancel','free'))
    require(record['exports']==exports and sorted(output(['nm','-gU','-j',bin]).splitlines())==exports,'Unexpected runtime exports')
    require(output(['xcrun','vtool','-show-build',bin])==record['build'],'Mach-O platform mismatch')
    src=a.app.resolve()
    require(src.suffix=='.app' and (src/'Info.plist' if ios else src/'Contents/Info.plist').is_file(),'Invalid input app')
    dst=a.output.resolve()
    require(dst.suffix=='.app' and not dst.exists() and dst!=src and dst.is_relative_to(ROOT/'.build'),'Output must be a new local .build app')
    # Stage a separate clone and an explicit gate marker. Caller owns signing.
    run(['/bin/cp','-cR',src,dst])
    fw=dst/('Frameworks' if ios else 'Contents/Frameworks');fw.mkdir(exist_ok=True)
    target=fw/(bin.parent.name if ios else bin.name)
    if target.exists():raise ValueError('Unexpected pre-existing Psy2 runtime')
    if ios:shutil.copytree(bin.parent,target)
    else:shutil.copyfile(bin,target)
    resources=dst if ios else dst/'Contents/Resources'
    resources.mkdir(exist_ok=True)
    (resources/'Psy2Experimental.json').write_text(json.dumps(dict(schema=2,abi=2,platform=record['platform'],runtimeSHA256=record['sha256']),indent=2))
    notice = """TranscribePsy2 0.6B — local experimental recognizer
QVAC / Tether: https://huggingface.co/qvac/TranscribePsy2-0.6B-ggufs
Pinned GGUF revision 73eabe20227ab95d3bc4610331e62758df8614a0.
The model card identifies Apache-2.0; the launch article also describes
research/education use. Distribution terms remain subject to release review.
Split15: local Q8-derived FP16 Core ML partitions and stripped decoder;
modified by Kat. No model weights are bundled with this application.
QVAC Fabric Speech and ggml: exact source revisions in the build receipts.
Kat modifications: explicit split route, prepared cancellation, narrow C ABI.
"""
    for f in ('qvac-LICENSE','ggml-LICENSE'):
        notice += "\n"+f+"\n"+(PIN/f).read_text()
    (resources/'Psy2ExperimentalNotices.txt').write_text(notice)
    print('PSY2_STAGED_UNSIGNED',dst,flush=True)
def main():
    p=argparse.ArgumentParser(description=__doc__);sub=p.add_subparsers(dest='command',required=True)
    b=sub.add_parser('build');b.add_argument('--platform',choices=['ios','mac'],required=True)
    for k in ('engine','ggml','output','cmake'):b.add_argument('--'+k,type=Path,required=True)
    b.add_argument('--jobs',type=int,default=4)
    s=sub.add_parser('stage');s.add_argument('--runtime',type=Path,required=True);s.add_argument('--app',type=Path,required=True);s.add_argument('--output',type=Path,required=True)
    a=p.parse_args()
    if a.command=='build':build(a)
    else:stage(a)
if __name__=='__main__':main()
