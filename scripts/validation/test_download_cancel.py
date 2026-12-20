"""Run the production cancellation method with a controlled URLSession double."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]

class DownloadCancelTests(unittest.TestCase):
    def test_paused_download_disposes_system_resume_file(self):
        source = (ROOT / 'shared/apple/Models/ModelDownloader.swift').read_text()
        method = source[source.index('    private func stopPack() async {'):source.index('    func pause() async {')]
        method += source[source.index('    func cancel() async {'):source.index('    func clearInstalledReference()')]
        method += source[source.index('    func removeStorage() async throws {'):source.index('    func remove() async {')]
        fixture = (ROOT / 'scripts/validation/fixtures/download_cancel.swift').read_text().replace('// PRODUCTION_CANCEL', method)
        with tempfile.TemporaryDirectory(prefix='kat-cancel-') as folder:
            swift, binary = Path(folder)/'probe.swift', Path(folder)/'probe'
            swift.write_text(fixture)
            result = subprocess.run(['swiftc', '-module-cache-path', folder+'/modules', '-parse-as-library', str(swift), '-o', str(binary)], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(binary)], text=True, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            for outcome in ('cancel disposes paused transfer',
                            'cache failure still cancels and drains verification',
                            'preserved receipt can be disposed on retry',
                            'active cancellation preserves installed model'):
                self.assertIn('PASS: ' + outcome, result.stdout)
            self.assertIn('PASS: cancel keeps installed assets', result.stdout)
