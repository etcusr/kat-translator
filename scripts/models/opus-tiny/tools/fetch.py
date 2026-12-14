"""Fetch only the two public pinned, data-only checkpoints. No API token or downloaded code."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys

w = Path(sys.argv[1])
pins = {
    "eng-rus": ("3172938c8acb3f54ab522db1aaca1f12bf168322",
                "bf8078902d56cb354327315c49238bf32f129c9af7e13925f2072faf103c831a"),
    "rus-eng": ("795b0b2fb13d17b917287421c15e0d70db9ba940",
                "bb936d77d38c92c465ac9b6269065163e2ab3aeac1fba7660730929ab5185f57")
}
names = ("config.json", "added_tokens.json", "generation_config.json", "special_tokens_map.json",
         "tokenizer_config.json", "vocab.json", "source.spm", "target.spm", "model.safetensors")


def fetch(url, dest, limit):
    if not dest.exists():
        temp = dest.with_suffix(dest.suffix + ".part")
        subprocess.run(["curl", "-q", "--proto", "=https", "--proto-redir", "=https",
                        "--location", "--max-time", "135", "--retry", "2", "--max-filesize", str(limit),
                        "-fsS", url, "-o", str(temp)], check=True)
        assert temp.stat().st_size <= limit
        temp.rename(dest)
    return dest.read_bytes()


def get(pair):
    rev, sha = pins[pair]
    model = "Helsinki-NLP/opus-mt_tiny_" + pair
    target = w / "tiny" / pair
    target.mkdir(exist_ok=True, parents=True)
    metadata = json.loads(fetch("https://huggingface.co/api/models/" + model + "/revision/" + rev + "?blobs=true",
                                w / ("pinned-" + pair + ".json"), 200000))
    assert metadata["sha"] == rev and metadata["id"] == model and metadata["gated"] is False
    assert metadata["cardData"]["license"] == "apache-2.0"
    assets = {x["rfilename"]: x for x in metadata["siblings"]}
    assert assets["model.safetensors"]["lfs"]["sha256"] == sha
    paths = {}
    for name in names:
        ref = assets[name]
        assert ref["size"] < 51000000
        # Older curl versions can apply --max-filesize to a small redirect response.
        data = fetch("https://huggingface.co/" + model + "/resolve/" + rev + "/" + name,
                     target / name, max(65536, ref["size"] + 1024))
        assert len(data) == ref["size"]
        digest = hashlib.sha256(data).hexdigest()
        if "lfs" in ref:
            assert digest == ref["lfs"]["sha256"]
        else:
            assert hashlib.sha1(("blob %d\0" % len(data)).encode() + data).hexdigest() == ref["blobId"]
        paths[name] = [len(data), digest]
    config = json.loads((target / "config.json").read_text())
    assert config["model_type"] == "marian" and "auto_map" not in config
    print(pair, "verified", len(paths), "artifacts", flush=True)
    return {"id": model, "revision": rev, "files": paths}


with ThreadPoolExecutor(max_workers=2) as pool:
    records = list(pool.map(get, pins))
(w / "tiny-seal.json").write_text(json.dumps(records, indent=2) + "\n")
