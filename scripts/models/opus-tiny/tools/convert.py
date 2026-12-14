"""Convert the verified Marian Tiny safetensors locally. No unpickling, remote code or model hub."""
from pathlib import Path
import ctranslate2
import hashlib
import json
import os
import shutil
import sys
import torch
import transformers

w = Path(sys.argv[1])
assert ctranslate2.__version__ == "4.8.2"
assert os.getenv("HF_HUB_OFFLINE") == os.getenv("TRANSFORMERS_OFFLINE") == "1"
torch.set_num_threads(4)
torch.set_num_interop_threads(1)
manifest = json.loads((w / "tiny-seal.json").read_text())
result = {}
for src, dst in [("eng-rus", "en-ru"), ("rus-eng", "ru-en")]:
    p = w / "tiny" / src
    ref = next(x for x in manifest if x["id"].endswith(src))
    for n, (size, digest) in ref["files"].items():
        data = (p / n).read_bytes()
        assert len(data) == size and hashlib.sha256(data).hexdigest() == digest
    assert {f.name for f in p.iterdir()} == set(ref["files"])
    out = w / "small" / dst
    assert not out.exists()
    conv = ctranslate2.converters.TransformersConverter(str(p.resolve()))
    conv.convert(str(out), quantization="int8")
    for f in ["source.spm", "target.spm"]:
        shutil.copyfile(p / f, out / f)
    files = {f.name: [f.stat().st_size, hashlib.sha256(f.read_bytes()).hexdigest()] for f in out.iterdir()}
    print(dst, "packed bytes", sum(v[0] for v in files.values()), list(files), flush=True)
    result[dst] = files
(w / "small-seal.json").write_text(json.dumps(result, indent=2) + "\n")
