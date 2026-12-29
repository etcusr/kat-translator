"""Run Kat-chat's stop path with synthetic speech and observable model lifetimes."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("swiftc"), "Swift compiler required")
class ChatDrainTests(unittest.TestCase):
    def test_long_backlog_after_live_translation(self):
        ios = ROOT / "apps/ios"
        stream = (ios / "ChatDictationStream.swift").read_text().replace("import OfflineCore", "")
        shortcut = (ios / "ChatShortcut.swift").read_text()
        translator = shortcut[shortcut.index("    @MainActor static func translate("):shortcut.rindex("}")]
        fixture = (ROOT / "scripts/validation/fixtures/ios_chat_drain.swift").read_text()
        segmenter = ROOT / "shared/packages/OfflineCore/Sources/OfflineCore/DictationSegmenter.swift"
        with tempfile.TemporaryDirectory(prefix="kat-chat-drain-") as tmp:
            src, exe = Path(tmp) / "probe.swift", Path(tmp) / "probe"
            src.write_text(fixture.replace("// TRANSLATE", translator) + "\n" + stream)
            build = subprocess.run(["swiftc", "-parse-as-library", "-D", "KAT_CHAT_SHORTCUT",
                                    "-module-cache-path", tmp + "/modules", str(src), str(segmenter),
                                    str(segmenter.with_name("TranslationChunks.swift")), "-o", str(exe)], text=True, capture_output=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            check = subprocess.run([str(exe)], text=True, capture_output=True, timeout=30)
            self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
            self.assertIn("PASS: live prefix and final backlog", check.stdout)
