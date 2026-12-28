"""Build Kat-chat or, with --russian, the independent Kat-RU dictation shortcut.

python3 scripts/shortcuts/kat_chat.py --team TEAM_ID .build/shortcut-lab/unsigned
python3 scripts/shortcuts/kat_chat.py --team TEAM_ID --sign assets/shortcuts/ios
python3 scripts/shortcuts/kat_chat.py --team TEAM_ID --verify assets/shortcuts/ios

Signing requires a Mac signed in to iCloud. The template is sent to Apple
for validation. None of these commands executes the shortcut.
"""
import argparse
from pathlib import Path
import plistlib
import re
import runpy
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[2]
preview_template = runpy.run_path(str(ROOT / "scripts/ios/make-screen-shortcuts.py"))["workflow"]


def workflow(team, bundle="app.kattranslator", *, russian=False):
    """Build both paths with explicit output references, even across If actions."""
    template = preview_template("preview", team, bundle)
    actions = template["WFWorkflowActions"] = []

    name = "Kat-RU" if russian else "Kat-chat"

    def uid(step):
        return str(uuid.uuid5(uuid.NAMESPACE_URL, f"{bundle}/{name}/{step}")).upper()

    def action(step, name, **parameters):
        actions.append({"WFWorkflowActionIdentifier": name,
                        "WFWorkflowActionParameters": {"UUID": uid(step), **parameters}})

    def output(step, name):
        return {"WFSerializationType": "WFTextTokenAttachment",
                "Value": {"Type": "ActionOutput", "OutputName": name, "OutputUUID": uid(step)}}

    def intent(step, name, **inputs):
        descriptor = {"TeamIdentifier": team, "BundleIdentifier": bundle,
                      "Name": "Kat translator", "AppIntentIdentifier": name}
        action(step, f"{bundle}.{name}", AppIntentDescriptor=descriptor, **inputs)

    def branch(group, mode, source=None):
        params = {"GroupingIdentifier": uid(group), "WFControlFlowMode": mode}
        if source is not None:
            params["WFInput"] = {"Type": "Variable", "Variable": source}
            if group == "keyboard":
                params.update(WFCondition=4, WFBooleanValue=True)
            else:
                params.update(WFCondition=100)  # has any value
        action(f"{group}-{mode}", "is.workflow.actions.conditional", **params)

    def system_record():
        action("record", "is.workflow.actions.recordaudio",
               WFRecordingStart="Immediately", WFRecordingEnd="On Tap")
        return output("record", "Recorded Audio")

    def copy(value, prefix=""):
        action(prefix + "now", "is.workflow.actions.date", WFDateActionMode="Current Date")
        action(prefix + "expires", "is.workflow.actions.adjustdate", WFDate=output(prefix + "now", "Date"),
               WFAdjustOperation="Add",
               WFDuration={"WFSerializationType": "WFQuantityFieldValue",
                           "Value": {"Magnitude": "2", "Unit": "min"}},
               WFAdjustOffsetPicker={"WFSerializationType": "WFTimeOffsetValue",
                                     "Value": {"Operation": "Add", "Unit": "Minute", "Value": 2}})
        action(prefix + "copy", "is.workflow.actions.setclipboard", WFInput=value, WFLocalOnly=True,
               WFExpirationDate=output(prefix + "expires", "Adjusted Date"))

    if russian:
        intent("russian", "RussianDictation", audio=system_record())
        spoken = output("russian", "Russian Text")
        branch("reply", 0, spoken)
        copy(spoken)
        branch("reply", 2)
    else:
        action("screen", "is.workflow.actions.takescreenshot")
        shot = output("screen", "Screenshot")
        intent("detect", "ChatKeyboardVisible", screenshot=shot)
        branch("keyboard", 0, output("detect", "Keyboard Visible"))
        # No result means Kat could not start. Cancellation throws and ends the
        # shortcut, so it can never turn into a second microphone session.
        intent("native", "ChatRecordReply")
        reply = output("native", "Reply")
        branch("reply", 0, reply)
        copy(reply)
        branch("reply", 1)
        intent("fallback", "ChatRecordedReply", audio=system_record())
        fallback = output("fallback", "Reply")
        branch("spoken", 0, fallback)
        copy(fallback, "fallback-")
        branch("spoken", 2)
        branch("reply", 2)
        branch("keyboard", 1)
        intent("image", "QuickScreenTranslation", screenshot=shot)
        action("preview", "is.workflow.actions.previewdocument", WFInput=output("image", "Translated Image"))
        branch("keyboard", 2)
    action("done", "is.workflow.actions.nothing")
    return template


def unpack_signed(blob, work):
    """Use Apple's tooling to verify the AEA signature and read the payload.

    Compares against the embedded signing key. iOS checks trust on import.
    Only use with the project's own signed Shortcuts.
    """
    if blob[:8] != b"AEA1\0\0\0\0":
        raise ValueError("Expected an Apple-signed shortcut")
    end = 12 + int.from_bytes(blob[8:12], "little")
    certificate = plistlib.loads(blob[12:end])["SigningCertificateChain"][0]
    key = subprocess.check_output(
        ["/usr/bin/openssl", "x509", "-inform", "DER", "-pubkey", "-noout"], input=certificate)
    public = work / "signer.pem"
    public.write_bytes(key)
    archive = work / "verified.aar"
    subprocess.run(["/usr/bin/aea", "decrypt", "-sign-pub", public, "-o", archive],
                   input=blob, check=True)
    names = subprocess.check_output(["/usr/bin/aa", "list", "-i", archive], text=True)
    if names.split() != ["Shortcut.wflow"]:
        raise ValueError("Unexpected archive members")
    extracted = work / "contents"
    subprocess.run(["/usr/bin/aa", "extract", "-i", archive, "-d", extracted], check=True)
    return plistlib.loads((extracted / "Shortcut.wflow").read_bytes())


def verify(blob, expected, work):
    signed = unpack_signed(blob, work)
    # The signing Mac updates client version / optional top-level defaults.
    for key in ("WFWorkflowActions", "WFWorkflowTypes", "WFWorkflowIcon",
                "WFWorkflowInputContentItemClasses", "WFWorkflowHasShortcutInputVariables"):
        if signed.get(key) != expected[key]:
            raise ValueError(f"{key} changed during signing. Review the signed payload.")
    print("Signed workflow matches the generated actions and input declarations.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--russian", action="store_true", help="Build Kat-RU without screen capture or translation")
    parser.add_argument("--team", required=True)
    parser.add_argument("--bundle", default="app.kattranslator")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--sign", action="store_true", help="Sign with Apple and verify before writing")
    mode.add_argument("--verify", action="store_true", help="Check existing signed template")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Z0-9]{10}", args.team):
        parser.error("Use a ten-character Apple team identifier.")
    out = args.directory / ("Kat-RU.shortcut" if args.russian else "Kat-chat.shortcut")
    expected = workflow(args.team, args.bundle, russian=args.russian)
    raw = plistlib.dumps(expected, fmt=plistlib.FMT_BINARY)
    if not args.sign and not args.verify:
        if args.directory.resolve() == (ROOT / "assets/shortcuts/ios").resolve() or (
                out.exists() and out.read_bytes().startswith(b"AEA1")):
            parser.error("Choose a scratch directory for the unsigned workflow.")
        args.directory.mkdir(exist_ok=True, parents=True)
        out.write_bytes(raw)
        return
    scratch = ROOT / ".build/shortcut-lab"
    scratch.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=scratch) as name:
        work = Path(name)
        if args.verify:
            verify(out.read_bytes(), expected, work)
            return
        src = work / out.name
        src.write_bytes(raw)
        dest = work / "signed" / src.name
        dest.parent.mkdir()
        try:
            subprocess.run(["/usr/bin/shortcuts", "sign", "--mode", "anyone",
                            "--input", src, "--output", dest], check=True)
        except subprocess.CalledProcessError:
            parser.exit(1, "Signing failed. The bundled shortcuts are unchanged.\n")
        verify(dest.read_bytes(), expected, work)
        args.directory.mkdir(exist_ok=True, parents=True)
        dest.replace(out)


if __name__ == "__main__":
    main()
