#!/usr/bin/env python3
"""Stage private translation assets. Run before generating the Apple projects."""
from pathlib import Path
import argparse
import hashlib
import os
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT/'Dependencies/build'
PACKS = BUILD/'compact-translation'
VOX = 'VoxNexus-MT-0.6B-Q4_0.gguf'
TINY = 'Kat-OPUS-Tiny-RU-EN.tar.bz2'
PINNED = {
    VOX: '8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97',
    'LICENSE': 'e7dfddce21a6631b28db9f4641e9e57adda3ec77d8f7fad17dc2d7b0b4a36370',
    'GEMMA_TERMS': '8f14717ad1cb6e783cae8dc238640e5e15315ca0cbccba58dd96cc8da5b117a8',
    'NOTICE': '5d65145c1310e96fc41de454f509c698d6b7562f7dae5c7ff3ffa0f6cf553d8a',
    TINY: 'e77457e8d0a34637988b4385443de0c16e3429076678c45d801b17d32d045211',
}


def verify(file, name):
    if file.is_symlink() or not file.is_file():
        raise ValueError(f'Missing regular file {name}')
    sha = hashlib.sha256()
    with file.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            sha.update(chunk)
    if sha.hexdigest() != PINNED[name]:
        raise ValueError(f'Unexpected SHA-256 for {name}')


def prepare(folder, tiny):
    PACKS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=PACKS) as tmp:
        for name in PINNED:
            src = tiny if name == TINY else folder/name
            staged = Path(tmp)/name
            shutil.copyfile(src, staged)
            verify(staged, name)
        for name in PINNED:
            os.replace(Path(tmp)/name, PACKS/name)
    print('Verified both archives and all three legal files')


def bundle(app, sdk):
    if sdk not in ('iphoneos', 'iphonesimulator', 'macosx'):
        raise ValueError(sdk)
    mac = sdk == 'macosx'
    resources = app/'Contents/Resources' if mac else app
    frameworks = app/'Contents/Frameworks' if mac else app/'Frameworks'
    for name in PINNED:
        verify(PACKS/name, name)
    name = 'KatVoxRuntime'
    runtime = BUILD/'voxnexus'/sdk
    shaders = []
    if sdk == 'iphoneos':
        # The private GGML class resolves both libraries from its framework bundle.
        runtime /= 'precompiled'
        shaders = [runtime/'bin'/file for file in ('default.metallib', 'ggml-tensor.metallib')]
    binary = runtime/name
    if not binary.is_file() or any(not f.is_file() or not f.stat().st_size for f in shaders):
        raise RuntimeError(f'Run scripts/build-vox-runtime.sh for {sdk}')
    frameworks.mkdir(parents=True, exist_ok=True)
    if mac:
        destination = frameworks/'libKatVoxRuntime.dylib'
        shutil.copyfile(binary, destination)
        destination.chmod(0o755)
    else:
        destination = frameworks/(name+'.framework')
        destination.mkdir(exist_ok=True)
        shutil.copyfile(binary, destination/name)
        (destination/name).chmod(0o755)
        for shader in shaders:
            shutil.copyfile(shader, destination/shader.name)
        info = dict(CFBundleIdentifier='org.kattranslator.KatVoxRuntime', CFBundleName=name,
                    CFBundleExecutable=name, CFBundleVersion='1', CFBundleShortVersionString='1.0',
                    CFBundlePackageType='FMWK', MinimumOSVersion='18.0',
                    CFBundleSupportedPlatforms=['iPhoneOS' if sdk=='iphoneos' else 'iPhoneSimulator'])
        (destination/'Info.plist').write_bytes(plistlib.dumps(info))
        shutil.copyfile(ROOT/'Dependencies/privacy/ios/TranslationRuntime.xcprivacy', destination/'PrivacyInfo.xcprivacy')
    identity = os.getenv('EXPANDED_CODE_SIGN_IDENTITY')
    if identity or mac:
        subprocess.run(['codesign', '--force', '--sign', identity or '-', '--timestamp=none', str(destination)], check=True)
    for name in ('LICENSE','NOTICE','GEMMA_TERMS'):
        shutil.copyfile(PACKS/name, resources/('VoxNexus-'+name+'.txt'))
    engine = ROOT/'Dependencies/vendor/voxnexus-mt.cpp'
    for source, target in [('LICENSE','VoxNexus-ENGINE.txt'),('licenses/LICENSE-jsonhpp','VoxNexus-JSON.txt')]:
        shutil.copyfile(engine/source, resources/target)
    if mac:
        # Standalone builds have no App Store on-demand resource service.
        for name in (TINY, VOX):
            shutil.copyfile(PACKS/name, resources/name)
    (resources/'KatCompact.plist').write_bytes(plistlib.dumps({'delivery':'bundle' if mac else 'on-demand', 'version':1}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='operation', required=True)
    prep = sub.add_parser('prepare')
    prep.add_argument('folder', type=Path)
    prep.add_argument('tiny', type=Path)
    embed = sub.add_parser('bundle')
    embed.add_argument('app', type=Path)
    embed.add_argument('sdk')
    args = parser.parse_args()
    if args.operation == 'prepare':
        prepare(args.folder, args.tiny)
    else:
        bundle(args.app, args.sdk)
