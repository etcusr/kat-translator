"""Check the tracked Mac app target and a fresh isolated generation."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

ROOT = Path(__file__).resolve().parents[3]
PROJECT = Path("KatTranslatorMac.xcodeproj/project.pbxproj")


def app_sources(project):
    objects = json.loads(subprocess.check_output(
        ["plutil", "-convert", "json", "-o", "-", str(project)]
    ))["objects"]
    target, = (obj for obj in objects.values()
               if obj["isa"] == "PBXNativeTarget" and obj["name"] == "KatTranslatorMac")
    return {
        objects[objects[file]["fileRef"]]["path"]
        for phase in target["buildPhases"]
        if objects[phase]["isa"] == "PBXSourcesBuildPhase"
        for file in objects[phase]["files"]
    }


class MacProjectSources(unittest.TestCase):
    def test_tracked_and_generated_app_sources(self):
        tracked = app_sources(ROOT / "apps/macos" / PROJECT)
        self.assertIn("apps/macos/MacIntegration.swift", tracked)
        self.assertIn("shared/apple/Translation/ChatPlanPanel.swift", tracked)
        self.assertFalse([p for p in tracked if p.startswith("apps/ios/")])
        # Generate into a disposable root so the developer's signing config
        # and any existing build products stay untouched.
        with TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("apps", "shared", "assets", "Dependencies"):
                (root / name).symlink_to(ROOT / name, target_is_directory=True)
            (root / "scripts").mkdir()
            for script in ("generate-macos-project.py", "generate-project.py", "generate-model-catalog.py",
                           "mac-build-profile.py", "mac-signing.py"):
                shutil.copy(ROOT / "scripts" / script, root / "scripts")
            out = root / ".build/check"
            env = {k: v for k, v in os.environ.items() if not k.startswith("KAT_")}
            env.update(KAT_MAC_SIGNING_IDENTITY="-", KAT_MAC_PROJECT_DIR=str(out))
            subprocess.run([sys.executable, str(root / "scripts/generate-macos-project.py")],
                           cwd=root, env=env, check=True)
            self.assertEqual(tracked, app_sources(out / PROJECT))


if __name__ == "__main__":
    unittest.main()
