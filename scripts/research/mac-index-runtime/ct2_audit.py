#!/usr/bin/env python3
"""Strict nested batch/load audit after existing run_series/analyze_series validation."""
import argparse
import hashlib
import json
from pathlib import Path
from analyze_series import analyze,validate_run,stats
from ct2_series import save,artifact

def audit(config_path,receipt_path,corpus_path,kind):
    config=json.loads(config_path.read_text());receipts=json.loads(receipt_path.read_text())
    runs=config["runs"]
    if len(runs)!=7:raise ValueError("Audit expects three paired blocks and a drift control")
    pair_indices=[(0,1),(3,2),(4,5)]
    pairs=[runs[a]["id"]+":"+runs[b]["id"] for a,b in pair_indices]
    # Retain all original strict SHA/completion/order/coverage/thermal checks.
    strict=analyze(config_path,receipt_path,pairs,runs[0]["id"]+":"+runs[-1]["id"])
    raw={run["id"]:validate_run(run,receipt)[1] for run,receipt in zip(runs,receipts["runs"])}
    corpus=json.loads(corpus_path.read_text());cases={x["id"]:x for x in corpus["cases"]}
    if any(x["corpus_sha256"]!=hashlib.sha256(corpus_path.read_bytes()).hexdigest() for x in strict["runs"]):
        raise ValueError("Audit corpus differs from the measured artifact")
    details={};segments_total=sum(len(x.get("segments",[x])) for x in cases.values())
    for run in runs:
        rows=list(raw[run["id"]].values())
        for row in rows:
            case=cases[row["id"]]
            expected=case.get("segments",[case]);ids=[x["id"] for x in expected]
            outputs=row.get("segment_outputs")
            if not isinstance(outputs,list) or [x["id"] for x in outputs]!=ids:
                raise ValueError("Missing or reordered segment outputs")
            if any(type(x.get("code")) is not int or x["code"]!=0 or not x.get("output") for x in outputs):
                raise ValueError("Unsuccessful nested segment")
            groups=row.get("groups",[])
            flat=[x for group in groups for x in group["outputs"]]
            if flat!=outputs or [x for group in groups for x in group["ids"]]!=ids:
                raise ValueError("Batch grouping does not exactly preserve all segments")
            if row["output"]!="\n".join(x["output"] for x in outputs):
                raise ValueError("Document aggregate differs from full segment outputs")
            if len(row["per_item_prompt_tokens"])!=len(ids) or max(row["per_item_prompt_tokens"])>480:
                raise ValueError("Missing/invalid individual input-limit evidence")
            if sum(row["per_item_prompt_tokens"])!=row["prompt_tokens"]:
                raise ValueError("Aggregate input tokens do not reconcile")
            if type(row.get("actual_loads")) is not int or row["actual_loads"]<0:
                raise ValueError("Missing actual load counter")
            if row.get("cache_hit")!=(row["actual_loads"]==0):
                raise ValueError("Cache-hit evidence contradicts native load counter")
            delta=row["pool_after"]["total_actual_loads"]-row["pool_before"]["total_actual_loads"]
            if delta!=row["actual_loads"]:
                raise ValueError("Pool and actual per-request load counters disagree")
        loads=sum(x["actual_loads"] for x in rows)
        prep=sum(x["prepare_seconds"] for x in rows);total=sum(x["request_seconds"] for x in rows)
        loaded_prep=sum(x["prepare_seconds"] for x in rows if x["actual_loads"])
        details[run["id"]]=dict(unique_documents_or_turns=len(cases),measured_requests=len(rows),
            actual_model_loads=loads,cache_hits=sum(x["cache_hit"] for x in rows),
            total_prepare_seconds=prep,prepare_fraction_percent=100*prep/total if total else None,
            loading_request_prepare_seconds=loaded_prep,
            loading_prepare_fraction_percent=100*loaded_prep/total if total else None,
            first_complete_batch_seconds=stats([x["first_completed_batch_seconds"] for x in rows]),
            max_live_contexts=max(x["pool_after"]["live_contexts"] for x in rows),
            process_peak_footprint_bytes=max(x["memory_peak"]["footprint"] for x in rows),
            process_peak_resident_bytes=max(x["memory_peak"]["resident"] for x in rows),
            metal_allocated_peak_bytes=max(x["memory_peak"]["metal_allocated"] for x in rows))
    comparisons=[];changed_docs=set();changed_segments=set()
    for a,b in pair_indices:
        left,right=runs[a]["id"],runs[b]["id"];differences=[]
        for key,row in raw[left].items():
            other=raw[right][key]
            if row["input"]!=other["input"]:raise ValueError("Paired document inputs differ")
            if row["per_item_prompt_tokens"]!=other["per_item_prompt_tokens"]:
                raise ValueError("Token counts changed in a single-factor batch/residency comparison")
            for x,y in zip(row["segment_outputs"],other["segment_outputs"]):
                if x["output"]!=y["output"]:
                    differences.append(dict(pass_number=key[0],document=key[1],segment=x["id"],
                        baseline=x["output"],candidate=y["output"]))
                    changed_docs.add(key[1]);changed_segments.add((key[1],x["id"]))
        first_left=sum(x["first_completed_batch_seconds"] for x in raw[left].values())
        first_right=sum(x["first_completed_batch_seconds"] for x in raw[right].values())
        comparisons.append(dict(baseline=left,candidate=right,nested_differences=differences,
            first_complete_batch_sum_baseline=first_left,first_complete_batch_sum_candidate=first_right,
            first_complete_batch_delta_percent=100*(first_right/first_left-1) if first_left else None))
    result=dict(kind=kind,strict_series_status=strict["status"],config=artifact(config_path),
        receipts=artifact(receipt_path),corpus=artifact(corpus_path),auditor=artifact(Path(__file__)),
        independent_quality_cases=len(cases),unique_nested_segments=segments_total,
        interpretation="Document/turn is the independent quality unit. Nested segments and repeated passes are not independent samples.",
        changed_unique_documents=sorted(changed_docs),changed_unique_segments=[list(x) for x in sorted(changed_segments)],
        all_segment_outputs_byte_equal=not changed_segments,runs=details,pairs=comparisons,drift=strict["drift"],
        limits="First complete batch is not first token/TTS. Explicit runtime unload does not establish OS memory-pressure or app lifecycle acceptance. Process metrics are separate and non-additive.")
    return result

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config",type=Path,required=True)
    parser.add_argument("--receipts",type=Path,required=True)
    parser.add_argument("--corpus",type=Path,required=True)
    parser.add_argument("--kind",choices=("batch","residency"),required=True)
    parser.add_argument("--output",type=Path,required=True)
    args=parser.parse_args()
    if args.output.exists():raise FileExistsError(args.output)
    result=audit(args.config,args.receipts,args.corpus,args.kind)
    save(args.output,result)
    print(json.dumps(dict(output=str(args.output),all_segment_outputs_byte_equal=result["all_segment_outputs_byte_equal"])))
if __name__=="__main__":main()
