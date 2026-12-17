"""Exercise the real store script in a disposable checkout with fake build tools."""
import os
from pathlib import Path
import plistlib
import shutil
import stat
import subprocess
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
        self.tool("xcodebuild", '''echo "$*" >> "$TEST_LOG"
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

    def test_private_caller_keeps_output_private_and_allows_readable_store_files(self):
        self.tool("xcodebuild", '''
umask >> "$TEST_LOG"
if [[ "$*" == *-exportArchive* ]]; then
    echo "EXPORT SUCCEEDED"
    exit 0
fi
while [ "$1" != -archivePath ]; do shift; done
mkdir -p "$2/Products/Applications/Kat translator.app/Contents/_CodeSignature"
cat "$TEST_INFO" > "$2/Products/Applications/Kat translator.app/Contents/Info.plist"
touch "$2/Products/Applications/Kat translator.app/Contents/_CodeSignature/CodeResources"
echo "ARCHIVE SUCCEEDED"
''')
        self.tool("codesign", 'echo "app-sandbox security.inherit"')
        result = subprocess.run(["/bin/bash", str(self.root / "scripts" / SCRIPT.name)],
                                env=self.env, capture_output=True, text=True, umask=0o077)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual([int(line, 8) for line in self.calls().splitlines()], [0o022, 0o022])
        self.assertEqual(stat.S_IMODE(self.output.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((self.output / "archive.log").stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(next(self.output.rglob("CodeResources")).stat().st_mode), 0o644)

    def test_private_file_inside_archive_stops_before_export(self):
        self.tool("xcodebuild", '''
echo "$*" >> "$TEST_LOG"
while [ "$1" != -archivePath ]; do shift; done
app="$2/Products/Applications/Kat translator.app"
mkdir -p "$app/Contents/_CodeSignature"
(umask 077 && touch "$app/Contents/_CodeSignature/CodeResources")
echo "ARCHIVE SUCCEEDED"
''')
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("CodeResources", result.stderr)
        self.assertNotIn("-exportArchive", self.calls())

    def test_version_and_build_cannot_escape_output_directory(self):
        for key in ["KAT_MAC_STORE_VERSION", "KAT_MAC_STORE_BUILD"]:
            with self.subTest(key=key):
                self.env[key] = "../../outside"
                self.assertNotEqual(self.run_script().returncode, 0)
                self.assertEqual(self.calls(), "")
                self.env[key] = "1.0" if key.endswith("VERSION") else "999"


if __name__ == "__main__":
    unittest.main()
