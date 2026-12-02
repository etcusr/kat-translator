#!/usr/bin/env python3
"""Prepare the macOS 15 runtime from its independent verified MLX 0.32.2 input.

First prepare compatible_base with scripts/prepare-index-mlx.py. The active
modern runtime is never a source for this profile. Target creation uses fresh
staging and retains the previous complete target for rollback.

Downloads are pinned by URL and SHA-256 constants, including under python -O.
This prepares build inputs, not models or an all-dependencies bootstrap.
"""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import os
import runpy
import shutil
import subprocess
import tarfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PINNED = {
    'mlx-metal': ('mlx_metal-0.32.2-py3-none-macosx_15_0_arm64.whl',
        'https://files.pythonhosted.org/packages/79/ec/34f37376e26d537fadffb99af3a760d6545e37f5e1a30a552baadf237fc5/mlx_metal-0.32.2-py3-none-macosx_15_0_arm64.whl',
        '55a369250d220b2cf10213a87a2ac1b1a420608c5b35b1df4e7147ac8e32f121'),
    'mlx': ('mlx-0.32.2-cp311-cp311-macosx_15_0_arm64.whl',
        'https://files.pythonhosted.org/packages/c4/77/a1f7b2ca95b5c5106eb00268a950e351deb3348cd5b5433861619d3b0de0/mlx-0.32.2-cp311-cp311-macosx_15_0_arm64.whl',
        'e507dc67d268cf78254e17756f25057198fe74791508fcbd1e6d967673a8d374'),
    'python': ('cpython-3.11.17+20261009-aarch64-apple-darwin-install_only_stripped.tar.gz',
        'https://github.com/astral-sh/python-build-standalone/releases/download/20261009/cpython-3.11.17%2B20261009-aarch64-apple-darwin-install_only_stripped.tar.gz',
        'f58d38af4680fbf9f89c329e732b7cca1bd06ff7a93884798b27d541bee138f6'),
    'xz': ('xz-5.8.4.tar.gz',
        'https://github.com/tukaani-project/xz/releases/download/v5.8.4/xz-5.8.4.tar.gz',
        '0014c7886930454fe8bd4228665b51af55eeae560ea135c9c4cd33f55b2591d9'),
}


def helpers(root=ROOT):
    return runpy.run_path(str(Path(root) / 'scripts/prepare-index-mlx.py'))


def fetch(key, lab, support):
    name, url, expected = PINNED[key]
    path = Path(lab) / name
    if not path.exists():
        partial = path.with_name(path.name + '.part')
        urllib.request.urlretrieve(url, partial)
        actual = support['digest'](partial)
        if actual != expected:
            raise RuntimeError(name + ': SHA-256 mismatch; partial retained for diagnosis')
        partial.replace(path)
    if support['digest'](path) != expected:
        raise RuntimeError(name + ': cached SHA-256 does not match the repository pin')
    return path


def extract_wheel(archive, target):
    with zipfile.ZipFile(archive) as wheel:
        for row in wheel.infolist():
            path = PurePosixPath(row.filename)
            if path.is_absolute() or '..' in path.parts or '\\' in row.filename:
                raise RuntimeError('Unsafe wheel entry: ' + row.filename)
            if (row.external_attr >> 16) & 0o170000 == 0o120000:
                raise RuntimeError('Symlink in pinned wheel: ' + row.filename)
        wheel.extractall(target)


def prepare_index_runtime(core_archive, metal_archive, root=ROOT):
    root = Path(root)
    support = helpers(root)
    lock, profiles = support['lock_profiles'](root)
    profile = profiles['macos15']
    source_parent = root / profiles['compatible_base']['directory']
    source = source_parent / 'IndexPython'
    base = support['validate_prepared'](source_parent, 'compatible_base', root)
    for name, archive in [('mlx', core_archive), ('mlx-metal', metal_archive)]:
        if support['digest'](archive) != profile['wheel_sha256'][name]:
            raise RuntimeError('Compatible ' + name + ' wheel differs from its pinned profile')
    target = root / profile['directory']
    stage = support['new_stage'](target)
    try:
        runtime = stage / 'IndexPython'
        shutil.copytree(source, runtime, symlinks=False)
        # Both wheels replace the complete shared mlx tree and all old distribution
        # metadata. The native extensions remain from the independently verified v21 base.
        for old in list(runtime.iterdir()):
            if old.name == 'mlx' or (old.name.endswith('.dist-info') and
                    old.name.startswith(('mlx-', 'mlx_metal-'))):
                if old.is_dir():
                    shutil.rmtree(old)
                else:
                    old.unlink()
        extract_wheel(core_archive, runtime)
        extract_wheel(metal_archive, runtime)
        workers = {}
        for name in ('index_mlx.py', 'index_glossary.py'):
            path = root / 'shared/native/IndexMLX' / name
            shutil.copy2(path, runtime / name)
            workers[name] = support['digest'](path)
        identity = support['runtime_identity'](runtime, profile, lock['preserved_metallibs'])
        files = support['inventory'](runtime)
        support['require_inventory'](support['inventory'](source), base['files'])
        support['write_manifest'](stage, 'macos15', files, identity, base['inventory_sha256'],
                                  wheel_sha256=profile['wheel_sha256'], worker_sha256=workers,
                                  source_profile='compatible_base', model_assets_copied=False,
                                  bootstrap_from_empty_dependencies=False)
        support['validate_prepared'](stage, 'macos15', root)
        backup = support['publish_stage'](stage, target)
        return {'profile': 'macos15', 'target': str(target),
                'inventory_sha256': support['inventory_digest'](files),
                'rollback': str(backup) if backup is not None else None,
                'source_profile': 'compatible_base', 'mlx_version': '0.32.2',
                'additional_model_download_bytes': 0}
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def prepare_python_and_lzma(lab, support, root=ROOT):
    root, lab = Path(root), Path(lab)
    python_archive = fetch('python', lab, support)
    xz = fetch('xz', lab, support)
    python_target = root / 'Dependencies/build/macos15/StandalonePython'
    if not (python_target / 'python/lib/libpython3.11.dylib').exists():
        python_target.mkdir(parents=True, exist_ok=True)
        with tarfile.open(python_archive) as archive:
            archive.extractall(python_target, filter='data')
    source = lab / 'xz-5.8.4'
    if not source.exists():
        with tarfile.open(xz) as archive:
            archive.extractall(lab, filter='data')
    output = root / 'Dependencies/build/macos15'
    output.mkdir(parents=True, exist_ok=True)
    library = source / 'src/liblzma/.libs/liblzma.5.dylib'
    if not library.is_file():
        env = dict(os.environ, MACOSX_DEPLOYMENT_TARGET='15.0',
                   CFLAGS='-O2 -mmacosx-version-min=15.0',
                   LDFLAGS='-mmacosx-version-min=15.0')
        with (lab / 'xz-build.log').open('w') as log:
            subprocess.run([str(source / 'configure'), '--disable-static', '--enable-shared',
                '--disable-xz', '--disable-xzdec', '--disable-lzmadec', '--disable-lzmainfo',
                '--disable-scripts', '--disable-doc'], cwd=source, env=env,
                stdout=log, stderr=log, check=True)
            subprocess.run(['make', '-j', str(min(4, os.cpu_count() or 4))], cwd=source,
                           env=env, stdout=log, stderr=log, check=True)
    shutil.copy2(library, output / 'liblzma.5.dylib')
    provenance = {'mlxVersion': '0.32.2', 'wheel': PINNED['mlx-metal'][0],
        'wheelURL': PINNED['mlx-metal'][1], 'wheelSHA256': PINNED['mlx-metal'][2],
        'xzVersion': '5.8.4', 'xzURL': PINNED['xz'][1], 'xzSHA256': PINNED['xz'][2],
        'deploymentTarget': '15.0', 'modelPackage': 'assets/catalogs/index-mlx-package.json',
        'additionalModelDownloadBytes': 0, 'mlxCoreWheel': PINNED['mlx'][0],
        'mlxCoreSHA256': PINNED['mlx'][2], 'pythonVersion': '3.11.17',
        'pythonArchive': PINNED['python'][0], 'pythonURL': PINNED['python'][1],
        'pythonSHA256': PINNED['python'][2], 'indexSourceProfile': 'compatible_base'}
    (output / 'runtime-provenance.json').write_text(json.dumps(provenance, indent=2) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check-only', action='store_true')
    args = parser.parse_args()
    support = helpers()
    lock, profiles = support['lock_profiles']()
    # Reject a missing/mixed baseline before touching targets or downloading anything.
    support['validate_prepared'](ROOT / profiles['compatible_base']['directory'], 'compatible_base')
    if args.check_only:
        result = support['validate_prepared'](ROOT / profiles['macos15']['directory'], 'macos15')
        print(json.dumps({'profile': 'macos15', 'verified': True,
                          'inventory_sha256': result['inventory_sha256']}, indent=2))
        return
    lab = ROOT / '.build/macos15-release'
    lab.mkdir(parents=True, exist_ok=True)
    core_archive = fetch('mlx', lab, support)
    metal_archive = fetch('mlx-metal', lab, support)
    prepare_python_and_lzma(lab, support)
    print(json.dumps(prepare_index_runtime(core_archive, metal_archive), indent=2))


if __name__ == '__main__':
    main()
