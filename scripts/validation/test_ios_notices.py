"""License assembly must preserve text and reject altered source notices."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'assemble-ios-notices.py'


class IOSNoticesTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('ios_notices', SCRIPT)
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / 'LICENSE').write_text('Own license\n')
        data = 'Copyright © Example\r\nRedistribution allowed.\r\n'.encode()
        (self.root / 'dependency.txt').write_bytes(data)
        (self.root / 'manifest.json').write_text(json.dumps([
            {'file': 'dependency.txt', 'sha256': hashlib.sha256(data).hexdigest()}
        ]))
        self.pocket = self.root / 'docs/licensing/2026-12-11/pocket-2m-attribution.txt'
        self.pocket.parent.mkdir(parents=True)
        self.pocket.write_bytes((SCRIPT.parents[1] / 'docs/licensing/2026-12-11/pocket-2m-attribution.txt').read_bytes())
        self.fluid = self.root / 'docs/licensing/2026-12-24/fluid-audio-0188-attribution.txt'
        self.fluid.parent.mkdir(parents=True)
        self.fluid.write_bytes((SCRIPT.parents[1] / 'docs/licensing/2026-12-24/fluid-audio-0188-attribution.txt').read_bytes())
        self.cmu = self.root / 'shared/packages/OfflineCore/Sources/OfflineCore/Resources/EnglishPronunciation-NOTICE.txt'
        self.cmu.parent.mkdir(parents=True)
        self.cmu.write_bytes((SCRIPT.parents[1] / 'shared/packages/OfflineCore/Sources/OfflineCore/Resources/EnglishPronunciation-NOTICE.txt').read_bytes())
        self.module.ROOT = self.module.SOURCE = self.root

    def test_crlf_source_survives_text_readback(self):
        result = self.module.assemble()
        out = self.root / 'combined.txt'
        out.write_text(result)
        self.assertEqual(out.read_text(), result)
        self.assertIn('Copyright © Example\nRedistribution allowed.', result)
        self.assertIn('Own license', result)

    def test_modified_license_is_rejected(self):
        (self.root / 'dependency.txt').write_text('Different license')
        with self.assertRaisesRegex(ValueError, 'checksum mismatch'):
            self.module.assemble()

    def test_modified_pocket_attribution_is_rejected(self):
        self.pocket.write_text('Different attribution')
        with self.assertRaisesRegex(ValueError, 'Pocket attribution checksum mismatch'):
            self.module.assemble()

    def test_modified_cmu_notice_is_rejected(self):
        self.cmu.write_text('Different attribution')
        with self.assertRaisesRegex(ValueError, 'CMU pronunciation notice checksum mismatch'):
            self.module.assemble()

    def test_modified_fluid_attribution_is_rejected(self):
        self.fluid.write_text('Different attribution')
        with self.assertRaisesRegex(ValueError, 'FluidAudio attribution checksum mismatch'):
            self.module.assemble()

    def test_missing_license_is_rejected(self):
        (self.root / 'dependency.txt').unlink()
        with self.assertRaises(FileNotFoundError):
            self.module.assemble()


if __name__ == '__main__':
    unittest.main()
