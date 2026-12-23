"""Generate Kat's public Shortcuts templates without a screenshot or user content."""
import argparse
from pathlib import Path
import plistlib
import re
import uuid


# Shortcuts stores a built-in glyph number for a multi-action workflow.
CAT_GLYPH = 59684


def identifier():
    return str(uuid.uuid4()).upper()


def action(name, **parameters):
    return {"WFWorkflowActionIdentifier": name,
            "WFWorkflowActionParameters": {"UUID": identifier(), **parameters}}


def workflow(kind, team, bundle):
    audio = kind == "voice"
    quick = kind == "preview"
    actions = []
    intent = {"voice": "TranslateVoiceMessage", "preview": "QuickScreenTranslation",
              "screen": "TranslateScreenImage"}[kind]
    if not audio:
        actions.append(action("is.workflow.actions.takescreenshot"))

    def variable(title):
        value = {"Type": "ExtensionInput"}
        if actions:
            value = {"Type": "ActionOutput", "OutputName": title,
                     "OutputUUID": actions[-1]["WFWorkflowActionParameters"]["UUID"]}
        return {"WFSerializationType": "WFTextTokenAttachment", "Value": value}

    descriptor = {"TeamIdentifier": team, "BundleIdentifier": bundle,
                  "Name": "Kat translator", "AppIntentIdentifier": intent}
    file_key = "audio" if audio else "screenshot"
    actions.append(action(bundle + "." + intent, AppIntentDescriptor=descriptor,
                          **{file_key: variable("Screenshot")}))
    if quick:
        actions.append(action("is.workflow.actions.previewdocument", WFInput=variable("Translated Image")))
    return {
        "WFWorkflowMinimumClientVersion": 900, "WFWorkflowMinimumClientVersionString": "900",
        "WFWorkflowClientVersion": "2302.0.4",
        "WFWorkflowIcon": {"WFWorkflowIconStartColor": 4292093695,
                           "WFWorkflowIconGlyphNumber": 59511 if audio else CAT_GLYPH},
        "WFWorkflowTypes": ["ActionExtension"] if audio else [],
        "WFWorkflowInputContentItemClasses": ["WFAVAssetContentItem", "WFFileContentItem"] if audio else [],
        "WFWorkflowHasShortcutInputVariables": audio,
        "WFWorkflowActions": actions,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--team", required=True)
    parser.add_argument("--bundle", default="app.kattranslator")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Z0-9]{10}", args.team):
        parser.error("Use a ten-character Apple team identifier.")
    args.directory.mkdir(exist_ok=True, parents=True)
    for name in ("screen", "voice", "preview"):
        path = args.directory / ("Kat-" + name + ".shortcut")
        path.write_bytes(plistlib.dumps(workflow(name, args.team, args.bundle), fmt=plistlib.FMT_BINARY))
