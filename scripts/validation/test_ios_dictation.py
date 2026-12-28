"""Protect the App Intents parameter types, audio handoff, routing and reply lifetime."""
from pathlib import Path
import plistlib
import runpy
import unittest

ROOT = Path(__file__).resolve().parents[2]
workflow = runpy.run_path(str(ROOT / "scripts/shortcuts/kat_chat.py"))["workflow"]


class DictationTests(unittest.TestCase):
    def actions(self, russian=False):
        data = workflow("TEST000000", "example.kat", russian=russian)
        data = plistlib.loads(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
        actions = data["WFWorkflowActions"]
        ids = [a["WFWorkflowActionIdentifier"].split(".")[-1] for a in actions]
        args = [a["WFWorkflowActionParameters"] for a in actions]
        self.assertEqual(len({p["UUID"] for p in args}), len(args))
        self.assertFalse(data["WFWorkflowHasShortcutInputVariables"])
        return ids, args

    def test_only_local_audio_in_both_shortcuts(self):
        for russian in [True, False]:
            names, p = self.actions(russian)
            self.assertNotIn("dictatetext", names)
            self.assertEqual(names.count("recordaudio"), 1)
            i = names.index("recordaudio")
            self.assertEqual(p[i]["WFRecordingStart"], "Immediately")
            self.assertEqual(p[i]["WFRecordingEnd"], "On Tap")
            receiver = "RussianDictation" if russian else "ChatRecordedReply"
            self.assertEqual(names[i+1], receiver)
            self.assertEqual(p[i+1]["audio"]["Value"]["OutputUUID"], p[i]["UUID"])
            self.assertEqual(p[i+1]["AppIntentDescriptor"]["AppIntentIdentifier"], receiver)

    def test_chat_capture_fallback_and_original_screen(self):
        names, p = self.actions()
        self.assertEqual(names, ["takescreenshot", "ChatKeyboardVisible", "conditional",
                         "ChatRecordReply", "conditional", "date", "adjustdate", "setclipboard",
                         "conditional", "recordaudio", "ChatRecordedReply", "conditional",
                         "date", "adjustdate", "setclipboard", "conditional", "conditional",
                         "conditional", "QuickScreenTranslation", "previewdocument",
                         "conditional", "nothing"])
        for i in [1, 18]:
            self.assertEqual(p[i]["screenshot"]["Value"]["OutputUUID"], p[0]["UUID"])
        self.assertEqual(p[19]["WFInput"]["Value"]["OutputUUID"], p[18]["UUID"])
        for indices in [(2, 17, 20), (4, 8, 16), (11, 15)]:
            self.assertEqual([p[i]["WFControlFlowMode"] for i in indices],
                             [0, 1, 2] if len(indices) == 3 else [0, 2])
            self.assertEqual(len({p[i]["GroupingIdentifier"] for i in indices}), 1)
        self.assertEqual(len({p[i]["GroupingIdentifier"] for i in [2, 4, 11]}), 3)
        self.assertEqual(p[2]["WFInput"]["Variable"]["Value"]["OutputUUID"], p[1]["UUID"])
        self.assertIs(p[2]["WFBooleanValue"], True)
        self.assertEqual(p[3]["AppIntentDescriptor"]["AppIntentIdentifier"], "ChatRecordReply")
        self.assertEqual(p[4]["WFInput"]["Variable"]["Value"]["OutputUUID"], p[3]["UUID"])
        self.assertEqual(p[11]["WFInput"]["Variable"]["Value"]["OutputUUID"], p[10]["UUID"])

    def test_russian_uses_audio_without_image_or_translation(self):
        names, p = self.actions(True)
        self.assertEqual(names, ["recordaudio", "RussianDictation", "conditional", "date",
                                 "adjustdate", "setclipboard", "conditional", "nothing"])
        self.assertEqual(p[0]["WFRecordingEnd"], "On Tap")
        self.assertEqual(p[1]["audio"]["Value"]["OutputUUID"], p[0]["UUID"])
        self.assertEqual(p[1]["AppIntentDescriptor"]["AppIntentIdentifier"], "RussianDictation")

    def test_clipboard_only_on_success_and_local_for_two_minutes(self):
        for russian in [True, False]:
            names, p = self.actions(russian)
            for i, action in enumerate(names):
                if action != "setclipboard":
                    continue
                self.assertEqual(p[i-3]["WFCondition"], 100)
                self.assertEqual(p[i-3]["GroupingIdentifier"], p[i+1]["GroupingIdentifier"])
                self.assertEqual(p[i-3]["WFInput"]["Variable"], p[i]["WFInput"])
                self.assertEqual(p[i]["WFInput"]["Value"]["OutputUUID"], p[i-4]["UUID"])
                self.assertIs(p[i]["WFLocalOnly"], True)
                self.assertEqual(p[i]["WFExpirationDate"]["Value"]["OutputUUID"], p[i-1]["UUID"])
                self.assertEqual(p[i-1]["WFDate"]["Value"]["OutputUUID"], p[i-2]["UUID"])
                self.assertEqual(p[i-1]["WFAdjustOffsetPicker"]["Value"],
                                 {"Operation": "Add", "Unit": "Minute", "Value": 2})


if __name__ == "__main__":
    unittest.main()
