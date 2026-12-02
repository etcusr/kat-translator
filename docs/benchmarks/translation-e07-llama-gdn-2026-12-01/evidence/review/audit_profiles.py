#!/usr/bin/env python3
"""Read only completed E07 profile evidence. stdlib only; no model/runtime imports or binary hashes."""
import argparse
import collections
import hashlib
import json
import pathlib
import time

P = pathlib.Path
ROOT = P("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
ORDER = ["baseline-nomtp", "baseline-nomtp-trace", "baseline-mtp-trace", "baseline-mtp",
         "candidate-nomtp", "candidate-nomtp-trace", "candidate-mtp-trace", "candidate-mtp"]
MAX_EVIDENCE_BYTES = 16 * 1024 * 1024


def read_small(path):
    path = P(path)
    if not path.is_file() or path.stat().st_size > MAX_EVIDENCE_BYTES:
        raise ValueError("Expected bounded text evidence: " + str(path))
    data = path.read_bytes()
    return data, dict(path=str(path), bytes=len(data), sha256=hashlib.sha256(data).hexdigest())


def json_file(path):
    data, record = read_small(path)
    return json.loads(data), record


def write_new(path, value):
    with P(path).open("x") as stream:
        stream.write(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n")


def profile(label, rows, record, command, plan, pins, source_sha):
    errors = []
    def check(ok, message):
        if not ok:
            errors.append(message)
    check(bool(rows) and rows[0].get("type") == "metadata", "Missing first metadata")
    meta = rows[0]
    terminal = rows[-1]
    suite = "full" if label.endswith("-trace") else "basic"
    check(meta.get("suite") == suite and meta.get("label") == "e07-" + label, "Profile/suite mismatch")
    check(meta.get("host_cpu") == "Apple M1 Max", "Unexpected measured host")
    check(meta.get("corpus") == plan["functional_cases"], "Frozen ordinary corpus mismatch")
    check(meta.get("model_sha256") == pins["model"]["sha256"] and
          meta.get("model_bytes") == pins["model"]["bytes"], "Model metadata pin mismatch")
    script_pin = next(x for x in pins["source_artifacts"] if P(x["path"]).name == "llama_state_smoke.py")
    check(meta.get("script_sha256") == script_pin["sha256"], "Smoke script metadata pin mismatch")
    check(meta.get("metrics_sha256") == pins["metrics"]["sha256"], "Metrics metadata pin mismatch")
    cases = [row for row in rows if row.get("type") == "case"]
    checks = [row for row in rows if row.get("type") == "check"]
    check(len({x["name"] for x in checks}) == len(checks), "Duplicated named checks")
    by_check = {x["name"]: x for x in checks}
    by_case = {x["id"]: x for x in cases}
    result_rows = [row for row in rows if "code" in row]
    for row in result_rows:
        output = row.get("output")
        check(isinstance(output, str), "Missing full output")
        if isinstance(output, str):
            check(hashlib.sha256(output.encode()).hexdigest() == row.get("output_sha256"), "Output SHA mismatch")
        check(row.get("watchdog_triggered") is False, "Watchdog triggered")
        check(row.get("partial_changed_after_return") is False, "Late partial change")
        if row.get("code") in (1, 2):
            check(output == "", "Limit/cancellation returned nonempty final C output")
        peak = row.get("memory_peak", {})
        before, after = row.get("metrics_before", {}), row.get("metrics_after", {})
        for key in ("footprint", "resident", "resident_process_peak", "thermal", "metal_allocated"):
            check(key in peak and key in before and key in after, "Missing diagnostic metric")
            if key in peak and key in before and key in after:
                check(peak[key] >= max(before[key], after[key]), "Recorded peak smaller than a boundary sample")
        check(peak.get("thermal") in (0, 1), "Serious/critical or missing thermal state")
    successful_completion = terminal.get("type") == "completed" and terminal.get("passed") is True
    if successful_completion:
        check(command.get("exit_code") == 0, "Completed PASS has nonzero process exit")
        check(terminal.get("failures") == [], "Completed profile lists failed checks")
        check(len(cases) == len(plan["functional_cases"]) == 8 and
              [x["id"] for x in cases] == [x["id"] for x in plan["functional_cases"]], "Ordinary count/order mismatch")
        check(all(x.get("code") == 0 and bool(x.get("output")) for x in cases), "Ordinary response failed")
        check(all(x.get("passed") is True for x in checks), "A named functional check failed")
        check(len(checks) == (28 if suite == "full" else 19), "Unexpected functional check count")
        for item in plan["functional_cases"]:
            row = by_case.get(item["id"], {})
            check(all(row.get(k) == v for k, v in item.items()), "Ordinary input changed")
        for name in ("cancel-before", "pre-cancel-before-input-validation"):
            row = by_check.get(name, {})
            check(row.get("code") == 2 and row.get("output") == "" and row.get("cancel_reason") == "before"
                  and row.get("cancel_requested_seconds") == 0.0, "Pre-cancel proof missing")
        row = by_check.get("cancel-partial", {})
        first, cancelled = row.get("first_polled_partial_seconds"), row.get("cancel_requested_seconds")
        check(row.get("code") == 2 and row.get("cancel_reason") == "partial" and
              isinstance(first, (int, float)) and isinstance(cancelled, (int, float)) and first <= cancelled,
              "Observed partial cancellation proof missing")
        first_case = plan["functional_cases"][0]
        short_reference = by_case[first_case["id"]]["output"]
        for row in checks:
            if row["name"].startswith(("same-input-recovery", "recovery-", "short-reuse-")):
                check(row.get("code") == 0 and bool(row.get("output")), "Recovery response unsuccessful")
                if row["name"] not in ("same-input-recovery-prefill", "same-input-recovery-partial") or suite == "basic":
                    check(row.get("output") == short_reference, "Short same-profile recovery changed full response")
    references = [row for row in rows if row.get("type") == "reference" and row.get("id") == "fresh-long"]
    long_record = None
    natural = [row for row in rows if row.get("type") == "coverage" and row.get("name") == "natural_context_boundary"]
    natural_info = dict(status="not_requested", covered=False)
    if suite == "full" and successful_completion:
        check(len(references) == 1, "Missing/ambiguous fresh long reference")
        if references:
            long_record = references[0]
            check(long_record.get("code") == 0 and bool(long_record.get("output")), "Fresh long reference failed")
            check(long_record.get("text") == meta["lifecycle_fixtures"]["long_text"] and
                  long_record.get("target") == meta["lifecycle_fixtures"]["long_target"], "Long input metadata changed")
            shapes = [row for row in rows if row.get("type") == "fixture_shape"]
            check(len(shapes) == 1 and 512 < shapes[0].get("prompt_tokens", 0) <= 1152, "Long fixture token range not established")
            for name in ("same-input-recovery-prefill", "same-input-recovery-partial"):
                row = by_check.get(name, {})
                check(row.get("code") == 0 and row.get("output") == long_record["output"] and
                      row.get("input_text") == long_record["text"] and row.get("input_target") == long_record["target"] and
                      row.get("reference_id") == "fresh-long", "Full same-input long recovery differs from fresh reference")
        row = by_check.get("cancel-after-observed-prefill-batch", {})
        trace = row.get("trace", {})
        check(row.get("code") == 2 and row.get("cancel_reason") == "observed_prefill_batch" and
              trace.get("prefill_batches") == trace.get("prefill_cancelled") == 1, "Observed prefill-batch cancel proof missing")
        guard = by_check.get("explicit-output-budget-guard", {})
        trace = guard.get("trace", {})
        check(guard.get("code") == 1 and trace.get("configured_output_budget") == trace.get("effective_budget") == 4
              and trace.get("budget_hits") == 1, "Explicit four-token guard missing")
        duplicate = [row for row in rows if row.get("type") == "guard_result"]
        check(len(duplicate) == 1 and all(duplicate[0].get(k) == guard.get(k)
              for k in ("code", "output", "output_sha256", "seconds", "trace")), "Guard duplicate record mismatch")
        # guard_result and its named check describe one invocation, not two.
        check(len(natural) == 1, "Missing/ambiguous natural context observation")
        if natural:
            n = natural[0]; t = n.get("trace", {}); tokens = n.get("prompt_tokens")
            covered = (n.get("status") == "observed_native_context_budget" and
                       isinstance(tokens, int) and 0 < tokens <= 1536 and
                       n.get("code") == 1 and n.get("output") == "" and
                       n.get("watchdog_triggered") is False and
                       t.get("configured_output_budget") == 0 and
                       t.get("effective_budget") == 2048 - tokens and t.get("budget_hits") == 1)
            natural_info = dict(status=n.get("status"), covered=covered, prompt_tokens=tokens,
                                effective_budget=t.get("effective_budget"), configured_output_budget=t.get("configured_output_budget"),
                                budget_hits=t.get("budget_hits"), full_observation=n)
    primary_calls = [row for row in result_rows if row["type"] != "guard_result"]
    # Preserve complete rows, including full text and stable partial snapshots.
    return dict(schema="kat.e07.profile-raw-audit.v1", profile=label, terminal=terminal,
                status="PASS" if successful_completion and not errors else (
                    "FIXTURE_INSUFFICIENT" if terminal.get("type") == "blocked" else "FAIL_OR_INCOMPLETE"),
                errors=errors, source=record, auditor_sha256=source_sha, command=command,
                metadata=meta, named_checks=len(checks), ordinary_cases=len(cases),
                native_call_records=len(primary_calls), native_return_codes=dict(collections.Counter(
                    str(row["code"]) for row in primary_calls)),
                duplicate_guard_result_records_excluded_from_call_count=sum(row["type"] == "guard_result" for row in result_rows),
                full_output_records=result_rows, ordinary=cases, fresh_long=long_record,
                natural_context=natural_info,
                limits=["Functional seconds are diagnostics, not paired speed evidence.",
                        "Prefill cancellation is observed between successful prefill batches, not inside a GPU kernel.",
                        "Cancellation/limit final C output is empty; a stable separate partial snapshot can remain. No late change was observed during the two post-return checks.",
                        "Natural context attribution uses the unchanged 2048-token guard; the separate four-token diagnostic override is not that coverage.",
                        "Memory values are sampled harness-process diagnostics; footprint/RSS/Metal/process-lifetime peaks are separate.",
                        "Weights and runtime binaries are not read or rehashed by this reviewer. Existing run metadata pins are retained.",
                        "This review is not blinded; it preserves evidence and compares full responses."])


def comparisons(profiles):
    result = []
    definitions = [(v + "-nomtp", v + "-mtp", "target_only_vs_mtp2") for v in ("baseline", "candidate")]
    definitions += [("baseline-" + kind, "candidate-" + kind, "runtime_change") for kind in ("nomtp", "mtp")]
    definitions += [(v + "-" + kind, v + "-" + kind + "-trace", "ordinary_vs_trace")
                    for v in ("baseline", "candidate") for kind in ("nomtp", "mtp")]
    for left, right, purpose in definitions:
        if left not in profiles or right not in profiles:
            continue
        a, b = profiles[left], profiles[right]
        am, bm = {x["id"]: x for x in a["ordinary"]}, {x["id"]: x for x in b["ordinary"]}
        for case in sorted(set(am) & set(bm)):
            x, y = am[case], bm[case]
            result.append(dict(purpose=purpose, left=left, right=right, id=case,
                               input=dict(id=case, text=x["text"], target=x["target"]),
                               equal=x["output"] == y["output"],
                               left_full_output=x["output"], right_full_output=y["output"]))
    long_pairs = [(v + "-nomtp-trace", v + "-mtp-trace", "long_target_only_vs_mtp2") for v in ("baseline", "candidate")]
    long_pairs += [("baseline-" + kind + "-trace", "candidate-" + kind + "-trace", "long_runtime_change")
                   for kind in ("nomtp", "mtp")]
    for left, right, purpose in long_pairs:
        if left not in profiles or right not in profiles:
            continue
        a, b = profiles[left]["fresh_long"], profiles[right]["fresh_long"]
        if a is None or b is None:
            continue
        result.append(dict(purpose=purpose, left=left, right=right, id="fresh-long",
                           input=dict(text=a["text"], target=a["target"]), inputs_equal=a["text"] == b["text"] and a["target"] == b["target"],
                           equal=a["output"] == b["output"], left_full_output=a["output"], right_full_output=b["output"]))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--experiment", type=P, default=BASE / "e07")
    parser.add_argument("--output", type=P, default=BASE / "e07-review")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    state, _ = json_file(args.experiment / "state.json")
    plan, plan_record = json_file(args.experiment / "predeclared-plan.json")
    pins, pin_record = json_file(args.experiment / "input-pins.json")
    source_sha = hashlib.sha256(P(__file__).read_bytes()).hexdigest()
    commands = {c["name"]: c for c in state["commands"]}
    profiles = {}
    newly_reviewed = []
    for label in ORDER:
        command = commands.get("smoke-" + label)
        if command is None or "exit_code" not in command:
            continue
        path = args.experiment / ("smoke-" + label + ".jsonl")
        data, record = read_small(path)
        rows = [json.loads(line) for line in data.decode().splitlines() if line.strip()]
        if not rows or rows[-1].get("type") not in ("completed", "failed", "blocked"):
            continue
        destination = args.output / ("profile-" + label + ".json")
        if destination.exists():
            prior, _ = json_file(destination)
            if prior["source"] != record:
                raise RuntimeError("Completed raw profile changed after review: " + label)
            profiles[label] = prior
        else:
            report = profile(label, rows, record, command, plan, pins, source_sha)
            write_new(destination, report)
            profiles[label] = report
            newly_reviewed.append(label)
        _, after = read_small(path)
        if record != after:
            raise RuntimeError("Raw profile changed during review: " + label)
    comparisons_list = comparisons(profiles)
    summary = dict(schema="kat.e07.completed-profile-recomputation.v1", generated_unix=time.time(),
                   experiment_status_at_read=state.get("status"), plan=plan_record, pins=pin_record,
                   auditor_sha256=source_sha, reviewed_profiles=list(profiles), all_eight_present=len(profiles) == 8,
                   statuses={label: p["status"] for label, p in profiles.items()},
                   named_checks=sum(p["named_checks"] for p in profiles.values()),
                   native_call_records=sum(p["native_call_records"] for p in profiles.values()),
                   ordinary_response_records=sum(p["ordinary_cases"] for p in profiles.values()),
                   natural_context={label: p["natural_context"] for label, p in profiles.items() if label.endswith("-trace")},
                   comparisons=comparisons_list,
                   changed_comparisons=[c for c in comparisons_list if not c["equal"]],
                   meaning="Full exact comparisons; semantic quality/correctness conclusions are recorded separately after reading the complete texts.",
                   no_inference_build_or_large_input_hash=True)
    summary_path = args.output / ("summary-after-%02d-profiles.json" % len(profiles))
    if not summary_path.exists():
        write_new(summary_path, summary)
    print(json.dumps(dict(newly_reviewed=newly_reviewed, statuses=summary["statuses"],
                          named_checks=summary["named_checks"], native_call_records=summary["native_call_records"],
                          comparison_count=len(comparisons_list), changed_comparison_count=len(summary["changed_comparisons"]),
                          natural_context={k:dict(status=v["status"],covered=v["covered"]) for k,v in summary["natural_context"].items()},
                          output=str(summary_path)), ensure_ascii=False))


if __name__ == "__main__":
    main()
