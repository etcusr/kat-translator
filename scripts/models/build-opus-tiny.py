#!/usr/bin/env python3
"""Build a reproducible offline OPUS Tiny import. The archive stays out of Git."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import tarfile

ROOT = Path(__file__).resolve().parents[2]
REPORT = ROOT / "scripts/models/opus-tiny"
TINY = "opus-mt-tiny-en-ru-int8"
CATALOGS = [ROOT / "assets/catalogs/opus-tiny.json",
            ROOT / "shared/packages/OfflineCore/Sources/OfflineCore/Resources/opus-tiny.json"]


def digest(data):
    return hashlib.sha256(data).hexdigest()


def build(small, destination):
    pinned = json.loads((REPORT / "seals/small-seal.json").read_bytes())
    original = json.loads((REPORT / "seals/tiny-seal.json").read_bytes())
    notice = ["OPUS-MT Tiny, Helsinki-NLP", "Apache License 2.0, see LICENSE.txt",
              "Modified for Kat. Converted Marian safetensors to CTranslate2 INT8.",
              "The original SentencePiece tokenizers are included unchanged."]
    notice.extend(f"https://huggingface.co/{m['id']}/tree/{m['revision']}" for m in original)
    entries = []
    destination.parent.mkdir(exist_ok=True, parents=True)
    with tarfile.open(destination, "x:bz2", format=tarfile.USTAR_FORMAT, compresslevel=9) as tar:
        def add(name, data):
            info = tarfile.TarInfo(f"{TINY}/{name}")
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
            entries.append(dict(path=name, byteCount=len(data), sha256=digest(data)))
        add("LICENSE.txt", (ROOT / "Dependencies/vendor/sentencepiece/LICENSE").read_bytes())
        add("NOTICE.txt", ("\n".join(notice) + "\n").encode())
        for direction in sorted(pinned):
            for name, (size, sha) in sorted(pinned[direction].items()):
                data = (small / direction / name).read_bytes()
                if len(data) != size or digest(data) != sha:
                    raise ValueError(f"Unverified model file {direction}/{name}")
                add(f"{direction}/{name}", data)
    return dict(id=TINY, archiveRoot=TINY, files=entries,
                byteCount=destination.stat().st_size, sha256=digest(destination.read_bytes()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("small", type=Path, help="Verified converted directory with en-ru and ru-en")
    parser.add_argument("output", type=Path, help="New .tar.bz2 file outside source control")
    parser.add_argument("--write-catalogs", action="store_true", help="Update both pinned manifests")
    args = parser.parse_args()
    payload = build(args.small, args.output)
    for path in CATALOGS:
        if args.write_catalogs:
            path.write_text(json.dumps(payload, indent=2) + "\n")
        elif json.loads(path.read_bytes()) != payload:
            raise ValueError(f"Archive differs from {path}")
    print(args.output.name, payload["byteCount"], payload["sha256"])


if __name__ == "__main__":
    main()
