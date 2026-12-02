#!/usr/bin/env python3
"""CPU-only key/sidecar/context checks; no runtime, model or native library import."""
from pathlib import Path
import ast
from contextlib import contextmanager
import copy
import hashlib
import json
import sys
import types

ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01/e08-cache-prep"
source=ROOT/"scripts/research/mac-index-runtime/mlx_prefix_cache.py"
ast.parse(source.read_text())
sys.path.insert(0,str(source.parent))
import mlx_prefix_cache as cache
checks=[]
def check(value,name):
    if not value:raise AssertionError(name)
    checks.append(name)

identity={"model":{"sha":"weight-pin","quantization":"Q4"},"runtime":"inventory-pin",
          "policy":{"mtp":2,"prefill":512},"environment":{},"engine_epoch":"instance-a"}
spec={"target":"ru","original_prefix":"template","effective_prefix":"prefix","glossary":[],
      "prefix_token_ids":[1,2,3],"text":"first unrelated source"}
key,payload=cache.exact_key(identity,spec)
changed=dict(spec,text="different previous/source text")
check(cache.exact_key(identity,changed)[0]==key,"source_outside_prefix_does_not_change_key")
for field,value in [("target","en"),("original_prefix","other-template"),("effective_prefix","other-prefix"),
                    ("glossary",[{"source":"term","target":"translation"}]),("prefix_token_ids",[1,2,4])]:
    variant=copy.deepcopy(spec);variant[field]=value
    check(cache.exact_key(identity,variant)[0]!=key,"key_separates_"+field)
for field,value in [("model",{"sha":"other-weight","quantization":"Q8"}),("runtime","other-runtime"),
                    ("policy",{"mtp":1,"prefill":256}),("environment",{"OMLX_MTP_PRIME_WINDOW":"1"}),
                    ("engine_epoch","instance-b")]:
    variant=copy.deepcopy(identity);variant[field]=value
    check(cache.exact_key(variant,spec)[0]!=key,"key_separates_"+field)
adapter=cache.SidecarAdapter(key,[1,2,3])
first=object();second=object()
check(adapter.store_mtp_prefix_snapshot([1,2,3,7],3,first,extra_keys=(key,)),"exact_first_prefix_publish")
check(adapter.store_mtp_prefix_snapshot([1,2,3,8],3,second,extra_keys=(key,)) and adapter.pending is first,
      "later_same_boundary_cannot_replace_snapshot")
check(not adapter.store_mtp_prefix_snapshot([1,2,3,7],4,second,extra_keys=(key,)),"reject_after_prefix_boundary")
check(not adapter.store_mtp_prefix_snapshot([1,2,9,7],3,second,extra_keys=(key,)),"reject_prefix_token_mismatch")
check(not adapter.store_mtp_prefix_snapshot([1,2,3,7],3,second,extra_keys=("other",)),"reject_sidecar_identity_mismatch")
warm=cache.SidecarAdapter(key,[1,2,3],types.SimpleNamespace(sidecar=first))
check(warm.block_size==0 and warm.restore_mtp_prefix_snapshot([1,2,3,8],3,extra_keys=(key,)) is first,
      "warm_restore_without_republish_capture")
check(not warm.store_mtp_prefix_snapshot([1,2,3],3,second,extra_keys=(key,)),"warm_does_not_replace_sidecar")

# Exercise the real scoped wrapper with an isolated fake import, including an exception.
old_modules={name:sys.modules.get(name) for name in ("mlx_lm","mlx_lm.generate")}
package=types.ModuleType("mlx_lm");package.__path__=[]
module=types.ModuleType("mlx_lm.generate")
class Batch:
    model="model";uids=[7];prompt_cache=["cache"]
    def prompt(self,tokens):return ("original",tokens)
module.PromptProcessingBatch=Batch
sys.modules["mlx_lm"]=package;sys.modules["mlx_lm.generate"]=module
events=[]
class Priming:
    @contextmanager
    def prefill_scope(self,*args):
        events.append(("enter",args))
        try:yield
        finally:events.append(("leave",None))
original=Batch.prompt
try:
    with cache.scoped_prefill(Priming()):
        check(Batch().prompt([[1,2]])==("original",[[1,2]]),"wrapper_delegates_exact_call")
        raise ValueError("intentional exception")
except ValueError:
    pass
finally:
    for name,value in old_modules.items():
        if value is None:sys.modules.pop(name,None)
        else:sys.modules[name]=value
check(Batch.prompt is original and [x[0] for x in events]==["enter","leave"],"wrapper_restored_on_exception")
check(not any(name in sys.modules for name in ("mlx","mlx.core","mlx_lm","omlx","torch")),"no_actual_ml_or_model_import")
receipt={"status":"PASS","checks":checks,"helper_sha256":hashlib.sha256(source.read_bytes()).hexdigest(),
         "scope":"stdlib-only exact key, sidecar publication and scoped-method exception checks",
         "does_not_validate":"MLX allocation/cloning/state restoration/inference; root functional smoke remains required"}
with (BASE/(sys.argv[1] if len(sys.argv)>1 else "source-checks-r1.json")).open("x") as stream:
    json.dump(receipt,stream,ensure_ascii=False,indent=2);stream.write("\n")
print(json.dumps(receipt,ensure_ascii=False,indent=2))
