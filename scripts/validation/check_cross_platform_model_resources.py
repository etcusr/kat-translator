#!/usr/bin/env python3
"""Check model/notice bytes in actual local Apple apps and Android APK.

This is a resource-integrity check, not an opinion on distribution rights.
Run after building the intended profile; iOS expects a local bundled (non-ODR) app.
"""
import argparse
import hashlib
import json
from pathlib import Path
import runpy
import zipfile

ROOT = Path(__file__).resolve().parents[2]
# Logical resource, app resource and APK asset names.
FILES = {
    "third_party": ("ThirdPartyNotices.txt", "assets/ThirdPartyNotices.txt"),
    "vox_weights": ("VoxNexus-MT-0.6B-Q4_0.gguf", "assets/vox/VoxNexus-MT-0.6B-Q4_0.gguf"),
    "vox_license": ("VoxNexus-LICENSE.txt", "assets/vox/LICENSE"),
    "vox_notice": ("VoxNexus-NOTICE.txt", "assets/vox/NOTICE"),
    "gemma_terms": ("VoxNexus-GEMMA_TERMS.txt", "assets/vox/GEMMA_TERMS"),
    "vox_runtime": ("VoxNexus-ENGINE.txt", "assets/vox/RUNTIME_LICENSE"),
    "tiny_notices": ("TinyASR-Notices.txt", "assets/TinyASR-Notices.txt"),
    "tiny_vad": ("tinyasr-vad.onnx", "assets/tinyasr-vad.onnx"),
}


def stream_digest(stream):
    digest = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
    return digest.hexdigest()


def file_digest(path):
    with path.open("rb") as stream:
        return stream_digest(stream)


def expected_digests(root=ROOT):
    pinned = runpy.run_path(str(root / "scripts/compact-translation.py"))["PINNED"]
    return {
        "third_party": file_digest(root / "assets/bundled/ThirdPartyNotices.txt"),
        "vox_weights": pinned[FILES["vox_weights"][0]],
        "vox_license": pinned["LICENSE"],
        "vox_notice": pinned["NOTICE"],
        "gemma_terms": pinned["GEMMA_TERMS"],
        "vox_runtime": file_digest(root / "Dependencies/vendor/voxnexus-mt.cpp/LICENSE"),
        "tiny_notices": file_digest(root / "Dependencies/build/tinyasr/TinyASR-Notices.txt"),
        "tiny_vad": file_digest(root / "Dependencies/build/tinyasr/tinyasr-vad.onnx"),
    }


def verify(ios, mac, apk, expected):
    ios, mac, apk = map(Path, (ios, mac, apk))
    if set(expected) != set(FILES):
        raise ValueError("Incomplete expected resource manifest")
    platforms = {"ios": ios, "macos": mac / "Contents/Resources"}
    result = {}
    problems = []
    for platform, resources in platforms.items():
        result[platform] = {}
        for key, (app_name, _) in FILES.items():
            path = resources / app_name
            if not path.is_file():
                problems.append(f"{platform}: missing {app_name}")
                continue
            actual = file_digest(path)
            result[platform][key] = actual
            if actual != expected[key]:
                problems.append(f"{platform}: hash mismatch {app_name}")
    result["android"] = {}
    with zipfile.ZipFile(apk) as archive:
        names = archive.namelist()
        for key, (_, asset_name) in FILES.items():
            if names.count(asset_name) != 1:
                problems.append(f"android: missing or duplicate {asset_name}")
                continue
            with archive.open(asset_name) as stream:
                actual = stream_digest(stream)
            result["android"][key] = actual
            if actual != expected[key]:
                problems.append(f"android: hash mismatch {asset_name}")
    if problems:
        raise ValueError("\n".join(problems))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ios", required=True, type=Path)
    parser.add_argument("--mac", required=True, type=Path)
    parser.add_argument("--android", required=True, type=Path)
    parser.add_argument("--report", type=Path, help="Optional SHA-256-only JSON report")
    args = parser.parse_args()
    try:
        result = verify(args.ios, args.mac, args.android, expected_digests())
    except (ValueError, OSError, zipfile.BadZipFile) as exc:
        parser.exit(1, str(exc) + "\n")
    if args.report:
        args.report.write_text(json.dumps(result, indent=2) + "\n")
    print(f"PASS: {len(FILES)} resources match their reviewed inputs in each of 3 actual artifacts")
