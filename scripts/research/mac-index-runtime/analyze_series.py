#!/usr/bin/env python3
"""Analyze completed Kat benchmark receipts and JSONL, using only the stdlib.

Input files are read once and SHA-256 checked against final run_series receipts.
No inference, model imports, downloads, raw-result writes or automatic case
exclusions. The sole special scope is mtp-synthetic_long_ru, reported separately.
--pair BASE:CANDIDATE may repeat; --drift FIRST:LAST checks a same-variant control.
Quantiles use nearest rank ceil(p*n), including p50 (not averaged middle values).
"""
import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path
import statistics
import time

STRESS_ID = "mtp-synthetic_long_ru"
FINAL = {"completed", "completed_with_skips"}
COMPONENTS = ("count_seconds", "prepare_seconds", "run_seconds",
              "first_token_seconds", "first_useful_seconds")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def reject_constant(value):
    raise ValueError("Nonfinite JSON constant: " + value)


def decode(data):
    return json.loads(data, parse_constant=reject_constant)


def number(value, where):
    if type(value) not in (int, float) or not math.isfinite(value) or value < 0:
        raise ValueError("Missing/invalid nonnegative number: " + where)
    return value


def stats(values):
    ordered = sorted(values)
    n = len(ordered)
    return dict(n=n, sum=math.fsum(ordered) if n else None,
                mean=statistics.fmean(ordered) if n else None,
                p50=ordered[math.ceil(0.50 * n) - 1] if n else None,
                p95=ordered[math.ceil(0.95 * n) - 1] if n else None,
                min=ordered[0] if n else None, max=ordered[-1] if n else None)


def descriptive(values):
    return dict(n=len(values), values=values,
                mean=statistics.fmean(values) if values else None,
                min=min(values) if values else None, max=max(values) if values else None,
                interpretation="descriptive observed blocks; no confidence interval")


def corpus_hash(metadata):
    return metadata.get("corpus_sha256") or metadata.get("artifacts", {}).get("corpus", {}).get("sha256")


def memory_summary(rows):
    peaks = {}
    for row in rows:
        for key, value in row.get("memory_peak", {}).items():
            value = number(value, "memory_peak." + key)
            peaks[key] = max(peaks.get(key, 0), value)
    footprint = peaks.get("footprint")
    return dict(sampled_peak_by_metric=peaks,
                process_footprint_sampled_peak_bytes=footprint,
                process_footprint_sampled_peak_mib=footprint / (1024 ** 2) if footprint is not None else None,
                scope="successful measured requests; sampled process memory, not whole-app memory",
                note="Sampling may miss brief peaks; process RSS high-water is lifetime; do not add Metal/RSS/footprint.")


def scope_summary(rows, expected_ids, passes, time_key):
    expected_ids = set(expected_ids)
    selected = [r for r in rows if r["id"] in expected_ids]
    successes = [r for r in selected if r["type"] == "result"]
    skipped = [r for r in selected if r["type"] == "skipped"]
    components = {}
    for key in COMPONENTS:
        values = [r[key] for r in successes if r.get(key) is not None]
        if values:
            components[key] = dict(stats(values), missing=len(successes) - len(values))
    expected = len(expected_ids) * passes
    return dict(expected_cases_per_pass=len(expected_ids), expected_requests=expected,
                successful_requests=len(successes), skipped_requests=len(skipped),
                complete=len(successes) == expected and not skipped,
                latency=dict(stats([r[time_key] for r in successes]), time_key=time_key),
                components=components, memory=memory_summary(successes))


def seed_proof(metadata, run, orders):
    declared = metadata.get("measured_orders")
    if declared is not None:
        if not isinstance(declared, list) or len(declared) != len(orders):
            raise ValueError(run["id"] + ": invalid measured_orders")
        values = []
        for entry, observed in zip(declared, orders):
            if type(entry.get("seed")) is not int or entry.get("ids") != observed:
                raise ValueError(run["id"] + ": metadata order does not match JSONL")
            values.append(entry["seed"])
        return dict(kind="per_pass_seed", values=values)
    if type(metadata.get("order_seed")) is int:
        return dict(kind="declared_base_seed", values=[metadata["order_seed"]])
    argv = run.get("argv", [])
    positions = [i for i, value in enumerate(argv) if value == "--order-seed"]
    if len(positions) == 1 and positions[0] + 1 < len(argv):
        return dict(kind="schedule_seed_only", values=[int(argv[positions[0] + 1])])
    return dict(kind="unrecorded", values=None)


def validate_run(run, receipt):
    identifier = run["id"]
    expected_ids = run.get("expected_ids")
    passes = run.get("expected_passes", 1)
    if (not isinstance(expected_ids, list) or not expected_ids
            or any(not isinstance(x, str) or not x for x in expected_ids)
            or len(set(expected_ids)) != len(expected_ids)
            or type(passes) is not int or passes < 1):
        raise ValueError(identifier + ": invalid expected_ids/passes")
    if (receipt.get("status") not in FINAL or type(receipt.get("exit_code")) is not int
            or receipt["exit_code"] != 0):
        raise ValueError(identifier + ": receipt is not successfully completed")
    path = Path(run["result"])
    if not path.is_absolute() or path.resolve() != Path(receipt.get("result", "")).resolve():
        raise ValueError(identifier + ": receipt result path mismatch")
    raw = path.read_bytes()
    actual_sha = digest(raw)
    if receipt.get("jsonl_sha256") != actual_sha:
        raise ValueError(identifier + ": JSONL SHA-256 mismatch")
    rows = [decode(line) for line in raw.splitlines() if line.strip()]
    if (not rows or any(not isinstance(row, dict) for row in rows)
            or rows[-1].get("type") != "completed"
            or sum(r.get("type") == "completed" for r in rows) != 1
            or any(r.get("type") == "failed" for r in rows)):
        raise ValueError(identifier + ": invalid completion records")
    metadata_rows = [r for r in rows if r.get("type") == "metadata"]
    if len(metadata_rows) != 1 or rows[0] is not metadata_rows[0]:
        raise ValueError(identifier + ": require exactly one initial metadata record")
    metadata = metadata_rows[0]
    if metadata.get("repeats") is not None and (type(metadata["repeats"]) is not int or metadata["repeats"] != passes):
        raise ValueError(identifier + ": metadata repeat count mismatch")
    if metadata.get("case_ids") is not None and set(metadata["case_ids"]) != set(expected_ids):
        raise ValueError(identifier + ": metadata case IDs mismatch")
    checks = [r for r in rows if r.get("type") in ("check", "validation")]
    if any(r.get("passed") is not True for r in checks):
        raise ValueError(identifier + ": functional validation failed")
    time_key = run.get("time_key") or {
        "mlx": "total_seconds", "gguf": "total_seconds",
        "cpu": "request_seconds", "mps": "request_seconds",
    }.get(metadata.get("engine"))
    if time_key not in ("total_seconds", "request_seconds"):
        raise ValueError(identifier + ": require an explicit full-request time_key")
    allowed_skips = run.get("allowed_skips", {})
    if not isinstance(allowed_skips, dict) or set(allowed_skips) - set(expected_ids):
        raise ValueError(identifier + ": invalid skip allowlist")
    accounted, warm = [], []
    for row in rows:
        if row.get("type") not in ("result", "skipped"):
            continue
        if type(row.get("warmup")) is not bool or type(row.get("pass_number")) is not int:
            raise ValueError(identifier + ": ambiguous warmup/pass metadata")
        if row["warmup"]:
            if row["pass_number"] != 0 or row["type"] != "result":
                raise ValueError(identifier + ": unsuccessful/mislabeled warmup")
            warm.append(row)
        else:
            if row["pass_number"] < 1:
                raise ValueError(identifier + ": measured request has no positive pass number")
            accounted.append(row)
        if row.get("thermal_valid") is not True:
            raise ValueError(identifier + ": thermally invalid request")
        memory = row.get("memory_peak")
        if not isinstance(memory, dict) or number(memory.get("thermal"), "thermal") >= 2:
            raise ValueError(identifier + ": missing/unsafe thermal evidence")
        number(memory.get("footprint"), "memory_peak.footprint")
        if row["type"] == "result":
            if (type(row.get("code")) is not int or row["code"] != 0
                    or not isinstance(row.get("output"), str) or not row["output"].strip()):
                raise ValueError(identifier + ": unsuccessful measured output")
            if row.get("include_in_performance") is False and not row["warmup"]:
                raise ValueError(identifier + ": successful row excluded by benchmark")
            number(row.get(time_key), time_key)
            for key in COMPONENTS:
                if row.get(key) is not None:
                    number(row[key], key)
            output_sha = digest(row["output"].encode("utf-8"))
            if row.get("output_sha256") is not None and row["output_sha256"] != output_sha:
                raise ValueError(identifier + ": recorded output SHA-256 mismatch")
        else:
            evidence = allowed_skips.get(row.get("id"), {})
            count = row.get("prompt_tokens")
            minimum = evidence.get("min_prompt_tokens")
            if (row.get("reason") != "input_limit" or evidence.get("reason") != "input_limit"
                    or type(count) is not int or type(minimum) is not int
                    or minimum < 1 or count < minimum or type(row.get("code")) is not int or row["code"] != 1):
                raise ValueError(identifier + ": unexpected/unproven skipped request")
    keys = [(r["pass_number"], r.get("id")) for r in accounted]
    expected = {(n, case) for n in range(1, passes + 1) for case in expected_ids}
    if len(keys) != len(set(keys)) or set(keys) != expected:
        raise ValueError(identifier + ": missing, duplicate or unexpected IDs/passes")
    measured = [r for r in accounted if r["type"] == "result"]
    skipped = [r for r in accounted if r["type"] == "skipped"]
    if not measured:
        raise ValueError(identifier + ": no successful measured requests")
    if receipt.get("measured_results") != len(measured) or receipt.get("skipped_results") != len(skipped):
        raise ValueError(identifier + ": receipt result counts mismatch")
    wanted_status = "completed_with_skips" if skipped else "completed"
    if receipt["status"] != wanted_status:
        raise ValueError(identifier + ": receipt skip status mismatch")
    orders = [[r["id"] for r in accounted if r["pass_number"] == n] for n in range(1, passes + 1)]
    seed = seed_proof(metadata, run, orders)
    ordinary_ids = [x for x in expected_ids if x != STRESS_ID]
    stress_ids = [x for x in expected_ids if x == STRESS_ID]

    def scopes(selected, repetitions):
        return {name: scope_summary(selected, ids, repetitions, time_key)
                for name, ids in (("all", expected_ids), ("ordinary", ordinary_ids), ("stress", stress_ids))}

    blocks = [dict(run_id=identifier, pass_number=n,
                   scopes=scopes([r for r in accounted if r["pass_number"] == n], 1))
              for n in range(1, passes + 1)]
    output_hashes = {}
    for case in expected_ids:
        records = []
        for row in sorted((r for r in accounted if r["id"] == case), key=lambda r: r["pass_number"]):
            entry = dict(pass_number=row["pass_number"], status=row["type"])
            if row["type"] == "result":
                encoded = row["output"].encode("utf-8")
                entry.update(sha256=digest(encoded), utf8_bytes=len(encoded), characters=len(row["output"]))
            else:
                entry.update(reason=row["reason"], prompt_tokens=row["prompt_tokens"])
            records.append(entry)
        hashes = sorted({r["sha256"] for r in records if "sha256" in r})
        output_hashes[case] = dict(passes=records, distinct_successful_hashes=hashes,
                                   all_passes_byte_equal=len(hashes) == 1 and all("sha256" in r for r in records))
    summary = dict(id=identifier, variant=run.get("variant") or identifier,
                   result=str(path.resolve()), jsonl_sha256=actual_sha, receipt_status=receipt["status"],
                   engine=metadata.get("engine"), time_key=time_key,
                   expected_ids=expected_ids, expected_passes=passes, corpus_sha256=corpus_hash(metadata),
                   order_seed=seed, observed_orders=orders,
                   measured_count=len(measured), skipped_count=len(skipped), warmup_count=len(warm),
                   scopes=scopes(accounted, passes), blocks=blocks, memory=memory_summary(measured),
                   thermal=dict(max_measured=max(r["memory_peak"]["thermal"] for r in accounted),
                                valid_measured=len(accounted), invalid_measured=0,
                                max_warmup=max((r["memory_peak"]["thermal"] for r in warm), default=None)),
                   codes=dict(measured=dict(Counter(str(r.get("code")) for r in accounted)),
                              warmup=dict(Counter(str(r.get("code")) for r in warm)),
                              checks=dict(Counter(str(r["code"]) for r in checks if "code" in r))),
                   skipped=[dict(id=r["id"], pass_number=r["pass_number"], reason=r["reason"],
                                 prompt_tokens=r["prompt_tokens"]) for r in skipped],
                   output_hashes=output_hashes,
                   timing_origin=metadata.get("timing_origin") or metadata.get("timing_scope"),
                   functional_checks=[dict(name=r.get("name") or r.get("check"), passed=r["passed"])
                                      for r in checks],
                   load_records=[r for r in rows if r.get("type") == "loaded"])
    return summary, {(r["pass_number"], r["id"]): r for r in accounted}


def latency_comparison(before, after, keys, time_key):
    if not keys:
        return dict(available=False, reason="empty subset", requests=0)
    if any(before[k]["type"] != "result" or after[k]["type"] != "result" for k in keys):
        return dict(available=False, reason="subset contains skipped requests", requests=len(keys))
    old = math.fsum(before[k][time_key] for k in keys)
    new = math.fsum(after[k][time_key] for k in keys)
    return dict(available=True, requests=len(keys), baseline_sum_seconds=old, candidate_sum_seconds=new,
                delta_seconds=new - old, delta_percent=(new / old - 1) * 100 if old > 0 else None,
                percent_formula="100 * (candidate_sum / baseline_sum - 1); negative is faster")


def compare(specification, runs, raw, drift=False):
    names = specification.split(":")
    if len(names) != 2 or names[0] == names[1] or any(x not in runs for x in names):
        raise ValueError("Expected two different known run IDs: " + specification)
    first, last = names
    a, b = runs[first], runs[last]
    if set(a["expected_ids"]) != set(b["expected_ids"]) or a["expected_passes"] != b["expected_passes"]:
        raise ValueError(specification + ": expected IDs/passes differ")
    if not a["corpus_sha256"] or a["corpus_sha256"] != b["corpus_sha256"]:
        raise ValueError(specification + ": missing/different corpus hash")
    if a["time_key"] != b["time_key"]:
        raise ValueError(specification + ": elapsed-time definitions differ")
    if a["order_seed"]["values"] is None or a["order_seed"] != b["order_seed"]:
        raise ValueError(specification + ": missing/different order seed evidence")
    if a["observed_orders"] != b["observed_orders"]:
        raise ValueError(specification + ": actual case orders differ")
    if drift and a["variant"] != b["variant"]:
        raise ValueError(specification + ": drift requires the same variant")
    before, after = raw[first], raw[last]
    keys = sorted(before)
    ordinary = [k for k in keys if k[1] != STRESS_ID]
    stress = [k for k in keys if k[1] == STRESS_ID]
    equal, changed, uncompared = [], [], []
    for key in keys:
        if before[key]["type"] != "result" or after[key]["type"] != "result":
            uncompared.append(key)
        elif before[key]["output"].encode("utf-8") == after[key]["output"].encode("utf-8"):
            equal.append(key)
        else:
            changed.append(key)
    matched_ordinary = [k for k in equal if k[1] != STRESS_ID]

    def labels(subset):
        return [dict(pass_number=n, id=case) for n, case in subset]

    return dict(kind="drift" if drift else "pair", baseline=first, candidate=last,
                baseline_variant=a["variant"], candidate_variant=b["variant"],
                time_key=a["time_key"], corpus_sha256=a["corpus_sha256"],
                expected_ids=a["expected_ids"], expected_passes=a["expected_passes"],
                identity_checks=dict(expected_ids=True, expected_passes=True, corpus_hash=True,
                                     order_seed=True, actual_order=True),
                ordinary_full=latency_comparison(before, after, ordinary, a["time_key"]),
                ordinary_exact_output_subset=latency_comparison(before, after, matched_ordinary, a["time_key"]),
                stress=latency_comparison(before, after, stress, a["time_key"]),
                outputs=dict(byte_equal=len(equal), byte_different=len(changed), not_compared=len(uncompared),
                             ordinary_byte_equal=len(matched_ordinary),
                             ordinary_byte_different=sum(k[1] != STRESS_ID for k in changed),
                             equal=labels(equal), changed=labels(changed), not_compared_cases=labels(uncompared)),
                note="Exact-output subset is selected after outputs; descriptive control, not a quality score or substitute for the full ordinary set.")


def group_summaries(runs):
    groups = {}
    for run in runs:
        signature = (run["variant"], run["engine"], run["time_key"], run["corpus_sha256"],
                     tuple(sorted(run["expected_ids"])))
        group = groups.setdefault(signature, dict(variant=run["variant"], engine=run["engine"], time_key=run["time_key"],
                                                   corpus_sha256=run["corpus_sha256"],
                                                   expected_ids=run["expected_ids"], blocks=[]))
        group["blocks"].extend(run["blocks"])
    for group in groups.values():
        group["scope_block_sums"] = {}
        for name in ("all", "ordinary", "stress"):
            included, excluded = [], []
            for block in group["blocks"]:
                scope = block["scopes"][name]
                if scope["complete"] and scope["successful_requests"] > 0:
                    included.append(scope["latency"]["sum"])
                else:
                    excluded.append(dict(run_id=block["run_id"], pass_number=block["pass_number"],
                                         reason="empty or incomplete scope"))
            group["scope_block_sums"][name] = dict(descriptive(included), excluded_blocks=excluded)
        group["note"] = "One block is one measured pass; includes scheduled drift controls. Repeats within one process are not independent device samples."
    return list(groups.values())


def analyze(config_path, receipts_path, pairs=(), drift=None):
    config_bytes, receipt_bytes = config_path.read_bytes(), receipts_path.read_bytes()
    config, state = decode(config_bytes), decode(receipt_bytes)
    if state.get("status") not in FINAL:
        raise ValueError("Series receipt is not final/completed")
    if state.get("config_sha256") != digest(config_bytes):
        raise ValueError("Configuration SHA-256 does not match the final receipt; use the original schedule file")
    scheduled, receipts = config.get("runs"), state.get("runs")
    if not isinstance(scheduled, list) or not scheduled or not isinstance(receipts, list):
        raise ValueError("Invalid schedule/receipt runs")
    ids = [r["id"] for r in scheduled]
    receipt_ids = [r["id"] for r in receipts]
    if len(set(ids)) != len(ids) or ids != receipt_ids:
        raise ValueError("Missing, duplicate, reordered or unexpected receipts")
    if len({str(Path(r["result"]).resolve()) for r in scheduled}) != len(scheduled):
        raise ValueError("Duplicate JSONL result paths")
    summaries, raw = [], {}
    for run, receipt in zip(scheduled, receipts):
        summary, rows = validate_run(run, receipt)
        summaries.append(summary)
        raw[run["id"]] = rows
    wanted_status = "completed_with_skips" if any(r["skipped_count"] for r in summaries) else "completed"
    if state["status"] != wanted_status:
        raise ValueError("Series skip status mismatch")
    indexed = {r["id"]: r for r in summaries}
    if len(set(pairs)) != len(pairs):
        raise ValueError("Duplicate pair specifications would double-weight observed blocks")
    pair_results = [compare(pair, indexed, raw) for pair in pairs]
    drift_result = compare(drift, indexed, raw, drift=True) if drift else None
    pair_groups = {}
    for pair in pair_results:
        key = (pair["baseline_variant"], pair["candidate_variant"], pair["time_key"], pair["corpus_sha256"],
               tuple(sorted(pair["expected_ids"])), pair["expected_passes"])
        group = pair_groups.setdefault(key, dict(baseline_variant=key[0], candidate_variant=key[1],
                                                time_key=key[2], corpus_sha256=key[3],
                                                expected_ids=pair["expected_ids"], expected_passes=key[5], pairs=[]))
        group["pairs"].append(dict(baseline=pair["baseline"], candidate=pair["candidate"],
                                   ordinary_full=pair["ordinary_full"],
                                   ordinary_exact_output_subset=pair["ordinary_exact_output_subset"]))
    for group in pair_groups.values():
        for scope in ("ordinary_full", "ordinary_exact_output_subset"):
            values = [p[scope]["delta_percent"] for p in group["pairs"]
                      if p[scope].get("available") and p[scope].get("delta_percent") is not None]
            group[scope + "_delta_percent"] = descriptive(values)
            for field in ("baseline_sum_seconds", "candidate_sum_seconds"):
                group[scope + "_" + field] = descriptive([p[scope][field] for p in group["pairs"]
                                                        if p[scope].get("available")])
    return dict(schema_version=1, generated_unix=time.time(), status="verified_completed_series",
                config=dict(path=str(config_path.resolve()), sha256=digest(config_bytes)),
                receipts=dict(path=str(receipts_path.resolve()), sha256=digest(receipt_bytes)),
                analyzer_sha256=digest(Path(__file__).read_bytes()),
                quantile_method="nearest rank: sorted[ceil(p*n)-1]; p50 is not averaged for even n; p95 is descriptive",
                scopes=dict(ordinary="all expected case IDs except " + STRESS_ID, stress=STRESS_ID),
                outputs_policy="Full translations remain unchanged in raw JSONL. Summary contains exact UTF-8 output hashes and locations; no truncation/normalization.",
                statistics_policy="Warmups and functional checks excluded. Means/ranges describe observed blocks; no CI, causal claim or translation-quality score.",
                runs=summaries, groups=group_summaries(summaries), pairs=pair_results,
                pair_groups=list(pair_groups.values()), drift=drift_result)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--receipts", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--pair", action="append", default=[], metavar="BASE:CANDIDATE")
    parser.add_argument("--drift", metavar="FIRST:LAST")
    args = parser.parse_args(argv)
    result = analyze(args.config, args.receipts, args.pair, args.drift)
    serialized = json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False) + "\n"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("x", encoding="utf-8", newline="") as stream:
        stream.write(serialized)
    print(json.dumps(dict(output=str(args.output.resolve()), bytes=len(serialized.encode("utf-8")),
                          sha256=digest(serialized.encode("utf-8")), runs=len(result["runs"]))))


if __name__ == "__main__":
    main()
