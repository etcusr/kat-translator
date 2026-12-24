#!/usr/bin/env python3
"""Offline privacy gate and checked-hash Python bytecode path tests."""
from pathlib import Path
import importlib.util
import marshal
import runpy
import subprocess
import sys
import tempfile
import unittest

CHECK = runpy.run_path(str(Path(__file__).with_name('check-macos-public-bundle.py')))['check']

class PublicBundleTests(unittest.TestCase):
    def test_gate_chunks_and_symlinks(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)/'Fixture.app'; root.mkdir()
            marker='/Users/fixture-build'
            for name, data in [('clean',b'/KatBuild/source/file.cpp'), ('leak',b'A'*(1024*1024-2)+marker.encode()+b'/file.cpp')]:
                (root/name).write_bytes(data)
            (root/'link').symlink_to(marker+'/file.cpp')
            self.assertEqual(set(CHECK(root,[marker])), {'leak','link'})

    def test_compileall_remaps_without_source_change(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)/'Resources'; package=root/'pkg'
            package.mkdir(parents=True)
            source=package/'test_fixture.py'
            original=b'def value():\n    return 42\n'
            source.write_bytes(original)
            subprocess.run([sys.executable,'-S','-m','compileall','-q','--invalidation-mode','checked-hash',
                            '-s',str(root),'-p','/KatResources',str(package)], check=True)
            data=Path(importlib.util.cache_from_source(str(source))).read_bytes()
            code=marshal.loads(data[16:])
            self.assertEqual(code.co_filename,'/KatResources/pkg/test_fixture.py')
            self.assertEqual(code.co_consts[0].co_filename,code.co_filename)
            self.assertEqual(source.read_bytes(),original)
            namespace={}
            exec(code,namespace)
            self.assertEqual(namespace['value'](),42)
            self.assertEqual(CHECK(root,[str(root)]),[])

if __name__=='__main__': unittest.main()
