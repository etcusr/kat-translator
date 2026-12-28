"""Exercise ordinary, acceptance and legacy project generation without changing the checkout."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
RIGHT = "com.apple.developer.translation-app"


@unittest.skipUnless(sys.platform == "darwin", "Needs Apple's plutil for Xcode projects")
class TranslationProviderProject(unittest.TestCase):
    def generate(self, *, legacy=False, acceptance=False, chat=False):
        build = ROOT / ".build"
        build.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=build) as temp:
            path = Path(temp)
            env = dict(os.environ, KAT_IOS_PROJECT_DIR=temp)
            for key in ("KAT_SYSTEM_TRANSLATION", "KAT_IOS_HOST_INFO_PLIST", "OT_APPLE_ASR_BUILD", "KAT_SIGNED_SHORTCUTS_DIR", "KAT_CHAT_SHORTCUT"):
                env.pop(key, None)
            versions = plistlib.loads((ROOT / "apps/ios/Info.plist").read_bytes())
            if chat:
                env["KAT_CHAT_SHORTCUT"] = "1"
            if legacy:
                env["KAT_SYSTEM_TRANSLATION"] = "0"
            if acceptance:
                versions.update(CFBundleShortVersionString="4.3.2", CFBundleVersion="567")
                plist = path / "Acceptance.plist"
                plist.write_bytes(plistlib.dumps(versions))
                env["KAT_IOS_HOST_INFO_PLIST"] = str(plist.relative_to(ROOT))
            subprocess.run([sys.executable, "scripts/generate-project.py"], env=env, cwd=ROOT,
                           check=True, stdout=subprocess.DEVNULL)
            project = path / "OfflineTranslator.xcodeproj/project.pbxproj"
            data = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", project]))
            objects = data["objects"]
            targets = {objects[k]["name"]: objects[k] for k in objects[data["rootObject"]]["targets"]}

            def settings(name):
                configs = objects[targets[name]["buildConfigurationList"]]["buildConfigurations"]
                return [objects[k]["buildSettings"] for k in configs]

            # Signed templates ship even without a development override. A widget
            # or extension should never acquire a second copy.
            for name, target in targets.items():
                resources = [
                    objects[objects[file]["fileRef"]]["path"]
                    for phase in target["buildPhases"]
                    if objects[phase]["isa"] == "PBXResourcesBuildPhase"
                    for file in objects[phase]["files"]
                ]
                shortcuts = sorted(Path(p).name for p in resources if p.endswith(".shortcut"))
                expected = ["Kat-preview.shortcut", "Kat-screen.shortcut", "Kat-voice.shortcut"]
                if chat and (ROOT / 'assets/shortcuts/ios/Kat-chat.shortcut').is_file():
                    expected.insert(0, "Kat-chat.shortcut")
                if chat and (ROOT / 'assets/shortcuts/ios/Kat-RU.shortcut').is_file():
                    expected.insert(0, "Kat-RU.shortcut")
                self.assertEqual(shortcuts, expected if name == "OfflineTranslator" else [])
            host = targets["OfflineTranslator"]
            for config in settings("OfflineTranslator"):
                def read_file(key):
                    file = config[key].replace("$(KAT_REPO_ROOT)/", "")
                    return plistlib.loads((ROOT / file).read_bytes())
                expected_info = dict(versions)
                if chat:
                    expected_info["UIBackgroundModes"] = [*versions["UIBackgroundModes"], "audio"]
                self.assertEqual(read_file("INFOPLIST_FILE"), expected_info)
                self.assertEqual(read_file("CODE_SIGN_ENTITLEMENTS").get(RIGHT, False), not legacy)
            provider = "KatTranslationProvider"
            self.assertEqual(provider in targets, not legacy)
            for name, target in targets.items():
                sources = [
                    objects[objects[file]["fileRef"]]["path"]
                    for phase in target["buildPhases"]
                    if objects[phase]["isa"] == "PBXSourcesBuildPhase"
                    for file in objects[phase]["files"]
                    if "fileRef" in objects[file]
                ]
                for filename in ["ChatKeyboardDetector.swift", "ChatShortcut.swift", "ChatFixture.swift", "RussianDictation.swift", "ChatRecording.swift", "ChatDictationStream.swift"]:
                    self.assertEqual(any(Path(path).name == filename for path in sources),
                                     chat and name == "OfflineTranslator")
                for config in settings(name):
                    self.assertEqual("KAT_CHAT_SHORTCUT" in config.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", ""),
                                     chat and name in ("OfflineTranslator", "DownloadActivityExtension"))
                helpers = [Path(path).name for path in sources if path.endswith("ProviderLanguagePair.swift")]
                self.assertEqual(helpers, ["ProviderLanguagePair.swift"] if name == provider else [])
            embed = [objects[k] for k in host["buildPhases"]
                     if objects[k].get("dstPath") == "$(EXTENSIONS_FOLDER_PATH)"]
            self.assertEqual(len(embed), 0 if legacy else 1)
            for target in ["DownloadActivityExtension"] + ([] if legacy else [provider]):
                for config in settings(target):
                    self.assertEqual(config["MARKETING_VERSION"], versions["CFBundleShortVersionString"])
                    self.assertEqual(config["CURRENT_PROJECT_VERSION"], versions["CFBundleVersion"])
            if not legacy:
                self.assertEqual([objects[k]["fileRef"] for k in embed[0]["files"]],
                                 [targets[provider]["productReference"]])
                for config in settings(provider):
                    self.assertEqual(config["PRODUCT_BUNDLE_IDENTIFIER"], "app.kattranslator.translation")
                    self.assertEqual(config["APPLICATION_EXTENSION_API_ONLY"], "YES")
                    self.assertNotIn("CODE_SIGN_ENTITLEMENTS", config)

    def test_default(self):
        self.generate()

    def test_separate_host_version(self):
        self.generate(acceptance=True)

    def test_chat_host_only(self):
        self.generate(chat=True)

    def test_legacy_profile(self):
        self.generate(legacy=True)


if __name__ == "__main__":
    unittest.main()
