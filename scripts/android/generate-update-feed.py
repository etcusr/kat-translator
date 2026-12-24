#!/usr/bin/env python3
"""Generate a stable Android Direct descriptor from a verified, already published APK.

No upload, key access, APK mutation, network access or site changes. The caller supplies
the digest/size observed for the published asset and the known release signer SHA-256.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

PACKAGE = "org.openoffline.translator.android"
ROOT = "https://github.com/etcusr/kat-translator/releases/download"
ABI = "arm64-v8a"
MAX_APK_BYTES = 2 * 1024**3
VERSION = r"(?:0|[1-9][0-9]{0,3})\.(?:0|[1-9][0-9]{0,3})\.(?:0|[1-9][0-9]{0,3})"
HEX = r"[0-9a-f]{64}"
MAX_NOTE_BYTES = 2048
MAX_FEED_BYTES = 16 * 1024


def run_tool(args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if result.returncode:
        # Never print signing subject details or arbitrary tool diagnostics into release logs.
        raise SystemExit(f"{Path(args[0]).name} verification failed")
    return result.stdout


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def read_note(path):
    with path.open("rb") as f:
        data = f.read(MAX_NOTE_BYTES + 1)
    require(0 < len(data) <= MAX_NOTE_BYTES, "Release notes too long")
    text = data.decode("utf-8").strip()
    require(text and not re.search(r"(?i)(https?://|www\.)", text) and
            not any((ord(c) < 32 and c != "\n") or 127 <= ord(c) <= 159 or
                    0x202A <= ord(c) <= 0x202E or 0x2066 <= ord(c) <= 0x2069 or c in "<>"
                    for c in text), "Release notes must be bounded plain text without links or markup")
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--aapt2", required=True, help="Pinned Android build-tools aapt2")
    parser.add_argument("--apksigner", required=True, help="Pinned Android build-tools apksigner")
    parser.add_argument("--signer-sha256", required=True, help="Known official release certificate digest")
    parser.add_argument("--published-sha256", required=True, help="Digest independently verified from the published bytes")
    parser.add_argument("--published-size", type=int, required=True, help="Size independently verified from the published bytes")
    for locale in ("en", "ru", "es", "tr"):
        parser.add_argument(f"--notes-{locale}-file", type=Path, required=locale == "en", help=f"Plain text release notes ({locale})")
    parser.add_argument("--previous-feed", type=Path, help="Previous descriptor, mandatory for updates to an active feed")
    args = parser.parse_args()
    require(args.apk.is_file(), "APK is not a regular file")
    signer = args.signer_sha256.lower()
    remote_sha = args.published_sha256.lower().removeprefix("sha256:")
    require(re.fullmatch(HEX, signer) and re.fullmatch(HEX, remote_sha), "Invalid SHA-256")
    size = args.apk.stat().st_size
    require(0 < size <= MAX_APK_BYTES and size == args.published_size, "APK and published size differ")
    h = hashlib.sha256()
    with args.apk.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    digest = h.hexdigest()
    require(digest == remote_sha, "APK and published SHA-256 differ")

    verified = run_tool([args.apksigner, "verify", "--print-certs", "--min-sdk-version", "31", str(args.apk)])
    found_signers = {match.lower() for match in re.findall(r"^Signer #[0-9]+ certificate SHA-256 digest: ([0-9a-fA-F]{64})$", verified, re.M)}
    require(found_signers == {signer}, "APK signer differs from known official release signer")
    badging = run_tool([args.aapt2, "dump", "badging", str(args.apk)])
    meta = re.search(r"^package: name='([^']+)' versionCode='([0-9]+)' versionName='([^']+)'", badging, re.M)
    sdk = re.search(r"^(?:minSdkVersion|sdkVersion):'([0-9]+)'$", badging, re.M)
    native = re.search(r"^native-code:\s*(.+)$", badging, re.M)
    require(meta and sdk and native, "APK metadata incomplete")
    package, code, version = meta.group(1), int(meta.group(2)), meta.group(3)
    minimum = int(sdk.group(1))
    require(package == PACKAGE, "Wrong Android package")
    require(re.fullmatch(VERSION, version) and 0 < code <= 2**31 - 1, "Invalid release version")
    require(31 <= minimum <= 2**31 - 1, "Unsupported minimum Android version")
    require(re.findall(r"'([^']+)'", native.group(1)) == [ABI], "Wrong Android ABI")
    name = f"kat-translator-{version}-arm64.apk"
    require(args.apk.name == name, "APK filename must match its canonical release name")
    if args.previous_feed:
        previous = json.loads(args.previous_feed.read_text(encoding="utf-8"))
        require(previous.get("schema") == 1 and previous.get("channel") == "stable" and
                previous.get("platform") == "android" and previous.get("package") == PACKAGE and
                isinstance(previous.get("versionCode"), int), "Previous descriptor is invalid")
        require(code > previous["versionCode"], "Build must be newer than the existing feed")
    notes = {locale: read_note(path) for locale in ("en", "ru", "es", "tr")
             if (path := getattr(args, f"notes_{locale}_file")) is not None}
    descriptor = dict(schema=1, channel="stable", platform="android", package=PACKAGE, version=version,
                      versionCode=code, minSdk=minimum, abi=ABI, size=size, sha256=digest,
                      url=f"{ROOT}/android-v{version}/{name}", notes=notes)
    rendered = json.dumps(descriptor, indent=2, ensure_ascii=False)
    require(len(rendered.encode("utf-8")) + 1 <= MAX_FEED_BYTES, "Descriptor too large")
    print(rendered)


if __name__ == "__main__":
    main()
