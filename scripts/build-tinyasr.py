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

REVISION = "70ba462fabf7683f1da0252f8223a94396aca4f6"
SOURCE = f"https://raw.githubusercontent.com/dkaraush/tinyasr/{REVISION}/"
SILERO_LICENSE = "https://raw.githubusercontent.com/snakers4/silero-vad/446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4/LICENSE"
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Dependencies/build/tinyasr"
TARGETS = {"iphoneos": "aarch64-apple-ios", "iphonesimulator": "aarch64-apple-ios-sim",
           "macosx": "aarch64-apple-darwin"}

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Local copy of the exact tinyasr revision")
    parser.add_argument("--android", action="store_true", help="Build for Android arm64-v8a instead of Apple")
    args = parser.parse_args()
    targets = {"arm64-v8a": "aarch64-linux-android"} if args.android else TARGETS
    output = ROOT / ".build/android-tinyasr" if args.android else OUT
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
                # The bundled source has three relative test paths. Upstream downloads retain their original pin.
                if name == "src/tinypar.rs" and hashlib.sha256(data).hexdigest() == "ddce1450246224b00e5b5d692a493f694e89ffd3c00fe3c0d81157603223aae4":
                    dest.write_bytes(data)
                    return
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
