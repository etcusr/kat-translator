"""Fail closed when a local full-profile iOS update loses bundled capabilities.

This is deliberately not the App Store ODR profile. Supply a known-good local
full-profile reference and the candidate .app; inspect signing separately.
"""
import argparse
import hashlib
from pathlib import Path
import plistlib


REQUIRED = (
    "TinyASR-Notices.txt", "tinyasr-vad.onnx", "VoxNexus-MT-0.6B-Q4_0.gguf"
)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def check(reference, candidate):
    errors = []
    for path in (reference, candidate):
        if not path.is_dir() or path.suffix != ".app":
            raise ValueError(f"Expected existing .app directory: {path}")
    before = plistlib.loads((reference / "Info.plist").read_bytes())
    after = plistlib.loads((candidate / "Info.plist").read_bytes())
    if before["CFBundleIdentifier"] != after["CFBundleIdentifier"]:
        errors.append("Bundle identifier changed")
    for directory in ("", "Frameworks", "PlugIns", "Extensions"):
        previous, current = reference / directory, candidate / directory
        if previous.is_dir():
            names = {p.name for p in previous.iterdir()}
            present = {p.name for p in current.iterdir()} if current.is_dir() else set()
            errors.extend(f"Missing prior bundle resource: {directory}/{name}" for name in sorted(names - present))
    # Keep weights inside the directly installed app, not an inaccessible Xcode
    # asset pack. A Store product may legitimately use ODR instead.
    if (candidate / "AssetPackManifestTemplate.plist").exists() or (candidate / "OnDemandResources.plist").exists():
        errors.append("ODR manifest present in local full-profile app")
    for name in REQUIRED:
        old, new = reference/name, candidate/name
        if not old.is_file():
            errors.append(f"Reference lacks required resource: {name}")
        elif not new.is_file():
            errors.append(f"Candidate lacks required resource: {name}")
        elif old.stat().st_size != new.stat().st_size or digest(old) != digest(new):
            errors.append(f"Required resource differs: {name}")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    errors = check(args.reference, args.candidate)
    if errors:
        for error in errors:
            print(error)
        return 1
    print("Local iOS resource parity PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
