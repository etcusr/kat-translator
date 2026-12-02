#!/usr/bin/env python3
"""Independent stdlib-only E08 profile audit. Does not import the runtime/helper."""
from pathlib import Path
import hashlib
import json
import math
import statistics
import time

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
SRC = BASE / "e08-prefix-profile-r2"
OUT = BASE / "e08-review"
sha = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
digest = lambda x: hashlib.sha256(json.dumps(x, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
checks = []
def check(condition, name):
    if not condition:
        raise AssertionError(name)
    checks.append(name)
def equal_number(a, b, name):
    check(math.isclose(a, b, rel_tol=1e-10, abs_tol=1e-12), name)

rows = [json.loads(line) for line in (SRC / "results.jsonl").read_text().splitlines() if line.strip()]
plan = json.loads((SRC / "predeclared-plan.json").read_text())
inputs = json.loads((SRC / "tokenized-inputs.json").read_text())
summary = json.loads((SRC / "summary.json").read_text())
meta = next(r for r in rows if r["type"] == "metadata")
loaded = next(r for r in rows if r["type"] == "loaded")
check(rows[-1]["type"] == "completed" and not any(r["type"] == "failed" for r in rows), "completed_without_failure")
check(len(rows) == 43, "43_records")
anchors = [r for r in rows if r["type"] == "shipping_anchor"]
instrumented = [r for r in rows if r["type"] == "result"]
measured = [r for r in instrumented if not r["warmup"]]
warmups = [r for r in instrumented if r["warmup"]]
check((len(anchors), len(warmups), len(measured)) == (4, 8, 28), "4_anchors_8_warmups_28_measured")
check(loaded["versions"] == {"mlx": "0.32.5", "mlx-metal": "0.32.5"}, "accepted_mlx_pair")
check(meta["runtime_verification"]["verified"] is True, "recorded_full_bn_runtime_inventory_verified")
check(meta["worker_import_verification"]["verified_before_engine_init"] is True, "worker_checked_before_init")
wanted_worker = ROOT / "shared/native/IndexMLX/index_mlx.py"
check(Path(loaded["runtime"]["import_origins"]["index_mlx"]["path"]).resolve() == wanted_worker.resolve(), "actual_import_is_accepted_source_worker")
check(meta["worker_import_verification"]["module_origins"]["index_mlx"]["sha256"] == "df570e92c066b84de239e2079f28c56957195e1cbb610bc84b593b10c596fe3c", "accepted_worker_sha")
source_after = []
for item in meta["source_artifacts"]:
    p = Path(item["path"])
    check(p.stat().st_size < 2_000_000, "bounded_source:" + p.name)
    actual = sha(p)
    check(actual == item["sha256"], "source_after_matches:" + str(p.relative_to(ROOT)))
    source_after.append(dict(path=str(p), bytes=p.stat().st_size, sha256=actual))
check(sha(ROOT / "scripts/research/mac-index-runtime/mlx_prefix_profile.py") == "6050aafedc2ba557770c52e79ce44c380cb4181683b244019e75813a401c26cf", "frozen_r2_helper")
check(digest(plan["cases"]) == meta["input_case_sha256"], "declared_cases_digest")
specs = {s["id"]: s for s in inputs["cases"]}
eos = set(inputs["eos_token_ids"])
check(len(specs) == 4, "four_declared_cases")
for case in plan["cases"]:
    spec = specs[case["id"]]
    check(all(spec[k] == v for k, v in case.items()), "spec_equals_predeclared:" + case["id"])
    check(spec["full_token_ids"][:spec["prefix_tokens"]] == spec["prefix_token_ids"], "exact_input_token_prefix:" + case["id"])
    check(len(spec["full_token_ids"]) == spec["prompt_tokens"] and digest(spec["full_token_ids"]) == spec["full_token_sha256"], "full_input_digest:" + case["id"])

actual_order = [(r["block"], r["id"], r["variant"], r["pair"]) for r in measured]
expected_order = [(b["block"], key, b["variant"], b["pair"]) for b in plan["schedule"] for key in b["ids"]]
check(actual_order == expected_order, "seven_blocks_exact_predeclared_order")
all_requests = anchors + instrumented
thermal_values = []
for index, row in enumerate(all_requests):
    label = str(index) + ":" + row["id"]
    check(row["code"] == 0 and bool(row["output"]), "successful_complete_response:" + label)
    check(hashlib.sha256(row["output"].encode()).hexdigest() == row["output_sha256"], "output_hash:" + label)
    equal_number(row["total_seconds"], row["count_seconds"] + row["run_seconds"], "total_identity:" + label)
    check(row["count_seconds"] >= 0 and row["run_seconds"] > 0, "positive_times:" + label)
    thermals = [row["metrics_before"]["thermal"], row["metrics_after"]["thermal"]]
    thermal_values.extend(thermals)
    check(row["thermal_valid"] == all(t < 2 for t in thermals), "thermal_flag:" + label)
    if row["type"] != "result":
        continue
    spec = specs[row["id"]]
    check(row["finish_reason"] == "stop" and row["emitted_token_ids"][-1] in eos, "eos_finish:" + label)
    check(row["output_token_ids"] == [x for x in row["emitted_token_ids"] if x not in eos], "emitted_output_ids:" + label)
    check(row["output"] == row["raw_output"].strip(), "raw_strip_contract:" + label)
    check(hashlib.sha256(row["raw_output"].encode()).hexdigest() == row["raw_output_sha256"], "raw_output_hash:" + label)
    check(row["full_token_sha256"] == spec["full_token_sha256"] and row["prompt_tokens"] == spec["prompt_tokens"], "input_row_identity:" + label)
    first = row["first_prefill_step"]
    expected = spec["prefix_tokens"] if row["variant"] == "segmented" else min(512, spec["prompt_tokens"] - 1)
    check(first["processed_tokens"] == expected and first["generated_responses"] == 0, "first_step_isolation:" + label)
    check(len(first["prompt_responses"]) == 1, "one_prompt_response:" + label)
    response = first["prompt_responses"][0]
    check(response["progress"] == [expected, spec["prompt_tokens"]] and response["end_of_prompt"] is False, "boundary_progress:" + label)
    if row["variant"] == "segmented":
        check(response["end_of_segment"] is True, "exact_segment_boundary:" + label)
    priming = first["mtp_priming"]
    check(bool(priming) and {p["uid"] for p in priming} == {response["uid"]}, "priming_uid:" + label)
    for p in priming:
        check(p["valid"] is True and p["window_exceeded"] is False and p["deferred_pairs"] is None, "fresh_valid_priming:" + label)
        check((p["folded"], p["folded_this_request"], p["expected_offset"]) == (expected-1, expected-1, expected), "priming_offsets:" + label)
        check(p["pending_hidden_shape"][:2] == [1,1] and p["pending_hidden_bytes"] > 0 and p["mtp_cache_bytes"] > 0, "priming_buffers:" + label)
    check(first["prompt_cache_bytes"] > 0 and first["priming_validity"]["valid"] is True, "backbone_and_saved_priming:" + label)
    check(0 <= first["prompt_counter_seconds"] <= first["fenced_wall_seconds"] <= row["run_seconds"], "timing_scope_order:" + label)
    equal_number(first["prompt_counter_seconds"], first["counter_after"]["prompt_time"]-first["counter_before"]["prompt_time"], "prompt_counter_identity:" + label)
    check(row["mtp_active_observed"] is True, "observed_mtp:" + label)

anchor = {r["id"]: r for r in anchors}
begin = {r["id"]: r for r in measured if r["block"] == "control-begin"}
end = {r["id"]: r for r in measured if r["block"] == "control-end"}
begin_sum = sum(x["total_seconds"] for x in begin.values())
end_sum = sum(x["total_seconds"] for x in end.values())
drift = (end_sum - begin_sum) / begin_sum
equal_number(drift, summary["control_drift"], "aggregate_drift_recomputed")
signature = lambda row: (row["raw_output"], tuple(row["output_token_ids"]), tuple(row["emitted_token_ids"]))
per_case = []
pair_checks = []
changes = []
unstable = []
for key, spec in specs.items():
    by_case = [r for r in instrumented if r["id"] == key]
    check(len(by_case) == 9, "nine_instrumented_repeats:" + key)
    for row in by_case:
        if row["output"] != anchor[key]["output"]:
            changes.append(dict(id=key, block=row["block"], output=row["output"], anchor=anchor[key]["output"]))
    paired_full = [r for r in measured if r["id"] == key and r["variant"] == "full" and r["pair"] in (1,2,3)]
    segmented = [r for r in measured if r["id"] == key and r["variant"] == "segmented"]
    shares = []
    for pair in (1,2,3):
        a = next(r for r in paired_full if r["pair"] == pair)
        b = next(r for r in segmented if r["pair"] == pair)
        shares.append(b["first_prefill_step"]["fenced_wall_seconds"] / a["total_seconds"])
        pair_checks.append(dict(id=key, pair=pair, raw_and_output_and_emitted_ids_equal=signature(a)==signature(b)))
    for variant in ("full", "segmented"):
        variant_rows = [r for r in by_case if r["variant"] == variant]
        if len({signature(r) for r in variant_rows}) != 1:
            unstable.append(dict(id=key, variant=variant, blocks=[r["block"] for r in variant_rows]))
    case_drift = (end[key]["total_seconds"] - begin[key]["total_seconds"]) / begin[key]["total_seconds"]
    full = statistics.median(r["total_seconds"] for r in paired_full)
    component = statistics.median(r["first_prefill_step"]["fenced_wall_seconds"] for r in segmented)
    counter = statistics.median(r["first_prefill_step"]["prompt_counter_seconds"] for r in segmented)
    stable = (abs(drift) <= .05 and abs(case_drift) <= .05 and all(t<2 for t in thermal_values)
              and signature(begin[key]) == signature(end[key]))
    parity = (all(x["raw_and_output_and_emitted_ids_equal"] for x in pair_checks if x["id"]==key)
              and not any(x["id"]==key for x in changes))
    status = ("inconclusive_or_semantic_review_required" if not stable or not parity else
              "defer_cache_for_this_fixture_prefix_budget_below_threshold" if max(shares)<.1 else
              "prefix_profile_justifies_further_investigation_not_cache_acceptance")
    saved = next(x for x in summary["per_case"] if x["id"] == key)
    equal_number(case_drift, saved["begin_end_drift"], "case_drift:" + key)
    equal_number(component/full, saved["prefix_component_share_estimate"], "component_share:" + key)
    for a,b in zip(shares,saved["paired_component_shares"]): equal_number(a,b,"paired_share:" + key)
    check(status == next(x for x in summary["conditional_gate_by_case"] if x["id"]==key)["status"], "case_gate:" + key)
    per_case.append(dict(
        id=key, source=spec["text"], target=spec["target"], glossary=spec["glossary"],
        prefix_tokens=spec["prefix_tokens"], full_prompt_tokens=spec["prompt_tokens"],
        full_request_median_seconds=full, prefix_fenced_median_seconds=component,
        prefix_counter_median_seconds=counter, component_share=component/full,
        paired_component_shares=shares, case_control_drift=case_drift,
        segmented_full_median_seconds=statistics.median(r["total_seconds"] for r in segmented),
        shipping_anchor_total_seconds=anchor[key]["total_seconds"], decision=status,
        anchor_output=anchor[key]["output"],
        full_instrumented_reference=dict(raw_output=paired_full[0]["raw_output"],
                                        output_token_ids=paired_full[0]["output_token_ids"],
                                        emitted_token_ids=paired_full[0]["emitted_token_ids"]),
        all_nine_instrumented_signatures_equal=len({signature(r) for r in by_case})==1))
r1 = [json.loads(line) for line in (BASE/"e08-prefix-profile/results.jsonl").read_text().splitlines()]
check([x["type"] for x in r1] == ["metadata","loaded","failed"], "r1_zero_translation_requests")
check(r1[-1]["error_type"]=="AttributeError", "r1_retained_failure")
sources = []
for name in ("results.jsonl","summary.json","predeclared-plan.json","tokenized-inputs.json"):
    p = SRC/name
    sources.append(dict(path=str(p), bytes=p.stat().st_size, sha256=sha(p)))
report = dict(
    schema="kat-e08-independent-profile-audit-v1", status="PASS", generated=time.time(),
    auditor_sha256=sha(__file__), source_files_after=source_after, sources=sources,
    checks=checks, counts=dict(records=43, completed_requests=40, anchors=4, warmups=8,
                              measured=28, paired_requests_per_variant=12, final_control=4,
                              unique_new_synthetic_cases=4, paired_id_comparisons=12),
    aggregate_control_drift=drift, control_begin_seconds=begin_sum, control_end_seconds=end_sum,
    thermal_observations=sorted(set(thermal_values)),
    all_requests_below_serious=all(t<2 for t in thermal_values),
    all_requests_nominal=all(t==0 for t in thermal_values),
    all_36_structural_priming_and_phase_checks_passed=True,
    paired_raw_and_id_checks=pair_checks, changed_worker_texts=changes, within_variant_instability=unstable,
    per_case=per_case, r1=dict(translation_requests=0, prefix_gate_result=None,
                             actual_worker=r1[1]["runtime"]["import_origins"]["index_mlx"], failure=r1[-1]),
    interpretation=[
        "Three fixtures admit further cache research; no actual cache was implemented or timed here.",
        "Prefix fenced wall is distinct from first token; full denominator contains aligned instrumentation and full completion.",
        "Priming offsets/shapes/bytes are checked, not numerical tensor-state equality, snapshot cloning or restoration.",
        "Worker anchors expose final stripped text only; all 36 instrumented runs preserve full decoded text and output/emitted IDs.",
        "Memory and thermal are before/after snapshots; no sampled peak or app/Voice/device acceptance.",
        "No p95 acceptance or exact cache speedup claim; the four inputs are new synthetic cases.",
        "The raw recomputation is separate; its author also repaired the helper. Content review is non-blinded.",
    ],
    no_model_runtime_import_or_large_weight_hash=True,
)
with (OUT/"profile-independent.json").open("x") as stream:
    json.dump(report,stream,ensure_ascii=False,indent=2);stream.write("\n")
print(json.dumps(dict(status=report["status"],checks=len(checks),counts=report["counts"],
                     drift_percent=100*drift,thermal=report["thermal_observations"],
                     changes=len(changes),instability=len(unstable),
                     cases=[dict(id=x["id"],share_percent=100*x["component_share"],
                                 pair_share_percent=[100*s for s in x["paired_component_shares"]],
                                 drift_percent=100*x["case_control_drift"],decision=x["decision"]) for x in per_case]),
                 ensure_ascii=False,indent=2))
