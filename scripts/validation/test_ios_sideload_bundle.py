import plistlib
from pathlib import Path
import tempfile
import unittest

from check_ios_sideload_bundle import check, REQUIRED


class BundleParityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.old = Path(self.temp.name) / "old.app"
        self.new = Path(self.temp.name) / "new.app"
        for path in (self.old, self.new):
            path.mkdir()
            (path / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "app.example"}))
            for resource in REQUIRED:
                (path / resource).write_bytes(resource.encode())
            (path / "Frameworks").mkdir()
            (path / "Frameworks" / "Example.framework").mkdir()

    def test_exact_profile_passes(self):
        self.assertEqual(check(self.old, self.new), [])

    def test_missing_optional_runtime_and_odr_fail(self):
        (self.new / REQUIRED[0]).unlink()
        (self.new / "AssetPackManifestTemplate.plist").touch()
        errors = check(self.old, self.new)
        self.assertTrue(any("Candidate lacks required resource" in e for e in errors))
        self.assertTrue(any("ODR manifest" in e for e in errors))

    def test_changed_bytes_and_missing_framework_fail(self):
        (self.new / REQUIRED[1]).write_bytes(b"X" * len(REQUIRED[1]))
        (self.new / "Frameworks" / "Example.framework").rmdir()
        errors = check(self.old, self.new)
        self.assertTrue(any("Required resource differs" in e for e in errors))
        self.assertTrue(any("Missing prior bundle resource" in e for e in errors))


if __name__ == "__main__":
    unittest.main()
