#!/usr/bin/env python3
"""CPU-only validation of the E08 worker-origin repair; never construct Engine."""
import hashlib
import importlib
import json
from pathlib import Path
import sys
import time

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
OUT = BASE / "e08-review"
sha = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
r1_files = [*sorted((BASE / "e08-prefix-profile").glob("*")), BASE / "e08-prefix-profile-launch.log"]
r1_before = {str(p): sha(p) for p in r1_files if p.is_file()}
sys.path.insert(0, str(ROOT / "scripts/research/mac-index-runtime"))
import mlx_prefix_profile as helper

worker = ROOT / "shared/native/IndexMLX"
runtime = ROOT / "Dependencies/build/index-mlx/IndexPython"
sys.path[:0] = [str(worker), str(runtime)]
manifest = json.loads((BASE / "e03/bn-input-verification.json").read_text())
accepted = {str((ROOT / x["path"]).resolve()): x for x in manifest["files"] if "sha256" in x}
expected = {
    "index_mlx": accepted[str((worker / "index_mlx.py").resolve())],
    "index_glossary": helper.artifact(worker / "index_glossary.py"),
}
Engine, verification = helper.import_verified_worker(worker, expected)
checks = ["accepted_source_worker_origin_and_sha_before_init", "glossary_origin_and_sha", "exact_engine_api_signatures"]
module = sys.modules.pop("index_mlx")
sys.path[:2] = [str(runtime), str(worker)]
try:
    helper.import_verified_worker(worker, expected)
except RuntimeError as error:
    assert "Unexpected pre-load worker origin" in str(error), str(error)
    assert "index_mlx" not in sys.modules
    checks.append("legacy_shadow_rejected_before_module_import_or_engine_init")
else:
    raise AssertionError("Wrong worker origin was accepted")
finally:
    sys.modules["index_mlx"] = module
    sys.path[:2] = [str(worker), str(runtime)]
bad = dict(expected)
bad["index_mlx"] = dict(expected["index_mlx"], sha256="0" * 64)
try:
    helper.import_verified_worker(worker, bad)
except RuntimeError as error:
    assert "Worker module changed before Engine load" in str(error), str(error)
    checks.append("changed_worker_sha_rejected_before_engine_init")
else:
    raise AssertionError("Wrong worker SHA was accepted")

# Tokenizer data only. No weights or model constructor are accessed.
from tokenizers import Tokenizer
tokenizer_path = ROOT / "model-store/research/index9b-mlx-60fdfb/tokenizer.json"
tokenizer = Tokenizer.from_file(str(tokenizer_path))
class CPUOnlyTokenizer:
    def encode(self, text, add_special_tokens=False):
        return tokenizer.encode(text, add_special_tokens=add_special_tokens).ids
engine = object.__new__(Engine)
engine.tokenizer = CPUOnlyTokenizer()
prepared = [helper.prepare_input(engine, case) for case in helper.CASES]
old = json.loads((BASE / "llama-prep/e08-tokenizer-only.json").read_text())
assert sha(tokenizer_path) == old["tokenizer_sha256"]
old_by_id = {x["id"]: x for x in old["cases"]}
for case in prepared:
    previous = old_by_id[case["id"]]
    assert case["prefix_token_ids"] == previous["prefix_ids"], case["id"]
    assert case["full_token_ids"] == previous["full_ids"], case["id"]
    helper.set_glossary(engine, case)
    assert engine.count(case["original_prefix"], case["text"], helper.SUFFIX) == case["prompt_tokens"]
    checks.append("actual_source_prefix_count_and_previous_token_ids:" + case["id"])
for name in ("mlx", "mlx.core", "mlx_lm", "omlx", "torch", "tensorflow", "jax"):
    assert name not in sys.modules, name
checks.append("no_model_constructor_or_mlx_torch_import")
assert r1_before == {str(p): sha(p) for p in r1_files if p.is_file()}
checks.append("r1_attempt_unchanged")
result = dict(
    status="PASS", scope="CPU tokenizer and imported source API only; no Engine init, MLX import, model, inference, build or large weight hash",
    completed=time.time(), checks=checks, worker_import_verification=verification,
    helper=helper.artifact(ROOT / "scripts/research/mac-index-runtime/mlx_prefix_profile.py"),
    preserved_r1_helper=helper.artifact(OUT / "mlx_prefix_profile.r1.py"),
    r1_attempt_files=r1_before, r1_prefix_gate_result=None,
    r1_explanation="Legacy bundled Engine loaded; prepare_input raised AttributeError before any translation request.",
    tokenized_inputs=prepared, tokenizer_sha256=sha(tokenizer_path),
)
with (OUT / "source-repair-r2.json").open("x") as stream:
    json.dump(result, stream, ensure_ascii=False, indent=2)
    stream.write("\n")
print(json.dumps(dict(status=result["status"], checks=len(checks), worker=verification,
                     helper_sha256=result["helper"]["sha256"],
                     prefix_and_prompt_counts=[(x["id"], x["prefix_tokens"], x["prompt_tokens"]) for x in prepared]),
                 ensure_ascii=False, indent=2))
