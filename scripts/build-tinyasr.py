#!/usr/bin/env python3
"""Build the pinned ARM64 static library and its shared detector. No ASR weights are bundled."""
import argparse
import concurrent.futures
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import urllib.request

REVISION = "39021c5372df3d311c9968583c60331e03ab097b"
SOURCE = f"https://raw.githubusercontent.com/dkaraush/tinyasr/{REVISION}/"
SILERO_LICENSE = "https://raw.githubusercontent.com/snakers4/silero-vad/446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4/LICENSE"
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Dependencies/build/tinyasr"
TARGETS = {"iphoneos": "aarch64-apple-ios", "iphonesimulator": "aarch64-apple-ios-sim",
           "macosx": "aarch64-apple-darwin"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Local copy of the exact tinyasr revision")
    parser.add_argument("--output", type=Path, help="Build into an isolated output directory")
    parser.add_argument("--android", action="store_true", help="Build for Android arm64-v8a instead of Apple")
    args = parser.parse_args()
    targets = {"arm64-v8a": "aarch64-linux-android"} if args.android else TARGETS
    output = args.output.resolve() if args.output else (ROOT / ".build/android-tinyasr" if args.android else OUT)
    files = json.loads(Path(__file__).with_name("tinyasr-files.json").read_text())
    files["SILERO-LICENSE"] = "2e63e9a38b6e8fc0c7bc37ce174caca1862870856c6daf5697cfb785e925520b"
    output.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        src = Path(tmp)
        def fetch(name):
            dest = src / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            if args.source and (args.source / name).is_file():
                data = (args.source / name).read_bytes()
            else:
                url = SILERO_LICENSE if name == "SILERO-LICENSE" else SOURCE + name
                with urllib.request.urlopen(url, timeout=60) as response:
                    data = response.read(5_000_000)
            if hashlib.sha256(data).hexdigest() != files[name]:
                raise SystemExit(f"tinyasr checksum mismatch: {name}")
            dest.write_bytes(data)
        with concurrent.futures.ThreadPoolExecutor(5) as pool:
            list(pool.map(fetch, files))
        vad = gzip.decompress((src / "models/silero_vad.onnx.gz").read_bytes())
        if hashlib.sha256(vad).hexdigest() != "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31":
            raise SystemExit("Incorrect Silero VAD model")
        env = dict(os.environ, RUSTC=subprocess.check_output(
            ["rustup", "which", "--toolchain", "stable", "rustc"], text=True).strip(),
            IPHONEOS_DEPLOYMENT_TARGET="18.0", MACOSX_DEPLOYMENT_TARGET="15.0",
            CARGO_TARGET_DIR=str(src / "target"))
        # Preserve Cargo's flag precedence while keeping a repository path
        # containing spaces one rustc argument, and remove build-home paths
        # from the static library's recorded source locations.
        encoded = env.pop("CARGO_ENCODED_RUSTFLAGS", None)
        plain = env.pop("RUSTFLAGS", "")
        flags = (encoded.split("\x1f") if encoded else []) if encoded is not None else plain.split()
        flags.append(f"--remap-path-prefix={src}=upstream/tinyasr")
        env["CARGO_ENCODED_RUSTFLAGS"] = "\x1f".join(flags)
        for target in targets.values():
            subprocess.run(["rustup", "run", "stable", "cargo", "build", "--release", "--offline",
                            "--features", "c-api", "--target", target], cwd=src, env=env, check=True)
        output.mkdir(exist_ok=True)
        for platform, target in targets.items():
            (output / platform).mkdir(exist_ok=True)
            shutil.copyfile(src / "target" / target / "release/libtinyasr.a", output / platform / "libtinyasr.a")
        shutil.copyfile(src / "include/tinyasr.h", output / "tinyasr.h")
        (output / "tinyasr-vad.onnx").write_bytes(vad)
        notices = [f"tinyasr · GPL-3.0-or-later\nhttps://github.com/dkaraush/tinyasr/tree/{REVISION}",
                   (src / "README.md").read_text(), (src / "LICENSE").read_text(),
                   "Silero VAD · https://github.com/snakers4/silero-vad", (src / "SILERO-LICENSE").read_text()]
        (output / "TinyASR-Notices.txt").write_text("\n\n".join(notices))
        (output / "revision").write_text(REVISION + "\n")

if __name__ == "__main__":
    main()
