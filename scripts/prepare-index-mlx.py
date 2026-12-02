#!/usr/bin/env python3
"""Prepare one verified frozen Mac Index runtime without resolving dependencies.

Examples (all inputs already prepared and independently verified):
  python3 scripts/prepare-index-mlx.py --profile compatible_base \
    --source Dependencies/build/index-mlx/IndexPython \
    --source-manifest .build/translation-experiments-2026-12-01/candidate/baseline-files.before.json \
    --snapshot-output .build/translation-experiments-2026-12-01/baseline
  python3 scripts/prepare-index-mlx.py --profile compatible_base \
    --source .build/translation-experiments-2026-12-01/baseline/IndexPython \
    --source-manifest .build/translation-experiments-2026-12-01/baseline/runtime-files.json
  python3 scripts/prepare-index-mlx.py --profile modern \
    --source .build/translation-experiments-2026-12-01/candidate/IndexPython \
    --source-manifest .build/translation-experiments-2026-12-01/candidate/candidate-files.json

A frozen source is a required build input. This does not bootstrap all Python
dependencies on an empty machine, download weights, or import an ML runtime.
Staging is fresh, old destinations are retained for rollback, and historical
lab environments are never copied implicitly.
"""
from pathlib import Path, PurePosixPath
import argparse
import email.parser
import hashlib
import json
import os
import shutil
import sys
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
ABI_MARKERS = ('v21_system_libcpp_abi1', 'nanobind_system_libcpp_abi1_a1_v22')
KERNELS = ('qwen35_prefill', 'decode_fast')


def digest(path):
    value = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            value.update(block)
    return value.hexdigest()


def inventory(directory):
    directory = Path(directory)
    if not directory.is_dir() or directory.is_symlink():
        raise RuntimeError('Expected a real runtime directory: ' + str(directory))
    files = {}
    for path in sorted(directory.rglob('*')):
        if path.is_symlink():
            raise RuntimeError('Frozen runtime must not contain symlinks: ' + str(path))
        if path.is_file():
            files[path.relative_to(directory).as_posix()] = {
                'bytes': path.stat().st_size, 'sha256': digest(path)}
        elif not path.is_dir():
            raise RuntimeError('Unsupported runtime file: ' + str(path))
    if not files:
        raise RuntimeError('Empty runtime: ' + str(directory))
    return files


def inventory_digest(files):
    encoded = json.dumps(files, sort_keys=True, separators=(',', ':'), ensure_ascii=True)
    return hashlib.sha256(encoded.encode('utf-8')).hexdigest()


def manifest_files(path):
    document = json.loads(Path(path).read_text())
    if isinstance(document, dict) and 'files' in document:
        files = document['files']
    elif isinstance(document, list):
        files = {}
        for row in document:
            name = row['path']
            if name in files:
                raise RuntimeError('Duplicate manifest path: ' + name)
            files[name] = {'bytes': row['bytes'], 'sha256': row['sha256']}
    else:
        files = document
    if not isinstance(files, dict) or not files:
        raise RuntimeError('Invalid/empty runtime manifest')
    for name, row in files.items():
        parsed = PurePosixPath(name)
        if not name or parsed.is_absolute() or '..' in parsed.parts or str(parsed) != name or '\\' in name:
            raise RuntimeError('Unsafe runtime manifest path: ' + repr(name))
        if not isinstance(row, dict) or set(row) != {'bytes', 'sha256'}:
            raise RuntimeError('Invalid runtime manifest entry: ' + name)
        if type(row['bytes']) is not int or row['bytes'] < 0:
            raise RuntimeError('Invalid manifest byte count: ' + name)
        if not isinstance(row['sha256'], str) or len(row['sha256']) != 64 or any(x not in '0123456789abcdef' for x in row['sha256']):
            raise RuntimeError('Invalid manifest digest: ' + name)
    return files


def require_inventory(actual, expected):
    if actual != expected:
        changed = sorted(name for name in actual.keys() | expected.keys()
                         if actual.get(name) != expected.get(name))
        raise RuntimeError('Runtime inventory differs in %d files: %s' %
                           (len(changed), ', '.join(changed[:8])))


def lock_profiles(root=ROOT):
    lock = json.loads((Path(root) / 'Dependencies/index-mlx.lock.json').read_text())
    return lock, lock['runtime_profiles']


def distribution_version(runtime, name):
    normalized = name.replace('-', '_')
    directories = list(Path(runtime).glob(normalized + '-*.dist-info'))
    if len(directories) != 1:
        raise RuntimeError('Expected exactly one %s distribution, found %d' % (name, len(directories)))
    metadata = email.parser.Parser().parsestr((directories[0] / 'METADATA').read_text())
    if (metadata.get('Name') or '').replace('-', '_').lower() != normalized.lower():
        raise RuntimeError('Distribution name mismatch: ' + str(directories[0]))
    return metadata.get('Version')


def runtime_identity(runtime, profile, shaders):
    runtime = Path(runtime)
    for name, key in [('mlx', 'mlx_version'), ('mlx-metal', 'mlx_metal_version')]:
        actual = distribution_version(runtime, name)
        if actual != profile[key]:
            raise RuntimeError('%s version %s does not match profile %s' % (name, actual, profile[key]))
    marker = profile['nanobind_abi']
    if marker not in ABI_MARKERS:
        raise RuntimeError('Unsupported pinned nanobind ABI: ' + marker)
    patterns = ['mlx/core*.so'] + ['omlx/custom_kernels/' + name + '/_ext*.so' for name in KERNELS]
    for pattern in patterns:
        matches = list(runtime.glob(pattern))
        if len(matches) != 1:
            raise RuntimeError('Expected exactly one native extension for ' + pattern)
        binary = matches[0].read_bytes()
        if marker.encode() not in binary or any(other.encode() in binary for other in ABI_MARKERS if other != marker):
            raise RuntimeError('Native ABI mismatch: ' + str(matches[0]))
    required = ['mlx/lib/libmlx.dylib'] + [
        'omlx/custom_kernels/%s/libomlx_%s_kernel_ops.dylib' % (name, name) for name in KERNELS]
    for name in required:
        if not (runtime / name).is_file():
            raise RuntimeError('Required native library missing: ' + name)
    for row in shaders:
        path = runtime / row['path']
        if not path.is_file() or path.stat().st_size != row['bytes'] or digest(path) != row['sha256']:
            raise RuntimeError('Pinned shader artifact differs: ' + row['path'])
    return {'mlx_version': profile['mlx_version'], 'mlx_metal_version': profile['mlx_metal_version'],
            'nanobind_abi': marker, 'native_kernels': list(KERNELS),
            'validation': 'static version/ABI markers and full frozen artifact hashes; no ML import'}


def verified_source(source, source_manifest, profile, shaders):
    expected = manifest_files(source_manifest)
    expected_digest = profile.get('frozen_inventory_sha256')
    if not expected_digest or inventory_digest(expected) != expected_digest:
        raise RuntimeError('Source manifest is not the repository-pinned frozen profile')
    actual = inventory(source)
    require_inventory(actual, expected)
    identity = runtime_identity(source, profile, shaders)
    return actual, identity


def write_manifest(parent, profile_name, files, identity, source_digest, **extra):
    record = {'schema_version': 1, 'profile': profile_name, 'created_unix': time.time(),
              'source_inventory_sha256': source_digest, 'inventory_sha256': inventory_digest(files),
              'runtime_identity': identity, 'files': files}
    record.update(extra)
    (Path(parent) / 'runtime-files.json').write_text(
        json.dumps(record, ensure_ascii=False, indent=2, sort_keys=True) + '\n')
    return record


def validate_prepared(parent, profile_name, root=ROOT):
    parent = Path(parent)
    lock, profiles = lock_profiles(root)
    if profile_name not in profiles:
        raise RuntimeError('Unknown runtime profile: ' + profile_name)
    profile = profiles[profile_name]
    path = parent / 'runtime-files.json'
    record = json.loads(path.read_text())
    if not isinstance(record, dict) or record.get('schema_version') != 1 or record.get('profile') != profile_name:
        raise RuntimeError('Runtime provenance/profile missing or mismatched: ' + str(path))
    expected = manifest_files(path)
    if inventory_digest(expected) != record.get('inventory_sha256'):
        raise RuntimeError('Runtime manifest digest differs: ' + str(path))
    if profile.get('frozen_inventory_sha256'):
        if inventory_digest(expected) != profile['frozen_inventory_sha256']:
            raise RuntimeError('Prepared runtime differs from pinned frozen profile')
    elif profile_name == 'macos15':
        base = profiles['compatible_base']['frozen_inventory_sha256']
        if record.get('source_inventory_sha256') != base:
            raise RuntimeError('Compatible runtime was not prepared from its independent B0 input')
        if record.get('wheel_sha256') != profile['wheel_sha256']:
            raise RuntimeError('Compatible runtime wheel provenance differs from profile')
        # Source/wheel claims in a self-written manifest are not evidence of the
        # resulting bytes. This independently pinned digest was derived from the
        # immutable B0 inventory plus exact verified wheel member payloads.
        workers = ('index_mlx.py', 'index_glossary.py')
        if profile.get('current_worker_overlays') != list(workers):
            raise RuntimeError('Unexpected compatible worker overlay policy')
        dependency_files = {name: row for name, row in expected.items() if name not in workers}
        if inventory_digest(dependency_files) != profile.get('derived_dependency_inventory_sha256'):
            raise RuntimeError('Compatible dependencies differ from the independently pinned derived inventory')
        worker_hashes = {}
        for name in workers:
            current = Path(root) / 'shared/native/IndexMLX' / name
            row = {'bytes': current.stat().st_size, 'sha256': digest(current)}
            if expected.get(name) != row:
                raise RuntimeError('Compatible worker differs from current shipping source: ' + name)
            worker_hashes[name] = row['sha256']
        if record.get('worker_sha256') != worker_hashes:
            raise RuntimeError('Compatible worker provenance differs from current shipping source')
    else:
        raise RuntimeError('Profile has no frozen or derived provenance rule')
    actual = inventory(parent / 'IndexPython')
    require_inventory(actual, expected)
    runtime_identity(parent / 'IndexPython', profile, lock['preserved_metallibs'])
    return record


def new_stage(target):
    target = Path(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    return Path(tempfile.mkdtemp(prefix='.' + target.name + '.stage-', dir=str(target.parent)))


def publish_stage(stage, target, immutable=False):
    stage, target = Path(stage), Path(target)
    if target.is_symlink():
        raise RuntimeError('Refusing to replace a symlink destination: ' + str(target))
    backup = None
    if target.exists():
        if immutable:
            raise RuntimeError('Immutable runtime destination already exists: ' + str(target))
        backup = target.with_name(target.name + '.previous-' +
                                  time.strftime('%Y%m%d-%H%M%S', time.gmtime()) + '-' + uuid.uuid4().hex[:8])
        target.rename(backup)
    try:
        stage.rename(target)
    except BaseException:
        if backup is not None and not target.exists():
            backup.rename(target)
        raise
    return backup


def prepare(source, source_manifest, profile_name, root=ROOT, snapshot_output=None, check_only=False):
    root, source = Path(root).resolve(), Path(source).resolve()
    lock, profiles = lock_profiles(root)
    if profile_name not in ('modern', 'compatible_base'):
        raise RuntimeError('Only modern and compatible_base accept a frozen source')
    profile = profiles[profile_name]
    target = Path(snapshot_output).resolve() if snapshot_output is not None else root / profile['directory']
    if snapshot_output is not None:
        if not target.is_relative_to(root / '.build') or target == root / '.build':
            raise RuntimeError('Research snapshots must be a new directory below the repository .build')
    if target == source or target.is_relative_to(source) or source.is_relative_to(target):
        raise RuntimeError('Source and destination must not overlap')
    files, identity = verified_source(source, source_manifest, profile, lock['preserved_metallibs'])
    result = {'profile': profile_name, 'target': str(target), 'files': len(files),
              'inventory_sha256': inventory_digest(files), 'verified': True}
    if check_only:
        return dict(result, action='check-only')
    if target.exists() and (profile.get('immutable') or snapshot_output is not None):
        validate_prepared(target, profile_name, root)
        return dict(result, action='already-prepared')
    stage = new_stage(target)
    try:
        shutil.copytree(source, stage / 'IndexPython', symlinks=False)
        require_inventory(inventory(stage / 'IndexPython'), files)
        require_inventory(inventory(source), files)
        write_manifest(stage, profile_name, files, identity, inventory_digest(files),
                       source=str(source.relative_to(root)) if source.is_relative_to(root) else str(source),
                       model_assets_copied=False, bootstrap_from_empty_dependencies=False)
        validate_prepared(stage, profile_name, root)
        backup = publish_stage(stage, target, immutable=bool(profile.get('immutable') or snapshot_output is not None))
        return dict(result, action='prepared', rollback=str(backup) if backup is not None else None)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--profile', choices=['modern', 'compatible_base'], required=True)
    parser.add_argument('--source', required=True, type=Path)
    parser.add_argument('--source-manifest', required=True, type=Path)
    parser.add_argument('--snapshot-output', type=Path)
    parser.add_argument('--check-only', action='store_true')
    args = parser.parse_args()
    try:
        result = prepare(args.source, args.source_manifest, args.profile,
                         snapshot_output=args.snapshot_output, check_only=args.check_only)
    except (RuntimeError, OSError, ValueError, KeyError) as exc:
        parser.exit(1, 'Index runtime preparation failed: ' + str(exc) + '\n')
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
