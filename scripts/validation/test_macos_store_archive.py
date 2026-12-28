"""Exercise the real store script in a disposable checkout with fake build tools."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "archive-macos-appstore.sh"


class ArchiveFailureTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "scripts").mkdir()
        shutil.copy2(SCRIPT, self.root / "scripts" / SCRIPT.name)
        # Project generation is outside this suite's archive-failure contract.
        (self.root / "scripts/generate-macos-project.py").write_text("pass\n")
        (self.root / "apps/macos").mkdir(parents=True)
        # Exercise the real service declaration and let the script add its Store shortcut.
        self.direct_info = self.root / "apps/macos/Info.plist"
        shutil.copy2(SCRIPT.parents[1] / "apps/macos/Info.plist", self.direct_info)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.env = dict(os.environ, PATH=f"{self.bin}:/usr/bin:/bin", KAT_APPLE_TEAM_ID="TEST",
                        KAT_MAC_STORE_VERSION="1.0", KAT_MAC_STORE_BUILD="999")
        self.output = self.root / ".build/macos-appstore/1.0-999"
        self.tool("xcodebuild", '''umask >> "$TEST_LOG"
echo "$*" >> "$TEST_LOG"
if [[ "$*" == *-exportArchive* ]]; then exit 0; fi
while [ "$1" != -archivePath ]; do shift; done
mkdir -p "$2/Products/Applications/Kat translator.app/Contents"
cat "$TEST_INFO" > "$2/Products/Applications/Kat translator.app/Contents/Info.plist"
echo "partial build output"
exit "${TEST_BUILD_STATUS:-65}"
''')
        self.tool("codesign", 'echo codesign >> "$TEST_LOG"; exit 77\n')
        self.env["TEST_LOG"] = str(self.root / "calls.log")
        self.env["TEST_INFO"] = str(self.output / "Info.plist")

    def tool(self, name, body):
        p = self.bin / name
        p.write_text("#!/bin/bash\n" + body)
        p.chmod(0o755)

    def run_script(self):
        return subprocess.run(["/bin/bash", str(self.root / "scripts" / SCRIPT.name)],
                              env=self.env, capture_output=True, text=True)

    def calls(self):
        p = Path(self.env["TEST_LOG"])
        return p.read_text() if p.exists() else ""

    def test_failed_archive_never_verifies_or_exports_partial_app(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 65, result.stderr)
        self.assertNotIn("codesign", self.calls())
        self.assertNotIn("-exportArchive", self.calls())
        self.assertIn("partial build output", (self.output / "archive.log").read_text())

    def test_missing_service_shortcut_stops_before_signing_or_export(self):
        self.env["TEST_BUILD_STATUS"] = "0"
        self.env["TEST_INFO"] = str(self.direct_info)
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Missing Option-1 translation service", result.stderr)
        self.assertNotIn("codesign", self.calls())
        self.assertNotIn("-exportArchive", self.calls())
        for info, expected in [(self.direct_info, None), (self.output / "Info.plist", {"default": "~1"})]:
            services = plistlib.loads(info.read_bytes())["NSServices"]
            service, = [v for v in services if v["NSMessage"] == "translateSelection"]
            self.assertEqual(service.get("NSKeyEquivalent"), expected)

    def test_private_caller_does_not_make_store_signatures_root_only(self):
        result = subprocess.run(["/bin/bash", "-c", 'umask 077; exec /bin/bash "$1"', "test", str(self.root / "scripts" / SCRIPT.name)],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 65, result.stderr)
        self.assertEqual(int(self.calls().splitlines()[0], 8), 0o022)
        self.assertEqual((self.output / "archive.log").stat().st_mode & 0o077, 0)

    def test_existing_output_is_preserved_and_never_reused(self):
        self.output.mkdir(parents=True)
        marker = self.output / "archive.log"
        marker.write_text("previous evidence")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.calls(), "")
        self.assertEqual(marker.read_text(), "previous evidence")

    def test_success_without_filtered_lines_reaches_verification(self):
        self.env["TEST_BUILD_STATUS"] = "0"
        result = self.run_script()
        self.assertEqual(result.returncode, 77, result.stderr)
        self.assertIn("codesign", self.calls())

    def test_log_write_failure_stops_before_verification(self):
        self.env["TEST_BUILD_STATUS"] = "0"
        self.tool("tee", 'cat >/dev/null; exit 74\n')
        result = self.run_script()
        self.assertEqual(result.returncode, 74, result.stderr)
        self.assertNotIn("codesign", self.calls())

    def test_version_and_build_cannot_escape_output_directory(self):
        for key in ["KAT_MAC_STORE_VERSION", "KAT_MAC_STORE_BUILD"]:
            with self.subTest(key=key):
                self.env[key] = "../../outside"
                self.assertNotEqual(self.run_script().returncode, 0)
                self.assertEqual(self.calls(), "")
                self.env[key] = "1.0" if key.endswith("VERSION") else "999"


class MacBundlePermissionsTests(unittest.TestCase):
    def test_readability_check_with_private_signing_artifacts(self):
        check = Path(__file__).with_name("check-macos-bundle.py")
        with tempfile.TemporaryDirectory() as d:
            root = Path(d) / "Example.app"
            contents = root / "Contents"
            sig = contents / "_CodeSignature" / "CodeResources"
            sig.parent.mkdir(parents=True)
            profile = contents / "embedded.provisionprofile"
            binary = contents / "Example"
            for p in (root, contents, sig.parent):
                p.chmod(0o755)
            for p in (sig, profile, binary):
                p.touch()
                p.chmod(0o644)
            for p, mode in [(sig, 0o600), (profile, 0o600), (contents, 0o744), (binary, 0o744), (sig, 0o604)]:
                with self.subTest(path=p):
                    original = p.stat().st_mode & 0o777
                    p.chmod(mode)
                    result = subprocess.run([sys.executable, str(check), str(root)], capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("ITMS-90255", result.stderr)
                    self.assertIn(str(p.relative_to(root)), result.stderr)
                    self.assertEqual(p.stat().st_mode & 0o777, mode)
                    p.chmod(original)


if __name__ == "__main__":
    unittest.main()
