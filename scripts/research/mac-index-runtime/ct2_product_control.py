#!/usr/bin/env python3
"""Fresh existing CPU/PyTorch product control with full-corpus conditioning for E04b.
Uses the unchanged production worker and existing OPUS harness; adds all corpus
items to its explicitly unmeasured warmup phase. Full outputs remain in JSONL.
"""
import json
from pathlib import Path
import sys
import random
import opus_bench

original_warmups=opus_bench.warmups

def conditioned(cases):
    warm=original_warmups(cases)
    order=list(cases)
    seed=int(sys.argv[sys.argv.index("--order-seed")+1])
    random.Random(seed).shuffle(order)
    return warm+[dict(item,id="conditioning-"+item["id"]) for item in order]

def main():
    if "--engine" not in sys.argv or sys.argv[sys.argv.index("--engine")+1] not in ("cpu","mps"):
        raise ValueError("This wrapper requires the existing CPU or PyTorch MPS engine")
    # Keep both the original harness and conditioning wrapper hashes in its artifact record.
    original_artifact=opus_bench.small_artifact
    def artifact(path):
        result=original_artifact(path)
        if Path(path).resolve()==Path(opus_bench.__file__).resolve():
            result["conditioning_wrapper"]=original_artifact(Path(__file__))
        return result
    corpus_path=Path(sys.argv[sys.argv.index("--corpus")+1])
    cases=json.loads(corpus_path.read_text())["cases"]
    original_json=opus_bench.json
    class RecordedJSON:
        def __getattr__(self,name):return getattr(original_json,name)
        def dumps(self,value,**kwargs):
            if isinstance(value,dict) and value.get("type")=="metadata":
                value=dict(value)
                value["case_ids"]=[x["id"] for x in cases]
                value["measured_orders"]=[]
                for rep in range(1,value["repeats"]+1):
                    order=list(cases);seed=value["order_seed"]+rep
                    random.Random(seed).shuffle(order)
                    value["measured_orders"].append(dict(seed=seed,ids=[x["id"] for x in order]))
            return original_json.dumps(value,**kwargs)
    opus_bench.json=RecordedJSON()
    opus_bench.small_artifact=artifact
    opus_bench.warmups=conditioned
    opus_bench.main()

if __name__=="__main__":
    main()
