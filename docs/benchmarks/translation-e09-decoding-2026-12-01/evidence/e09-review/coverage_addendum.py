#!/usr/bin/env python3
"""Completed E09 output coverage only; stdlib, no inference, no timing disclosure."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import time

READS = {}
LIMIT = 32 * 1024 * 1024

def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def read(path):
    path = Path(path).resolve()
    if str(path) not in READS:
        require(path.is_file() and path.stat().st_size <= LIMIT, "missing or excessive evidence")
        READS[str(path)] = path.read_bytes()
    return READS[str(path)]

def load(path):
    return json.loads(read(path))

def signature(row):
    require(row.get("code") == 0 and isinstance(row.get("output"), str) and row["output"].strip(),
            "expected complete successful output")
    segments = row["segment_outputs"]
    require("\n".join(s["output"] for s in segments) == row["output"], "segment assembly")
    require(all(s["code"] == 0 and s["eos_observed"] is True for s in segments), "segment completion")
    ids = [s["generated_token_ids"] for s in segments]
    return (sha(row["output"].encode("utf-8")),
            sha(json.dumps(ids, separators=(",", ":")).encode("utf-8")))

def input_key(item):
    return (item["source"], item["target"], item["text"])

def audit(stage, audit_path):
    stage = stage.resolve()
    prior = load(audit_path)
    require(prior["status"] == "RAW_INTEGRITY_SUPPORTED" and prior["stage"] == str(stage),
            "completed integrity audit prerequisite")
    trusted = {x["path"]: x["sha256"] for x in prior["evidence_inputs"]}
    state = load(stage / "state.json")
    plan = load(stage / "predeclared-plan.json")
    require(state["status"] == "completed", "stage not completed")
    corpus = load(plan["corpus"]["path"])
    require(sha(read(plan["corpus"]["path"])) == plan["corpus"]["sha256"], "corpus SHA")
    cases = {c["id"]: c for c in corpus["cases"]}
    by_input = {}
    for case, item in cases.items():
        by_input.setdefault(input_key(item), []).append(case)
    scenarios = []
    for scenario_name, scenario in state["scenarios"].items():
        require(scenario["status"] == "completed", "scenario not completed")
        cfg = load(scenario["result"]["config"])
        receipt = load(scenario["result"]["receipts"])
        runs = cfg["runs"]
        require(len(runs) == len(receipt["runs"]) == 7, "seven blocks required")
        records = []
        raw_pins = []
        for run, rec in zip(runs, receipt["runs"]):
            raw_path = str(Path(run["result"]).resolve())
            data = read(raw_path)
            require(rec["status"] == "completed" and rec["exit_code"] == 0, "process completion")
            require(sha(data) == rec["jsonl_sha256"] == trusted[raw_path], "raw source SHA")
            rows = [json.loads(line) for line in data.splitlines() if line.strip()]
            require(rows[0]["type"] == "metadata" and rows[-1]["type"] == "completed", "raw completed")
            records.append(rows)
            raw_pins.append(dict(path=raw_path, bytes=len(data), sha256=sha(data)))
        reference = {"baseline": {}, "candidate": {}}
        paired_counts = Counter()
        for index in range(6):
            variant = "candidate" if index in (1, 2, 5) else "baseline"
            measured = [r for r in records[index] if r.get("type") == "result"
                        and r.get("phase") == "measurement"]
            require(len(measured) == len(cases), "paired corpus count")
            for row in measured:
                case = row["id"]
                require(row["input"] == cases[case], "paired input identity")
                value = signature(row)
                reference[variant].setdefault(case, {}).setdefault(value, []).append(
                    dict(run=runs[index]["id"], phase="measurement"))
                paired_counts[variant] += 1
        require(all(len(v) == len(cases) for v in reference.values()), "reference case coverage")
        extras = []
        cancelled = 0
        for index, rows in enumerate(records):
            variant = "candidate" if index in (1, 2, 5) else "baseline"
            for row in rows:
                if row.get("type") == "result":
                    phase = row["phase"]
                    if phase == "measurement":
                        if index != 6:
                            continue
                        category = "final_control"
                    elif phase == "conditioning":
                        category = "conditioning"
                    elif phase == "warmup":
                        category = "warmup"
                    else:
                        raise ValueError("unknown result phase")
                    extras.append((index, variant, category, row))
                elif row.get("type") == "validation":
                    if row["name"] == "cancel_before_prepare":
                        require(row["code"] == 2 and row["output"] == "", "cancel has public output")
                        cancelled += 1
                    elif row["name"] == "recovery_after_cancel":
                        extras.append((index, variant, "lifecycle_recovery", row))
                    elif row["name"] == "unload_reload":
                        extras.extend((index, variant, "lifecycle_" + part, row[part])
                                      for part in ("before", "after"))
                    else:
                        raise ValueError("unknown validation")
        counts = Counter()
        gaps = {}
        unmatched = {}
        covered_observations = []
        for index, variant, category, row in extras:
            counts[category] += 1
            value = signature(row)
            item = row["input"]
            if item.get("id") in cases:
                case_ids = [item["id"]]
                require(input_key(item) == input_key(cases[case_ids[0]]), "extra input identity")
            else:
                case_ids = by_input.get(input_key(item), [])
            location = dict(run=runs[index]["id"], variant=variant, category=category,
                            raw_path=raw_pins[index]["path"], input_id=item.get("id"))
            if not case_ids:
                key = (input_key(item), value, variant)
                entry = unmatched.setdefault(key, dict(input=item, output=row["output"],
                    generated_token_ids=[s["generated_token_ids"] for s in row["segment_outputs"]],
                    output_sha256=value[0], segment_token_ids_sha256=value[1],
                    variant=variant, occurrences=[]))
                entry["occurrences"].append(location)
                continue
            for case in case_ids:
                known = reference[variant][case]
                text_covered = any(v[0] == value[0] for v in known)
                tokens_covered = any(v[1] == value[1] for v in known)
                coupled_covered = value in known
                covered_observations.append(dict(case=case, variant=variant, category=category,
                    run=runs[index]["id"], output_sha256=value[0], segment_token_ids_sha256=value[1],
                    text_covered=text_covered, token_ids_covered=tokens_covered,
                    text_and_token_pair_covered=coupled_covered))
                if not coupled_covered:
                    key = (case, variant, value)
                    entry = gaps.setdefault(key, dict(case=case, cohort=cases[case]["cohort"],
                        variant=variant, input=cases[case], output=row["output"],
                        generated_token_ids=[s["generated_token_ids"] for s in row["segment_outputs"]],
                        output_sha256=value[0], segment_token_ids_sha256=value[1],
                        text_covered=text_covered, token_ids_covered=tokens_covered,
                        occurrences=[]))
                    entry["occurrences"].append(location)
        require(counts["final_control"] == len(cases)
                and counts["conditioning"] == 7 * len(cases)
                and counts["warmup"] == 14 and cancelled == 7, "scope counts")
        require(all(counts[name] == 7 for name in
                    ("lifecycle_recovery", "lifecycle_before", "lifecycle_after")), "lifecycle count")
        scenarios.append(dict(scenario=scenario_name, unique_corpus_cases=len(cases),
            paired_reference_requests=dict(paired_counts),
            additional_successful_observations=dict(counts),
            expected_empty_cancel_calls=cancelled,
            matched_case_coverage_observations=len(covered_observations),
            new_unique_text_values=sum(not x["text_covered"] for x in gaps.values()),
            new_unique_text_and_token_pairs=len(gaps),
            new_values=list(gaps.values()),
            coverage=covered_observations,
            unmatched_unique_input_output_variant_records=len(unmatched),
            unmatched_observations=sum(len(x["occurrences"]) for x in unmatched.values()),
            unmatched_records=list(unmatched.values()),
            raw_pins=raw_pins))
    return dict(phase=plan["phase"], stage=str(stage), integrity_audit=str(Path(audit_path).resolve()),
        integrity_audit_sha256=sha(read(audit_path)), scenarios=scenarios,
        new_unique_text_values=sum(x["new_unique_text_values"] for x in scenarios),
        new_unique_text_and_token_pairs=sum(x["new_unique_text_and_token_pairs"] for x in scenarios))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage", action="append", required=True, type=Path)
    parser.add_argument("--audit", action="append", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    require(len(args.stage) == len(args.audit) and not args.output.exists(), "arguments/output")
    reports = [audit(stage, prior) for stage, prior in zip(args.stage, args.audit)]
    gaps = sum(x["new_unique_text_and_token_pairs"] for x in reports)
    result = dict(schema=1, created_unix=time.time(),
        status="COVERAGE_GAPS_RETAINED" if gaps else "PAIRED_OUTPUT_COVERAGE_SUPPORTED",
        stages=reports, semantic_quality="NOT_ASSESSED", timing_metrics="NOT_READ_OR_RECOMPUTED",
        scope="Complete UTF-8 output and generated segment token IDs for the same case/variant, compared with three paired measured observations. Final control, every conditioning request, any warmup with identical source/target/text, and successful lifecycle requests are checked separately.",
        limitations=[
            "This is an output-coverage supplement, not a semantic review or timing/profile decision.",
            "Unmatched route warmups are distinct inputs, retained here and in the original JSONL; they are not additional variants of a corpus case.",
            "Expected code2 cancellation has empty public output and is counted separately.",
            "Within-paired output variants remain in the original packet/audit; this supplement only finds values missing from those paired references.",
            "No runtime/model imports, inference, build, source modifications or live weight/runtime hashing."],
        auditor_sha256=sha(Path(__file__).read_bytes()),
        evidence_inputs=[dict(path=p, bytes=len(raw), sha256=sha(raw))
                         for p, raw in sorted(READS.items())])
    with args.output.open("x") as stream:
        stream.write(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False) + "\n")
    print(json.dumps(dict(status=result["status"],
        phases=[dict(phase=x["phase"], new_unique_text_values=x["new_unique_text_values"],
                     new_unique_text_and_token_pairs=x["new_unique_text_and_token_pairs"])
                for x in reports], output=str(args.output.resolve()), sha256=sha(args.output.read_bytes()))))

if __name__ == "__main__":
    main()
