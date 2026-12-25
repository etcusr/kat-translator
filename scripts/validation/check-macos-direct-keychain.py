#!/usr/bin/env python3
"""Reject unprovisioned or overbroad macOS Direct credential storage. Read-only."""
import argparse
import datetime
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

BUNDLE = "org.openoffline.translator.mac"


class GateError(ValueError):
    pass


def fail(message):
    # Never print profile contents, certificate details, account data or paths.
    raise GateError(message)


def validate(profile, entitlements, team, leaf_sha256, *, now=None):
    if not isinstance(profile, dict) or not isinstance(entitlements, dict):
        fail("Invalid signed provisioning metadata")
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        fail("Invalid requested Developer ID team")
    if profile.get("TeamIdentifier") != [team]:
        fail("Direct profile team does not match signed team")
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    if not isinstance(prefixes, list) or not prefixes or any(not isinstance(p, str) or not re.fullmatch(r"[A-Z0-9]{10}", p) for p in prefixes):
        fail("Direct profile has no valid application identifier prefix")
    ident = entitlements.get("com.apple.application-identifier")
    if ident not in [p + "." + BUNDLE for p in prefixes]:
        fail("Direct signature lacks its own exact application identifier")
    if entitlements.get("keychain-access-groups") != [ident]:
        fail("Direct signature must claim only its own Keychain access group")
    if entitlements.get("com.apple.developer.team-identifier", team) != team:
        fail("Direct entitlement team does not match signing team")
    if entitlements.get("get-task-allow") or entitlements.get("com.apple.security.get-task-allow"):
        fail("Debug task access is not allowed in Developer ID release")
    if entitlements.get("com.apple.security.app-sandbox"):
        fail("Unexpected Store sandbox in Direct signature")
    allowed = profile.get("Entitlements", {})
    if not isinstance(allowed, dict):
        fail("Invalid profile entitlement list")
    profile_id = allowed.get("com.apple.application-identifier", allowed.get("application-identifier"))
    if profile_id != ident:
        fail("Direct profile must authorize explicit own App ID (not wildcard or Store)")
    if ("application-identifier" in allowed and allowed["application-identifier"] != ident):
        fail("Inconsistent provisioned App ID")
    prefix = ident[: -(len(BUNDLE)+1)]
    groups = allowed.get("keychain-access-groups", [])
    # Apple profiles may authorize a team-prefix wildcard; the actual claim
    # above is still restricted to exactly one app-specific access group.
    if not isinstance(groups, list) or not (ident in groups or prefix+".*" in groups):
        fail("Profile does not authorize the app's Keychain group")
    if allowed.get("get-task-allow") or allowed.get("com.apple.security.get-task-allow"):
        fail("Development profile cannot authorize a public Direct release")
    if profile.get("ProvisionsAllDevices") is not True or profile.get("ProvisionedDevices"):
        fail("Direct provisioning must be universal, not device-restricted")
    expiry = profile.get("ExpirationDate")
    now = now or datetime.datetime.now(datetime.timezone.utc)
    if not isinstance(expiry, datetime.datetime):
        fail("Missing profile expiration")
    if expiry.tzinfo is None:
        expiry = expiry.replace(tzinfo=datetime.timezone.utc)
    if now >= expiry:
        fail("Direct provisioning profile expired")
    certs = profile.get("DeveloperCertificates", [])
    if not isinstance(certs, list) or not any(isinstance(c, bytes) and hashlib.sha256(c).hexdigest() == leaf_sha256 for c in certs):
        fail("Profile does not authorize the exact Developer ID signing certificate")
    return ident


def read_checked(command):
    result = subprocess.run([str(x) for x in command], capture_output=True)
    if result.returncode:
        fail("Unable to validate signed Direct provisioning metadata")
    return result.stdout


def check_app(app, team):
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != BUNDLE:
        fail("Wrong Direct app identity")
    profile_path = app / "Contents/embedded.provisionprofile"
    if profile_path.is_symlink() or not profile_path.is_file():
        fail("Missing mandatory embedded Developer ID provisioning profile")
    read_checked(["codesign","--verify","--deep","--strict",app])
    profile = plistlib.loads(read_checked(["security", "cms", "-D", "-i", profile_path]))
    entitlements = plistlib.loads(read_checked(["codesign","-d","--entitlements","-","--xml",app]))
    detail = subprocess.run(["codesign","-dv","--verbose=4",str(app)],capture_output=True,check=True)
    flags = detail.stderr.decode(errors="replace").splitlines()
    if "TeamIdentifier="+team not in flags or not any(f.startswith("Authority=Developer ID Application:") for f in flags):
        fail("Expected Developer ID Application signed by requested team")
    # Only public leaf certificate, ephemeral and never printed.
    with tempfile.TemporaryDirectory(prefix="kat-direct-profile-check-") as work:
        prefix = Path(work) / "certificate"
        read_checked(["codesign","-d","--extract-certificates="+str(prefix),app])
        leaf = hashlib.sha256(Path(str(prefix)+"0").read_bytes()).hexdigest()
    validate(profile, entitlements, team, leaf)
    print("Direct own Keychain group, exact Developer ID profile and certificate: PASS")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--team", required=True)
    args = parser.parse_args()
    try:
        check_app(args.app, args.team)
    except GateError as error:
        import sys
        print(str(error), file=sys.stderr)
        sys.exit(1)
    except (ValueError, TypeError, OSError, subprocess.SubprocessError, plistlib.InvalidFileException):
        import sys
        print("Unable to validate signed Direct provisioning profile", file=sys.stderr)
        sys.exit(1)
