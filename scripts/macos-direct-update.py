#!/usr/bin/env python3
"""Public Direct update configuration and offline release staging. No publishing."""
import argparse, base64, datetime, email.utils, hashlib, html, json, os, plistlib, re, stat, subprocess, zipfile
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
BUNDLE = "org.openoffline.translator.mac"
BASE = "https://etcusr.github.io/kat-translator/"
FEED = BASE + "updates/macos-direct-modern.xml"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ACCOUNT = "kat-direct-modern"
SPARKLE_SHA256 = "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"
POLICY = {
    "SUFeedURL": FEED,
    "SURequireSignedFeed": True,
    "SURequireFeedBundleIdentifier": True,
    "SUVerifyUpdateBeforeExtraction": True,
    "SUSignedFeedFailureExpirationInterval": 0,
    "SUAllowsKeyRotationBeforeExtraction": False,
    "SUAllowsPackageUpdates": False,
    "SUEnableJavaScript": False,
    "SUEnableSystemProfiling": False,
    "SUEnableAutomaticChecks": True,
    "SUScheduledCheckInterval": 86400,
    "SUAutomaticallyUpdate": False,
    "SUAllowsAutomaticUpdates": False,
}

def verify_sparkle_artifact(path):
    archive = path/"upstream.zip"
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SPARKLE_SHA256:
        raise ValueError("Unexpected Sparkle archive hash")
    # Check all extracted bytes and symlink targets, not merely the cached ZIP.
    declared = set()
    with zipfile.ZipFile(archive) as z:
        for entry in z.infolist():
            rel = entry.filename.rstrip("/")
            target = path/rel
            declared.add(rel)
            mode = entry.external_attr >> 16
            if stat.S_ISLNK(mode):
                if not target.is_symlink() or os.readlink(target).encode() != z.read(entry):
                    raise ValueError("Sparkle symlink mismatch: "+rel)
            elif entry.is_dir():
                if target.is_symlink() or not target.is_dir():
                    raise ValueError("Sparkle directory mismatch: "+rel)
            elif target.is_symlink() or not target.is_file() or target.read_bytes() != z.read(entry):
                raise ValueError("Sparkle file mismatch: "+rel)
    for subdir in ("Sparkle.xcframework", "bin"):
        for target in (path/subdir).rglob("*"):
            if str(target.relative_to(path)) not in declared:
                raise ValueError("Unexpected extracted Sparkle file: "+str(target.relative_to(path)))
    if (path/"Sparkle-LICENSE.txt").read_bytes() != (path/"LICENSE").read_bytes():
        raise ValueError("Sparkle license mismatch")

def b64(value, size):
    try:
        raw = base64.b64decode(value, validate=True)
        if len(raw) != size or base64.b64encode(raw).decode() != value:
            raise ValueError()
    except (ValueError, TypeError):
        raise ValueError(f"Expected canonical base64 ({size} bytes)") from None
    return value

def direct_update_info(base, key):
    return {**base, **POLICY, "SUPublicEDKey": b64(key, 32)}

def validate_info(info, key):
    if info.get("CFBundleIdentifier") != BUNDLE or info.get("LSMinimumSystemVersion") != "27.0":
        raise ValueError("Wrong public modern Direct identity/profile")
    for option, expected in direct_update_info({}, key).items():
        if type(info.get(option)) is not type(expected) or info.get(option) != expected:
            raise ValueError("Unexpected update configuration: " + option)
    version = info.get("CFBundleShortVersionString", "")
    build = info.get("CFBundleVersion", "")
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError("Invalid version/build")
    return version, int(build)

def archive_name(version, build):
    return f"Kat-translator-{version}-build{build}-mac-arm64.zip"

def appcast(version, build, size, signature, published_at, notes):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not isinstance(build,int) or build < 1 or size < 1:
        raise ValueError("Invalid appcast metadata")
    b64(signature, 64)
    if published_at.tzinfo is None:
        raise ValueError("Publication timestamp must include time zone")
    ET.register_namespace("sparkle", NS)
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    for tag, value in (("title", "Kat translator macOS Direct"), ("link", BASE), ("{"+NS+"}bundleIdentifier", BUNDLE)):
        ET.SubElement(channel, tag).text = value
    item = ET.SubElement(channel, "item")
    for tag, value in (("title", version), ("{"+NS+"}version", str(build)),
                       ("{"+NS+"}shortVersionString", version), ("{"+NS+"}minimumSystemVersion", "27.0"),
                       ("{"+NS+"}hardwareRequirements", "arm64"),
                       ("pubDate", email.utils.format_datetime(published_at.astimezone(datetime.timezone.utc), usegmt=True)),
                       ("description", html.escape(notes).replace("\n", "<br/>"))):
        ET.SubElement(item, tag).text = value
    ET.SubElement(item, "enclosure", {"url":f"https://github.com/etcusr/kat-translator/releases/download/macos-v{version}/{archive_name(version,build)}",
                                       "{"+NS+"}edSignature":signature, "length":str(size), "type":"application/octet-stream"})
    ET.indent(rss, space="  ")
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n"

def run(*args):
    return subprocess.check_output([str(a) for a in args], stderr=subprocess.STDOUT, text=True).strip()

def prepare(args):
    app = Path(args.app)
    if app.is_symlink() or not app.is_dir() or app.suffix != ".app":
        raise ValueError("Use the exact notarized app bundle")
    sparkle = ROOT/"Dependencies/build/sparkle/2.11.1"
    verify_sparkle_artifact(sparkle)
    tools = sparkle/"bin"
    signer = tools/"sign_update"
    # The print-key-only option must not create or replace a missing release key.
    key = b64(run(tools/"generate_keys", "--account", ACCOUNT, "-p"),32)
    info = plistlib.loads((app/"Contents/Info.plist").read_bytes())
    version, build = validate_info(info, key)
    if args.previous_build < 0 or args.previous_build >= build:
        raise ValueError("Build must be newer than the previous public release")
    run("codesign", "--verify", "--deep", "--strict", app)
    detail = run("codesign", "-dv", "--verbose=4", app)
    if "Authority=Developer ID Application:" not in detail or "TeamIdentifier="+args.team not in detail.splitlines():
        raise ValueError("Unexpected Developer ID signing team")
    if not re.search(r"flags=0x[0-9a-f]+\([^)]*\bruntime\b[^)]*\)", detail):
        raise ValueError("Hardened runtime is required")
    # Do not stage/sign an update that cannot access its protected sign-in
    # record. A valid Developer ID signature alone is not sufficient.
    run("python3", ROOT/"scripts/validation/check-macos-direct-keychain.py", app, "--team", args.team)
    assessment = run("spctl", "--assess", "--type", "execute", "-vv", app)
    if "source=Notarized Developer ID" not in assessment:
        raise ValueError("Not notarized")
    run("xcrun", "stapler", "validate", app)
    run("python3", ROOT/"scripts/validation/check-macos-bundle.py", app)
    run("python3", ROOT/"scripts/validation/check-macos-public-bundle.py", app)
    framework = app/"Contents/Frameworks/Sparkle.framework/Resources/Info.plist"
    if plistlib.loads(framework.read_bytes()).get("CFBundleShortVersionString") != "2.11.1":
        raise ValueError("Unexpected Sparkle version")
    out = Path(args.output)
    out.mkdir(parents=True, exist_ok=False)
    archive = out/archive_name(version,build)
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app, archive)
    signature = b64(run(signer, "--account", ACCOUNT, "-p", archive),64)
    run(signer, "--account", ACCOUNT, "--verify", archive, signature)
    feed = out/"macos-direct-modern.xml"
    feed.write_bytes(appcast(version,build,archive.stat().st_size,signature,
                             datetime.datetime.fromisoformat(args.published_at),Path(args.notes).read_text()))
    run(signer, "--account", ACCOUNT, feed)
    run(signer, "--account", ACCOUNT, "--verify", feed)
    hasher = hashlib.sha256()
    with archive.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            hasher.update(chunk)
    digest = hasher.hexdigest()
    (out/"release.json").write_text(json.dumps({"archive":archive.name,"sha256":digest,"build":build,
                                               "version":version,"size":archive.stat().st_size,
                                               "feed":feed.name},indent=2)+"\n")
    print("Staged verified archive and signed feed; nothing published.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--team", required=True)
    parser.add_argument("--previous-build", required=True, type=int)
    parser.add_argument("--published-at", required=True)
    parser.add_argument("--notes", required=True)
    prepare(parser.parse_args())

