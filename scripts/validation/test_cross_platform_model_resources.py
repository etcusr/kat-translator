import hashlib
import importlib.util
from pathlib import Path
import tempfile
import unittest
import zipfile

SPEC = importlib.util.spec_from_file_location("integrity", Path(__file__).with_name("check_cross_platform_model_resources.py"))
integrity = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(integrity)


class CrossPlatformModelResourceTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name)
        self.ios, self.mac, self.apk = root / "iOS.app", root / "Mac.app", root / "android.apk"
        self.ios.mkdir()
        (self.mac / "Contents/Resources").mkdir(parents=True)
        self.contents = {key: key.encode() for key in integrity.FILES}
        self.expected = {key: hashlib.sha256(value).hexdigest() for key, value in self.contents.items()}
        for key, (app_name, _) in integrity.FILES.items():
            (self.ios / app_name).write_bytes(self.contents[key])
            (self.mac / "Contents/Resources" / app_name).write_bytes(self.contents[key])
        self.write_apk()

    def write_apk(self, missing=None, corrupt=None, duplicate=None):
        with zipfile.ZipFile(self.apk, "w") as archive:
            for key, (_, asset_name) in integrity.FILES.items():
                if key == missing:
                    continue
                archive.writestr(asset_name, b"wrong" if key == corrupt else self.contents[key])
                if key == duplicate:
                    archive.writestr(asset_name, self.contents[key])

    def verify(self):
        return integrity.verify(self.ios, self.mac, self.apk, self.expected)

    def test_artifacts_match(self):
        data = self.verify()
        self.assertEqual(set(data), {"ios", "macos", "android"})

    def test_missing_and_changed_bytes(self):
        (self.ios / integrity.FILES["vox_notice"][0]).unlink()
        (self.mac / "Contents/Resources" / integrity.FILES["tiny_vad"][0]).write_bytes(b"wrong")
        self.write_apk(corrupt="gemma_terms")
        with self.assertRaises(ValueError) as failure:
            self.verify()
        for message in ("ios: missing", "macos: hash mismatch", "android: hash mismatch"):
            self.assertIn(message, str(failure.exception))

    def test_duplicate_apk_resource_rejected(self):
        with self.assertWarns(UserWarning):
            self.write_apk(duplicate="vox_license")
        with self.assertRaisesRegex(ValueError, "missing or duplicate"):
            self.verify()


if __name__ == "__main__":
    unittest.main()
