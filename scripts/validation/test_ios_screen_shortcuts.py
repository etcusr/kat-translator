"""Verify the input chain in Kat's portable iOS Shortcuts templates."""
from pathlib import Path
import plistlib
import runpy
import unittest

ROOT = Path(__file__).resolve().parents[2]
workflow = runpy.run_path(str(ROOT / "scripts/ios/make-screen-shortcuts.py"))["workflow"]


class ShortcutTests(unittest.TestCase):
    def shortcut(self, kind):
        template = workflow(kind, "TEST000000", "example.kat")
        return plistlib.loads(plistlib.dumps(template, fmt=plistlib.FMT_BINARY))

    def test_screenshot_before_kat(self):
        for kind, intent in (("screen", "TranslateScreenImage"), ("preview", "QuickScreenTranslation")):
            with self.subTest(kind=kind):
                template = self.shortcut(kind)
                self.assertFalse(template["WFWorkflowHasShortcutInputVariables"])
                actions = template["WFWorkflowActions"]
                expected = ["is.workflow.actions.takescreenshot", "example.kat." + intent]
                if kind == "preview":
                    expected.append("is.workflow.actions.previewdocument")
                self.assertEqual([a["WFWorkflowActionIdentifier"] for a in actions], expected)
                params = [a["WFWorkflowActionParameters"] for a in actions]
                self.assertEqual(params[1]["AppIntentDescriptor"]["AppIntentIdentifier"], intent)
                self.assertEqual(params[1]["screenshot"]["Value"]["OutputUUID"], params[0]["UUID"])
                if kind == "preview":
                    self.assertEqual(params[2]["WFInput"]["Value"]["OutputUUID"], params[1]["UUID"])

    def test_screen_templates_use_the_shortcuts_cat_glyph(self):
        for kind in ("preview", "screen"):
            with self.subTest(kind=kind):
                icon = self.shortcut(kind)["WFWorkflowIcon"]
                self.assertEqual(icon["WFWorkflowIconGlyphNumber"], 59684)

    def test_audio_takes_share_input(self):
        template = self.shortcut("voice")
        self.assertIn("ActionExtension", template["WFWorkflowTypes"])
        self.assertIn("WFAVAssetContentItem", template["WFWorkflowInputContentItemClasses"])
        action, = template["WFWorkflowActions"]
        self.assertEqual(action["WFWorkflowActionIdentifier"], "example.kat.TranslateVoiceMessage")
        params = action["WFWorkflowActionParameters"]
        self.assertEqual(params["audio"]["Value"], {"Type": "ExtensionInput"})
        self.assertEqual(params["AppIntentDescriptor"]["BundleIdentifier"], "example.kat")


if __name__ == "__main__":
    unittest.main()
