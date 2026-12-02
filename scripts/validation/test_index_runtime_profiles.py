#!/usr/bin/env python3
"""Exercise frozen profile promotion and compatible isolation without importing ML."""
from pathlib import Path
import json
import hashlib
import runpy
import shutil
import tempfile
import unittest
from unittest import mock
import zipfile

ROOT = Path(__file__).resolve().parents[2]
PREPARE_SOURCE = ROOT / 'scripts/prepare-index-mlx.py'
COMPAT_SOURCE = ROOT / 'scripts/prepare-macos15-runtime.py'


class IndexRuntimeProfiles(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='kat-runtime-profiles-')
        self.root = Path(self.temporary.name)
        (self.root / 'scripts').mkdir()
        shutil.copy2(PREPARE_SOURCE, self.root / 'scripts/prepare-index-mlx.py')
        shutil.copy2(COMPAT_SOURCE, self.root / 'scripts/prepare-macos15-runtime.py')
        self.api = runpy.run_path(str(self.root / 'scripts/prepare-index-mlx.py'))
        self.compat = runpy.run_path(str(self.root / 'scripts/prepare-macos15-runtime.py'))
        self.base = self.make_runtime('base', '0.32.2', self.api['ABI_MARKERS'][0])
        self.candidate = self.make_runtime('candidate', '0.32.5', self.api['ABI_MARKERS'][1])
        self.base_files = self.api['inventory'](self.base)
        self.candidate_files = self.api['inventory'](self.candidate)
        shaders = [{'path': 'omlx/custom_kernels/' + name + '/test.metallib',
                    'bytes': len(b'pinned shader'), 'sha256': self.api['digest'](
                        self.base / 'omlx/custom_kernels' / name / 'test.metallib')}
                   for name in self.api['KERNELS']]
        self.lock = {'preserved_metallibs': shaders, 'runtime_profiles': {
            'compatible_base': dict(directory='Dependencies/build/index-mlx-base-0.32.2',
                immutable=True, mlx_version='0.32.2', mlx_metal_version='0.32.2',
                nanobind_abi=self.api['ABI_MARKERS'][0],
                frozen_inventory_sha256=self.api['inventory_digest'](self.base_files)),
            'modern': dict(directory='Dependencies/build/index-mlx', mlx_version='0.32.5',
                mlx_metal_version='0.32.5', nanobind_abi=self.api['ABI_MARKERS'][1],
                frozen_inventory_sha256=self.api['inventory_digest'](self.candidate_files)),
            'macos15': dict(directory='Dependencies/build/index-mlx-macos15',
                mlx_version='0.32.2', mlx_metal_version='0.32.2',
                nanobind_abi=self.api['ABI_MARKERS'][0], wheel_sha256={},
                current_worker_overlays=['index_mlx.py', 'index_glossary.py'])}}
        self.write_lock()
        self.base_manifest = self.root / 'base-manifest.json'
        self.candidate_manifest = self.root / 'candidate-manifest.json'
        self.base_manifest.write_text(json.dumps(self.base_files))
        self.candidate_manifest.write_text(json.dumps(self.candidate_files))
        workers = self.root / 'shared/native/IndexMLX'
        workers.mkdir(parents=True)
        (workers / 'index_mlx.py').write_text('# current shipping worker\n')
        (workers / 'index_glossary.py').write_text('# current glossary worker\n')

    def tearDown(self):
        self.temporary.cleanup()

    def make_runtime(self, name, version, abi):
        path = self.root / 'inputs' / name / 'IndexPython'
        entries = {
            'mlx/core.cpython-311-darwin.so': ('core ' + abi).encode(),
            'mlx/lib/libmlx.dylib': b'frozen libmlx',
            'mlx-' + version + '.dist-info/METADATA': ('Name: mlx\nVersion: ' + version + '\n').encode(),
            'mlx_metal-' + version + '.dist-info/METADATA': ('Name: mlx-metal\nVersion: ' + version + '\n').encode(),
            'index_mlx.py': b'# historical frozen worker\n',
            'support.txt': b'unchanged dependency'}
        for kernel in self.api['KERNELS']:
            parent = 'omlx/custom_kernels/' + kernel + '/'
            entries[parent + '_ext.cpython-311-darwin.so'] = ('extension ' + abi).encode()
            entries[parent + 'libomlx_' + kernel + '_kernel_ops.dylib'] = b'kernel library'
            entries[parent + 'test.metallib'] = b'pinned shader'
        for relative, data in entries.items():
            file = path / relative
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)
        return path

    def write_lock(self):
        directory = self.root / 'Dependencies'
        directory.mkdir(exist_ok=True)
        (directory / 'index-mlx.lock.json').write_text(json.dumps(self.lock))

    def promote(self, profile='modern', snapshot_output=None):
        return self.api['prepare'](
            self.candidate if profile == 'modern' else self.base,
            self.candidate_manifest if profile == 'modern' else self.base_manifest,
            profile, self.root, snapshot_output=snapshot_output)

    def repin_candidate(self):
        self.candidate_files = self.api['inventory'](self.candidate)
        self.candidate_manifest.write_text(json.dumps(self.candidate_files))
        self.lock['runtime_profiles']['modern']['frozen_inventory_sha256'] = self.api['inventory_digest'](self.candidate_files)
        self.write_lock()

    def test_modern_promotion_is_whole_tree_and_keeps_rollback(self):
        target = self.root / self.lock['runtime_profiles']['modern']['directory']
        (target / 'IndexPython').mkdir(parents=True)
        (target / 'IndexPython/stale.txt').write_text('old runtime')
        result = self.promote()
        self.assertFalse((target / 'IndexPython/stale.txt').exists())
        self.assertEqual((Path(result['rollback']) / 'IndexPython/stale.txt').read_text(), 'old runtime')
        self.assertEqual(self.api['inventory'](target / 'IndexPython'), self.candidate_files)
        self.assertEqual(self.api['inventory'](self.candidate), self.candidate_files)
        self.api['validate_prepared'](target, 'modern', self.root)

    def test_modified_source_is_rejected_before_destination_changes(self):
        target = self.root / self.lock['runtime_profiles']['modern']['directory']
        target.mkdir(parents=True)
        (target / 'keep').write_text('previous')
        (self.candidate / 'support.txt').write_text('changed')
        with self.assertRaisesRegex(RuntimeError, 'inventory differs'):
            self.promote()
        self.assertEqual((target / 'keep').read_text(), 'previous')
        self.assertFalse(list(target.parent.glob('*.previous-*')))

    def test_manifest_must_be_pinned_not_generated_from_modified_source(self):
        (self.candidate / 'support.txt').write_text('changed')
        self.candidate_manifest.write_text(json.dumps(self.api['inventory'](self.candidate)))
        with self.assertRaisesRegex(RuntimeError, 'repository-pinned'):
            self.promote()

    def test_mixed_native_abi_is_rejected_even_with_matching_inventory(self):
        relative = 'omlx/custom_kernels/decode_fast/_ext.cpython-311-darwin.so'
        shutil.copy2(self.base / relative, self.candidate / relative)
        self.repin_candidate()
        with self.assertRaisesRegex(RuntimeError, 'Native ABI mismatch'):
            self.promote()

    def test_duplicate_old_mlx_distribution_is_rejected(self):
        old = self.candidate / 'mlx-0.32.2.dist-info'
        old.mkdir()
        (old / 'METADATA').write_text('Name: mlx\nVersion: 0.32.2\n')
        self.repin_candidate()
        with self.assertRaisesRegex(RuntimeError, 'exactly one mlx distribution'):
            self.promote()

    def test_shader_change_is_rejected_even_with_matching_inventory(self):
        (self.candidate / 'omlx/custom_kernels/decode_fast/test.metallib').write_bytes(b'other shader')
        self.repin_candidate()
        with self.assertRaisesRegex(RuntimeError, 'Pinned shader artifact differs'):
            self.promote()

    def test_immutable_base_and_snapshot_are_repeatable_but_never_overlaid(self):
        result = self.promote('compatible_base')
        self.assertIsNone(result['rollback'])
        self.assertEqual(self.promote('compatible_base')['action'], 'already-prepared')
        snapshot = self.root / '.build/research/baseline'
        self.promote('compatible_base', snapshot_output=snapshot)
        self.assertEqual(self.api['inventory'](snapshot / 'IndexPython'), self.base_files)
        (snapshot / 'IndexPython/support.txt').write_text('corrupt')
        with self.assertRaisesRegex(RuntimeError, 'inventory differs'):
            self.promote('compatible_base', snapshot_output=snapshot)
        self.assertEqual((snapshot / 'IndexPython/support.txt').read_text(), 'corrupt')

    def test_copy_failure_preserves_existing_destination(self):
        target = self.root / self.lock['runtime_profiles']['modern']['directory']
        target.mkdir(parents=True)
        (target / 'keep').write_text('previous')
        original = shutil.copytree
        def corrupt(source, destination, *args, **kwargs):
            result = original(source, destination, *args, **kwargs)
            (Path(destination) / 'support.txt').write_text('copy corruption')
            return result
        with mock.patch.object(shutil, 'copytree', side_effect=corrupt):
            with self.assertRaisesRegex(RuntimeError, 'inventory differs'):
                self.promote()
        self.assertEqual((target / 'keep').read_text(), 'previous')

    def test_publish_failure_restores_previous_destination(self):
        target = self.root / 'target'
        stage = self.root / 'stage'
        target.mkdir(); stage.mkdir()
        (target / 'old').write_text('old')
        original = Path.rename
        def fail_stage(path, destination):
            if path == stage:
                raise OSError('simulated publish failure')
            return original(path, destination)
        with mock.patch.object(Path, 'rename', fail_stage):
            with self.assertRaisesRegex(OSError, 'publish failure'):
                self.api['publish_stage'](stage, target)
        self.assertEqual((target / 'old').read_text(), 'old')
        self.assertTrue(stage.is_dir())

    def test_profile_confusion_and_source_overlap_are_rejected(self):
        self.promote()
        target = self.root / self.lock['runtime_profiles']['modern']['directory']
        with self.assertRaisesRegex(RuntimeError, 'profile missing or mismatched'):
            self.api['validate_prepared'](target, 'compatible_base', self.root)
        with self.assertRaisesRegex(RuntimeError, 'must not overlap'):
            self.api['prepare'](target / 'IndexPython', self.candidate_manifest, 'modern', self.root)

    def make_wheels(self):
        marker = self.api['ABI_MARKERS'][0]
        contents = {
            'mlx': {
                'mlx/core.cpython-311-darwin.so': ('mac15 core ' + marker).encode(),
                'mlx-0.32.2.dist-info/METADATA': b'Name: mlx\nVersion: 0.32.2\n'},
            'mlx-metal': {
                'mlx/lib/libmlx.dylib': b'mac15 metal',
                'mlx_metal-0.32.2.dist-info/METADATA': b'Name: mlx-metal\nVersion: 0.32.2\n'}}
        paths = {}
        for name, files in contents.items():
            path = self.root / (name + '.whl')
            with zipfile.ZipFile(path, 'w') as archive:
                for relative, data in files.items():
                    archive.writestr(relative, data)
            paths[name] = path
        self.lock['runtime_profiles']['macos15']['wheel_sha256'] = {
            name: self.api['digest'](path) for name, path in paths.items()}
        expected = {name: dict(row) for name, row in self.base_files.items()
                    if not (name.startswith('mlx/') or name.startswith('mlx-') or name.startswith('mlx_metal-'))}
        for files in contents.values():
            for name, data in files.items():
                expected[name] = {'bytes': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
        for name in ('index_mlx.py', 'index_glossary.py'):
            expected.pop(name, None)
        self.lock['runtime_profiles']['macos15']['derived_dependency_inventory_sha256'] = self.api['inventory_digest'](expected)
        self.write_lock()
        return paths['mlx'], paths['mlx-metal']

    def test_compatible_rebuild_uses_independent_base_after_modern_upgrade(self):
        self.promote('compatible_base')
        self.promote('modern')
        core, metal = self.make_wheels()
        target = self.root / self.lock['runtime_profiles']['macos15']['directory']
        (target / 'IndexPython/mlx-0.32.5.dist-info').mkdir(parents=True)
        (target / 'IndexPython/mlx-0.32.5.dist-info/METADATA').write_text('stale')
        result = self.compat['prepare_index_runtime'](core, metal, self.root)
        record = self.api['validate_prepared'](target, 'macos15', self.root)
        self.assertEqual(record['source_inventory_sha256'], self.api['inventory_digest'](self.base_files))
        self.assertFalse((target / 'IndexPython/mlx-0.32.5.dist-info').exists())
        self.assertEqual(self.api['distribution_version'](target / 'IndexPython', 'mlx'), '0.32.2')
        relative = 'omlx/custom_kernels/decode_fast/_ext.cpython-311-darwin.so'
        self.assertEqual((target / 'IndexPython' / relative).read_bytes(), (self.base / relative).read_bytes())
        self.assertTrue(Path(result['rollback']).is_dir())
        self.api['validate_prepared'](self.root / self.lock['runtime_profiles']['modern']['directory'], 'modern', self.root)

    def test_compatible_rejects_bad_wheel_without_replacing_target(self):
        self.promote('compatible_base')
        core, metal = self.make_wheels()
        core.write_bytes(core.read_bytes() + b'changed')
        target = self.root / self.lock['runtime_profiles']['macos15']['directory']
        target.mkdir(parents=True)
        (target / 'keep').write_text('previous')
        with self.assertRaisesRegex(RuntimeError, 'wheel differs'):
            self.compat['prepare_index_runtime'](core, metal, self.root)
        self.assertEqual((target / 'keep').read_text(), 'previous')

    def forge_compatible_file(self, relative):
        self.promote('compatible_base')
        core, metal = self.make_wheels()
        self.compat['prepare_index_runtime'](core, metal, self.root)
        target = self.root / self.lock['runtime_profiles']['macos15']['directory']
        path = target / 'IndexPython' / relative
        path.write_bytes(b'forged replacement')
        manifest = target / 'runtime-files.json'
        record = json.loads(manifest.read_text())
        record['files'][relative] = {'bytes': path.stat().st_size, 'sha256': self.api['digest'](path)}
        record['inventory_sha256'] = self.api['inventory_digest'](record['files'])
        if relative in record['worker_sha256']:
            record['worker_sha256'][relative] = self.api['digest'](path)
        manifest.write_text(json.dumps(record))
        return target

    def test_compatible_rejects_forged_derived_manifest(self):
        target = self.forge_compatible_file('omlx/custom_kernels/decode_fast/libomlx_decode_fast_kernel_ops.dylib')
        with self.assertRaisesRegex(RuntimeError, 'independently pinned derived inventory'):
            self.api['validate_prepared'](target, 'macos15', self.root)

    def test_compatible_rejects_forged_current_worker(self):
        target = self.forge_compatible_file('index_mlx.py')
        with self.assertRaisesRegex(RuntimeError, 'worker differs from current shipping source'):
            self.api['validate_prepared'](target, 'macos15', self.root)

    def test_unsafe_manifest_and_wheel_paths_are_rejected(self):
        bad = self.root / 'bad.json'
        bad.write_text(json.dumps({'../escape': {'bytes': 0, 'sha256': '0' * 64}}))
        with self.assertRaisesRegex(RuntimeError, 'Unsafe runtime manifest'):
            self.api['manifest_files'](bad)
        wheel = self.root / 'bad.whl'
        with zipfile.ZipFile(wheel, 'w') as archive:
            archive.writestr('../escape', b'bad')
        with self.assertRaisesRegex(RuntimeError, 'Unsafe wheel entry'):
            self.compat['extract_wheel'](wheel, self.root / 'extract')

    def test_snapshot_destination_must_be_research_and_symlinks_are_rejected(self):
        with self.assertRaisesRegex(RuntimeError, 'snapshots must be'):
            self.promote('compatible_base', snapshot_output=self.root / 'elsewhere')
        (self.candidate / 'escape').symlink_to(self.base / 'support.txt')
        with self.assertRaisesRegex(RuntimeError, 'must not contain symlinks'):
            self.promote()


if __name__ == '__main__':
    unittest.main()
