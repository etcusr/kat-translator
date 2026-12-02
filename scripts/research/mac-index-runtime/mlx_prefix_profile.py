#!/usr/bin/env python3
"""E08 conditional gate: measure the repeated Index prefix, without caching it.

This is a research-only protocol over the accepted MLX/MLX-metal 0.32.5 worker
and MTP2. Unsegmented and segmented runs have identical complete token IDs.
The first segmented next() must process only the exact prefix and emit no
generation response. Its synchronous prompt counter and fenced wall time are
reported separately from first-token latency. The latter is never prefix cost.

The component share is an upper-budget estimate, not a measured cache speedup
or a formal upper bound: segmentation changes kernel shapes, and cloning and
restoring the complete recurrent/MTP state would have a cost of its own.
No cross-request cache, model state mutation, downloads or product edits occur.
"""
import argparse
from dataclasses import asdict
import hashlib
import importlib.metadata
import importlib.util
import inspect
import json
import os
from pathlib import Path
import platform
import random
import statistics
import subprocess
import sys
import time

from bench import ROOT, SUFFIX, imported_runtime, prefix, sha256
from opus_bench import Metrics

CASES = [
    dict(id="prefix-new-en-ru-short", source="en", target="ru", glossary=[],
         text="Please keep the blue folder. Do not send it with the parcel."),
    dict(id="prefix-new-en-ru-detail", source="en", target="ru", glossary=[],
         text="The technician checked the valve at 09:35. If the pressure falls below 2.5 bar, "
              "stop the pump and record the time. Do not restart it until the supervisor confirms "
              "that both sensors are working."),
    dict(id="prefix-new-ru-en-detail", source="ru", target="en", glossary=[],
         text="Не отменяйте встречу: инженер прибудет в 18:40, а не в 18:14. "
              "Если второй датчик не отвечает, сохраните журнал и проверьте кабель. "
              "Новый отчёт отправьте только после проверки."),
    dict(id="prefix-new-ru-en-glossary", source="ru", target="en",
         text="Не отключайте насос, пока давление не опустится ниже 2,5 бара. "
              "После проверки насоса запишите давление и время проверки в журнал.",
         glossary=[
             dict(source="насос", target="pump", aliases=["насос", "насоса"]),
             dict(source="давление", target="pressure", aliases=["давление"]),
         ]),
]
VARIANTS = ("full", "segmented")
SCHEDULE = [
    dict(block="control-begin", variant="full", pair=1, seed=8101),
    dict(block="pair1-prefix", variant="segmented", pair=1, seed=8101),
    dict(block="pair2-prefix", variant="segmented", pair=2, seed=8102),
    dict(block="pair2-control", variant="full", pair=2, seed=8102),
    dict(block="pair3-control", variant="full", pair=3, seed=8103),
    dict(block="pair3-prefix", variant="segmented", pair=3, seed=8103),
    dict(block="control-end", variant="full", pair=0, seed=8101),
]
EXPECTED_DEFAULT_PREFIX_TOKENS = 21
GATE_SHARE = 0.10
MAX_ABSOLUTE_DRIFT = 0.05


def artifact(path):
    path = Path(path).resolve()
    return dict(path=str(path), bytes=path.stat().st_size, sha256=sha256(path))


def digest_json(value):
    return hashlib.sha256(json.dumps(value, ensure_ascii=False, sort_keys=True,
                                     separators=(",", ":")).encode()).hexdigest()


def write_json(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")


def verify_runtime_inventory(runtime, manifest):
    """Match every runtime byte to the accepted Bn inventory before model load."""
    runtime = Path(runtime).resolve()
    entries = [row for row in manifest.get("files", [])
               if (ROOT / row.get("path", "")).resolve() == runtime]
    if len(entries) != 1 or "inventory_sha256" not in entries[0] or "file_count" not in entries[0]:
        raise RuntimeError("Accepted Bn runtime inventory is missing or ambiguous")
    expected = entries[0]
    files = {str(path.relative_to(runtime)): {"bytes": path.stat().st_size, "sha256": sha256(path)}
             for path in sorted(runtime.rglob("*")) if path.is_file()}
    encoded = json.dumps(files, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    actual = hashlib.sha256(encoded.encode("utf-8")).hexdigest()
    if len(files) != expected["file_count"] or actual != expected["inventory_sha256"]:
        raise RuntimeError("Runtime bytes differ from the accepted Bn inventory")
    return files, dict(path=str(runtime), file_count=len(files), inventory_sha256=actual,
                       expected_file_count=expected["file_count"],
                       expected_inventory_sha256=expected["inventory_sha256"], verified=True)


def import_verified_worker(worker_dir, expected_artifacts):
    """Use the accepted Bn source worker, never the older bundled namesake.

    This checks both origins and method contracts before Engine construction.
    Importing these two modules performs no model load or MLX import.
    """
    worker_dir = Path(worker_dir).resolve()
    modules = {}
    origins = {}
    for name in ("index_mlx", "index_glossary"):
        wanted = (worker_dir / (name + ".py")).resolve()
        spec = importlib.util.find_spec(name)
        origin = Path(spec.origin).resolve() if spec is not None and spec.origin else None
        if origin != wanted:
            raise RuntimeError("Unexpected pre-load worker origin for " + name + ": " + str(origin))
        module = importlib.import_module(name)
        actual = Path(module.__file__).resolve()
        current = artifact(actual)
        expected = expected_artifacts[name]
        if actual != wanted or current["sha256"] != expected["sha256"]:
            raise RuntimeError("Worker module changed before Engine load: " + name)
        modules[name] = module
        origins[name] = current
    engine = modules["index_mlx"].Engine
    contracts = {
        "__init__": ("self", "path"),
        "_prefix": ("self", "prefix", "text"),
        "count": ("self", "prefix", "text", "suffix"),
        "run": ("self", "prefix", "text", "suffix", "cancelled", "partial"),
        "close": ("self",),
    }
    signatures = {}
    for name, names in contracts.items():
        method = getattr(engine, name, None)
        if method is None:
            raise RuntimeError("Accepted Engine API method is missing: " + name)
        signature = inspect.signature(method)
        if tuple(signature.parameters) != names:
            raise RuntimeError("Unexpected accepted Engine API: " + name + str(signature))
        for parameter in signature.parameters.values():
            expected_default = None if name == "run" and parameter.name == "partial" else inspect.Parameter.empty
            if parameter.kind != inspect.Parameter.POSITIONAL_OR_KEYWORD or parameter.default is not expected_default:
                raise RuntimeError("Unexpected accepted Engine parameter contract: " + name + "/" + parameter.name)
        signatures[name] = str(signature)
    glossary_signature = inspect.signature(modules["index_glossary"].translation_prefix)
    if tuple(glossary_signature.parameters) != ("prefix", "text", "terms"):
        raise RuntimeError("Unexpected glossary prefix API: " + str(glossary_signature))
    return engine, dict(verified_before_engine_init=True, module_origins=origins,
                        engine_api_signatures=signatures,
                        glossary_prefix_signature=str(glossary_signature),
                        worker_origin_policy="accepted Bn source worker first; frozen dependency runtime second")


def validate_priming_boundary(records, expected, uids, backbone_bytes):
    """A later active MTP state does not establish a valid primed prefix."""
    errors = []
    wanted = {int(uid) for uid in uids}
    if len(wanted) != 1:
        errors.append("expected exactly one active prompt UID")
    if backbone_bytes <= 0:
        errors.append("backbone cache is empty")
    if not records:
        errors.append("MTP priming snapshot is empty")
    if {row.get("uid") for row in records} != wanted:
        errors.append("MTP snapshot does not cover the current prompt UID")
    for row in records:
        identity = str(row.get("uid")) + "/" + str(row.get("host_type"))
        if row.get("valid") is not True:
            errors.append(identity + ": invalid priming")
        if row.get("window_exceeded") is not False:
            errors.append(identity + ": priming window exceeded or unknown")
        if row.get("folded") != expected - 1 or row.get("expected_offset") != expected:
            errors.append(identity + ": prefix/head offsets do not match")
        if row.get("folded_this_request") != expected - 1:
            errors.append(identity + ": unexpected history from another request")
        shape = row.get("pending_hidden_shape")
        if not shape or len(shape) < 3 or shape[:2] != [1, 1] or row.get("pending_hidden_bytes", 0) <= 0:
            errors.append(identity + ": pending hidden is absent or has the wrong boundary shape")
        if row.get("mtp_cache_bytes", 0) <= 0:
            errors.append(identity + ": head cache is empty")
        if row.get("deferred_pairs") is not None:
            errors.append(identity + ": deferred decode history at a fresh prefix boundary")
    return dict(valid=not errors, errors=errors, expected_offset=expected,
                expected_folded_pairs=expected-1, expected_uids=sorted(wanted),
                scope="One fresh prompt boundary; no state cloning/restoration is tested")


def ordered(block):
    cases = list(CASES)
    random.Random(block["seed"]).shuffle(cases)
    return cases


def set_glossary(engine, case):
    # Hand-authored controlled fixture; no extraction, morphology or model request.
    # This is the same in-memory field consumed by the actual Engine._prefix.
    engine._glossary = case["glossary"]
    engine._glossary_identity = None


def prepare_input(engine, case):
    set_glossary(engine, case)
    p = prefix(case["target"])
    effective = engine._prefix(p, case["text"])
    prefix_ids = engine.tokenizer.encode(effective, add_special_tokens=False)
    full_ids = engine.tokenizer.encode(effective + case["text"] + SUFFIX,
                                       add_special_tokens=False)
    if full_ids[:len(prefix_ids)] != prefix_ids:
        raise RuntimeError("The exact text prefix is not a token prefix: " + case["id"])
    if not case["glossary"] and len(prefix_ids) != EXPECTED_DEFAULT_PREFIX_TOKENS:
        raise RuntimeError("The pinned default prefix is no longer 21 tokens")
    if not prefix_ids or len(prefix_ids) >= 512 or len(full_ids) <= len(prefix_ids) + 1:
        raise RuntimeError("Prefix must occupy exactly one nonfinal prefill step")
    if len(full_ids) > 1536:
        raise RuntimeError("Fixture exceeds the unchanged shipping input limit")
    return dict(**case, original_prefix=p, effective_prefix=effective, suffix=SUFFIX,
                prefix_token_ids=prefix_ids, full_token_ids=full_ids,
                prefix_tokens=len(prefix_ids), prompt_tokens=len(full_ids),
                full_token_sha256=digest_json(full_ids),
                glossary_method="fixed synthetic terms; extraction excluded")


def run_shipping(engine, spec):
    """Actual unmodified Engine.run anchor; diagnostic, not a paired timing block."""
    set_glossary(engine, spec)
    engine.mx.synchronize()
    start = time.perf_counter()
    counted_tokens = engine.count(spec["original_prefix"], spec["text"], SUFFIX)
    counted = time.perf_counter()
    first_useful = None
    partial_count = 0

    def partial(value):
        nonlocal first_useful, partial_count
        if value:
            if first_useful is None:
                first_useful = time.perf_counter() - counted
            partial_count += 1

    code, output, first = engine.run(spec["original_prefix"], spec["text"],
                                    SUFFIX, lambda: False, partial)
    finished = time.perf_counter()
    return dict(code=code, output=output, output_sha256=hashlib.sha256(output.encode()).hexdigest(),
                count_seconds=counted-start, run_seconds=finished-counted,
                total_seconds=finished-start, first_token_seconds=first,
                first_useful_seconds=first_useful, partial_count=partial_count,
                prompt_tokens=counted_tokens, scope="unmodified shipping Engine.run")


def priming_snapshot(model, uids):
    """Read the exact per-UID MTP boundary; do not capture, clone or restore it."""
    seen = set()
    result = []
    for host in (model, getattr(model, "language_model", None)):
        if host is None or id(host) in seen:
            continue
        seen.add(id(host))
        registry = getattr(host, "_omlx_mtp_owned_priming", None)
        records = getattr(registry, "uids", {})
        for uid in uids:
            record = records.get(uid)
            ctx = record[0] if record is not None else getattr(host, "_omlx_mtp_prime_ctx", None)
            if ctx is None:
                continue
            pending = getattr(ctx, "pending_hidden", None)
            result.append(dict(
                uid=int(uid), host_type=type(host).__name__,
                ownership="uid_registry" if record is not None else "single_host_slot",
                folded=int(ctx.folded), folded_this_request=int(ctx.folded_this_request),
                expected_offset=int(ctx.expected_offset),
                deferred_pairs=len(ctx.deferred_pairs) if ctx.deferred_pairs is not None else None,
                valid=bool(ctx.valid), window_exceeded=bool(ctx.window_exceeded),
                pending_hidden_shape=list(pending.shape) if pending is not None else None,
                pending_hidden_bytes=int(pending.nbytes) if pending is not None else 0,
                mtp_cache_bytes=sum(int(getattr(c, "nbytes", 0)) for c in ctx.mtp_cache)))
    return result


def run_profile(engine, spec, variant):
    """Same full MTP2 request loop; only the declared prompt boundary differs."""
    from mlx_lm.generate import BatchGenerator

    set_glossary(engine, spec)
    mx = engine.mx
    mx.synchronize()
    start = time.perf_counter()
    n = engine.count(spec["original_prefix"], spec["text"], SUFFIX)
    counted = time.perf_counter()
    tokens = engine.tokenizer.encode(
        engine._prefix(spec["original_prefix"], spec["text"]) + spec["text"] + SUFFIX,
        add_special_tokens=False)
    if tokens != spec["full_token_ids"] or n != len(tokens):
        raise RuntimeError("Input tokens changed after the predeclared manifest")
    gen = None
    first = -1.0
    first_useful = None
    partial_count = 0
    last_partial = ""
    output_ids = []
    emitted_ids = []
    reason = None
    mtp_observed = False
    first_step = None
    steps = 0
    counters = None

    def inspect_mtp():
        batch = getattr(gen, "_generation_batch", None)
        return any(getattr(batch, field, None) is not None
                   for field in ("_omlx_mtp_state", "_omlx_mtp_batch_state"))

    try:
        gen = BatchGenerator(engine.model, max_tokens=2048-len(tokens),
                             stop_tokens=[[x] for x in engine.tokenizer.eos_token_ids],
                             completion_batch_size=1, prefill_batch_size=1,
                             prefill_step_size=512)
        if variant == "full":
            gen.insert([tokens])
        else:
            cut = spec["prefix_tokens"]
            gen.insert_segments([[tokens[:cut], tokens[cut:]]])
        while reason is None:
            if time.perf_counter() - counted > 180:
                raise TimeoutError("Research request exceeded 180 seconds")
            mtp_observed = mtp_observed or inspect_mtp()
            if steps == 0:
                before_counter = asdict(gen._counters)
                before_next = time.perf_counter()
            prompt_responses, responses = gen.next()
            if steps == 0:
                # The same single fence is used for both variants. Subsequent
                # generation steps follow shipping synchronization behavior.
                mx.synchronize(gen.stream)
                fenced = time.perf_counter()
                after_counter = asdict(gen._counters)
                processed = after_counter["prompt_tokens"] - before_counter["prompt_tokens"]
                expected = spec["prefix_tokens"] if variant == "segmented" else min(512, len(tokens)-1)
                boundary_uids = list(gen._prompt_batch.uids)
                priming = priming_snapshot(engine.model, boundary_uids)
                backbone_bytes = int(gen.prompt_cache_nbytes)
                first_step = dict(
                    fenced_wall_seconds=fenced-before_next,
                    prompt_counter_seconds=after_counter["prompt_time"]-before_counter["prompt_time"],
                    processed_tokens=processed, generated_responses=len(responses),
                    prompt_responses=[asdict(x) for x in prompt_responses],
                    prompt_cache_bytes=backbone_bytes, mtp_priming=priming,
                    priming_validity=validate_priming_boundary(priming, expected, boundary_uids, backbone_bytes),
                    counter_before=before_counter, counter_after=after_counter)
                if processed != expected or responses or len(prompt_responses) != 1:
                    raise RuntimeError("First-step phase isolation failed")
                response = prompt_responses[0]
                if response.progress[0] != expected or response.end_of_prompt:
                    raise RuntimeError("First step does not end at the declared prefill boundary")
                if variant == "segmented" and not response.end_of_segment:
                    raise RuntimeError("Prefix segment was not completed")
            mtp_observed = mtp_observed or inspect_mtp()
            for item in responses:
                if first < 0:
                    first = time.perf_counter() - counted
                token = int(item.token)
                emitted_ids.append(token)
                if token not in engine.tokenizer.eos_token_ids:
                    output_ids.append(token)
                if item.finish_reason:
                    reason = item.finish_reason
            # Preserve the shipping incremental-decode work; no UI callback.
            current = engine.tokenizer.decode(output_ids).strip()
            if current and not current.endswith("\ufffd") and current != last_partial:
                if first_useful is None:
                    first_useful = time.perf_counter() - counted
                partial_count += 1
                last_partial = current
            steps += 1
        mx.synchronize()
        raw_output = engine.tokenizer.decode(output_ids)
        output = raw_output.strip()
        counters = asdict(gen._counters)
        code = 0 if reason == "stop" and output else (1 if reason != "stop" else -1)
    finally:
        mx.synchronize()
        if gen is not None:
            mx.synchronize(gen.stream)
            gen.close()
            gen = None
    finished = time.perf_counter()
    return dict(code=code, output=output, raw_output=raw_output,
                output_sha256=hashlib.sha256(output.encode()).hexdigest(),
                raw_output_sha256=hashlib.sha256(raw_output.encode()).hexdigest(),
                output_token_ids=output_ids,
                emitted_token_ids=emitted_ids, finish_reason=reason,
                count_seconds=counted-start, run_seconds=finished-counted,
                total_seconds=finished-start, first_token_seconds=first,
                first_useful_seconds=first_useful, partial_count=partial_count,
                prompt_tokens=n, prefix_tokens=spec["prefix_tokens"],
                full_token_sha256=digest_json(tokens),
                first_prefill_step=first_step, counters=counters, generator_steps=steps,
                mtp_active_observed=mtp_observed,
                scope="fresh generator/cache, full MTP2 completion, one aligned first-prefill fence")


def summarize(rows, specs):
    anchors = {r["id"]:r for r in rows if r["type"] == "shipping_anchor"}
    measured = [r for r in rows if r["type"] == "result" and not r["warmup"]]
    begin = {r["id"]:r for r in measured if r["block"] == "control-begin"}
    end = {r["id"]:r for r in measured if r["block"] == "control-end"}
    begin_sum = sum(r["total_seconds"] for r in begin.values())
    end_sum = sum(r["total_seconds"] for r in end.values())
    drift = end_sum / begin_sum - 1
    thermal_ok = all(r["thermal_valid"] for r in rows
                     if r["type"] in ("result", "shipping_anchor"))
    mtp_ok = all(r["mtp_active_observed"] for r in measured)
    priming_ok = all(r["first_prefill_step"].get("priming_validity", {}).get("valid") is True for r in measured)
    priming_invalid = [dict(id=r["id"], block=r["block"], variant=r["variant"],
                           evidence=r["first_prefill_step"].get("priming_validity", {}))
                       for r in measured if r["first_prefill_step"].get("priming_validity", {}).get("valid") is not True]
    specs_by_id = {s["id"]:s for s in specs}
    input_ids_ok = all(r.get("full_token_sha256") == specs_by_id[r["id"]]["full_token_sha256"]
                       and r["prompt_tokens"] == specs_by_id[r["id"]]["prompt_tokens"] for r in measured)
    paired_output_checks = []
    changed = []
    for r in rows:
        if r["type"] == "result" and r["output"] != anchors[r["id"]]["output"]:
            changed.append(dict(id=r["id"], block=r["block"], variant=r["variant"],
                                warmup=r["warmup"], reference_output=anchors[r["id"]]["output"],
                                actual_output=r["output"], reference_type="unmodified worker"))
    def output_signature(row):
        return (row.get("raw_output"), row.get("output_token_ids"), row.get("emitted_token_ids"))
    control_changed = [key for key in begin if begin[key]["output"] != end[key]["output"]
                       or output_signature(begin[key]) != output_signature(end[key])]
    per_case = []
    for spec in specs:
        full = [r for r in measured if r["id"] == spec["id"] and
                r["variant"] == "full" and r["pair"] != 0]
        segmented = [r for r in measured if r["id"] == spec["id"] and r["variant"] == "segmented"]
        total = statistics.median(r["total_seconds"] for r in full)
        component = statistics.median(r["first_prefill_step"]["fenced_wall_seconds"] for r in segmented)
        pure = statistics.median(r["first_prefill_step"]["prompt_counter_seconds"] for r in segmented)
        pair_shares = []
        for pair in (1, 2, 3):
            a = next(r for r in full if r["pair"] == pair)
            b = next(r for r in segmented if r["pair"] == pair)
            pair_shares.append(b["first_prefill_step"]["fenced_wall_seconds"] / a["total_seconds"])
            ids_present = all(isinstance(r.get(k), list) and r[k] for r in (a, b)
                              for k in ("output_token_ids", "emitted_token_ids"))
            same = ids_present and output_signature(a) == output_signature(b)
            paired_output_checks.append(dict(id=spec["id"], pair=pair, equal=bool(same),
                full_input_ids_equal=a.get("full_token_sha256") == b.get("full_token_sha256") == spec["full_token_sha256"],
                raw_bytes_equal=a.get("raw_output") == b.get("raw_output"),
                output_token_ids_equal=a.get("output_token_ids") == b.get("output_token_ids"),
                emitted_token_ids_equal=a.get("emitted_token_ids") == b.get("emitted_token_ids"),
                reference="paired instrumented full control; unmodified worker anchor exposes final stripped text only",
                difference=None if same else dict(full_raw=a.get("raw_output"), segmented_raw=b.get("raw_output"),
                    full_ids=a.get("output_token_ids"), segmented_ids=b.get("output_token_ids"),
                    full_emitted_ids=a.get("emitted_token_ids"), segmented_emitted_ids=b.get("emitted_token_ids"))))
        per_case.append(dict(
            id=spec["id"], prefix_tokens=spec["prefix_tokens"], glossary=bool(spec["glossary"]),
            full_total_median_seconds=total, prefix_step_median_seconds=component,
            prefix_prompt_counter_median_seconds=pure,
            prefix_component_share_estimate=component/total, paired_component_shares=pair_shares,
            prompt_counter_share_estimate=pure/total,
            segmented_total_median_seconds=statistics.median(r["total_seconds"] for r in segmented),
            shipping_anchor_total_seconds=anchors[spec["id"]]["total_seconds"],
            begin_end_drift=end[spec["id"]]["total_seconds"]/begin[spec["id"]]["total_seconds"]-1))
    stable = (abs(drift) <= MAX_ABSOLUTE_DRIFT and thermal_ok and mtp_ok and priming_ok
              and input_ids_ok and not control_changed)
    decisions = []
    for case in per_case:
        case_changed = (any(r["id"] == case["id"] for r in changed) or
                        any(r["id"] == case["id"] and (not r["equal"] or not r["full_input_ids_equal"])
                            for r in paired_output_checks))
        case_stable = stable and abs(case["begin_end_drift"]) <= MAX_ABSOLUTE_DRIFT
        # A low median alone is insufficient: each of the three paired shares
        # must also be below the predeclared meaningful-performance threshold.
        small = max(case["paired_component_shares"]) < GATE_SHARE
        if not case_stable or case_changed:
            status = "inconclusive_or_semantic_review_required"
        elif small:
            status = "defer_cache_for_this_fixture_prefix_budget_below_threshold"
        else:
            status = "prefix_profile_justifies_further_investigation_not_cache_acceptance"
        decisions.append(dict(id=case["id"], status=status,
                              all_three_shares_below_threshold=small,
                              semantics_review_required=case_changed))
    return dict(
        schema_version=1, measured_rows=len(measured), control_drift=drift,
        control_begin_sum_seconds=begin_sum, control_end_sum_seconds=end_sum,
        drift_threshold=MAX_ABSOLUTE_DRIFT, gate_share=GATE_SHARE,
        thermal_valid=thermal_ok, all_measured_runs_observed_mtp=mtp_ok,
        all_measured_prefix_boundaries_primed=priming_ok, invalid_priming_boundaries=priming_invalid,
        full_input_ids_match_frozen_specs=input_ids_ok, paired_raw_and_output_token_checks=paired_output_checks,
        control_output_changes=control_changed, stable_control=stable,
        per_case=per_case, conditional_gate_by_case=decisions,
        changed_outputs_requiring_independent_semantic_review=changed,
        exact_speedup_claim_permitted=False,
        interpretation=[
            "Prefix-only prefill counter and fenced first-step wall are distinct from first-token latency.",
            "The fenced wall includes admission/cache bookkeeping and synchronization: a conservative component-budget estimate.",
            "Segmentation can alter kernels and numerical output. The estimate is not a formal upper bound.",
            "No reusable cache was implemented, restored or tested; cloning and complete recurrent/MTP state costs are unmeasured.",
            "Fixture decisions do not generalize to arbitrarily longer or more frequently reused glossaries.",
            "Any changed output requires independent semantic review; a byte difference is neither automatic acceptance nor rejection.",
            "This gate is not app/device acceptance, p95 characterization or a cache speedup measurement.",
        ])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--runtime", type=Path, required=True)
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True,
                        help="Previously accepted Bn/model manifest, embedded unchanged")
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    if platform.system() != "Darwin" or platform.machine() != "arm64" or brand != "Apple M1 Max":
        raise RuntimeError("This protocol may run only on the designated M1 Max")
    args.runtime = args.runtime.resolve()
    args.model = args.model.resolve()
    out = args.output_dir.resolve()
    if not out.is_relative_to(ROOT / ".build"):
        raise ValueError("An isolated project .build output directory is required")
    if not args.runtime.is_dir() or not args.model.is_dir():
        raise ValueError("Use existing runtime and model directories")
    manifest = json.loads(args.manifest.read_text())
    if not isinstance(manifest, dict):
        raise ValueError("Accepted manifest must be a JSON object")
    out.mkdir(parents=True, exist_ok=False)
    schedule = [dict(block, ids=[x["id"] for x in ordered(block)]) for block in SCHEDULE]
    write_json(out / "predeclared-plan.json", dict(
        scope="E08 prefix-cost conditional gate; no cache implementation",
        cases=CASES, corpus="new synthetic cases, separate from the known quality corpus",
        variants=dict(full="Unsegmented full prompt", segmented="Exact repeated prefix then remaining identical full token IDs"),
        warmups="One actual Engine.run anchor and one full/segmented warmup for every case; excluded from paired estimates",
        schedule=schedule, sampler="same greedy BatchGenerator default", mtp_depth=2,
        prefill_step_size=512, max_input_tokens=1536, context_limit=2048,
        gate_share=GATE_SHARE, drift_threshold=MAX_ABSOLUTE_DRIFT,
        reference="Default prefix must be exactly 21 tokens; glossary prefix recorded separately",
        synchronization="Both variants use one fence after first prefill step; remaining decode matches shipping synchronization",
        quality="Preserve worker-text differences and paired raw-byte/generated-ID differences for independent review",
        required_priming="First boundary needs positive backbone/head caches and valid pending-hidden/offset metadata; otherwise inconclusive",
        runtime_identity="Full6574-file Bn inventory checked before model load, not only recorded source hashes",
        limitation="Component budget only; no measured cache speedup or claim of a formal upper bound"))
    worker_dir = ROOT / "shared/native/IndexMLX"
    sys.path[:0] = [str(worker_dir), str(args.runtime)]
    metrics = Metrics(args.metrics)
    engine = None
    rows = []
    with (out / "results.jsonl").open("x") as stream:
        def save(row):
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            stream.flush()
            rows.append(row)

        def measured(operation, **tags):
            waited = metrics.cool()
            before = metrics.snapshot()
            result = operation()
            after = metrics.snapshot()
            row = dict(result, **tags, metrics_before=before, metrics_after=after,
                       thermal_wait_seconds=waited,
                       thermal_valid=before["thermal"] < 2 and after["thermal"] < 2)
            save(row)
            print(json.dumps({k:row[k] for k in ("type", "id", "code", "total_seconds")}), flush=True)
            if row["code"] != 0 or not row["output"]:
                raise RuntimeError("Incomplete translation in " + row["id"])
            return row
        try:
            files = sorted(p for p in args.model.rglob("*") if p.is_file())
            if not files:
                raise RuntimeError("No model artifacts found")
            model_pins = [dict(relative_path=str(p.relative_to(args.model)), **artifact(p)) for p in files]
            # Pin the actual model, worker, metrics and lock to the supplied
            # accepted Bn record; a newly recorded hash alone is not validation.
            if manifest.get("status") != "PASS" or manifest.get("Bn") != "Index9B / MLX0.32.5 / MTP2":
                raise RuntimeError("Expected the accepted E03 bn-input-verification manifest")
            runtime_files, runtime_verification = verify_runtime_inventory(args.runtime, manifest)
            write_json(out / "runtime-inventory.json", runtime_files)
            accepted = {str((ROOT / x["path"]).resolve()):x
                        for x in manifest.get("files", []) if "sha256" in x}
            current = {x["path"]:x for x in model_pins}
            for p in (worker_dir / "index_mlx.py", args.metrics, ROOT / "Dependencies/index-mlx.lock.json"):
                current[str(p.resolve())] = artifact(p)
            required = [x["path"] for x in model_pins
                        if Path(x["path"]).suffix in (".safetensors", ".json", ".jinja")]
            required += [str(p.resolve()) for p in
                         (worker_dir / "index_mlx.py", args.metrics, ROOT / "Dependencies/index-mlx.lock.json")]
            for path in required:
                if path not in accepted or current[path]["sha256"] != accepted[path]["sha256"]:
                    raise RuntimeError("Accepted Bn input is missing or changed: " + path)
            source_files = [Path(__file__), ROOT / "scripts/research/mac-index-runtime/bench.py",
                            ROOT / "scripts/research/mac-index-runtime/opus_bench.py",
                            worker_dir / "index_mlx.py", worker_dir / "index_glossary.py",
                            args.runtime / "mlx_lm/generate.py",
                            args.runtime / "mlx_lm/generate_utils.py",
                            args.runtime / "omlx/patches/mlx_lm_mtp/batch_generator.py",
                            args.runtime / "omlx/patches/mlx_lm_mtp/prompt_priming.py",
                            args.runtime / "mlx_lm/models/cache.py"]
            worker_expected = {
                "index_mlx": accepted[str((worker_dir / "index_mlx.py").resolve())],
                "index_glossary": artifact(worker_dir / "index_glossary.py"),
            }
            Engine, worker_verification = import_verified_worker(worker_dir, worker_expected)
            save(dict(type="metadata", schema_version=1, started=time.time(),
                      worker_import_verification=worker_verification,
                      host=dict(cpu=brand, memory_bytes=int(subprocess.check_output(
                          ["sysctl", "-n", "hw.memsize"], text=True)),
                          macos=platform.mac_ver()[0], machine=platform.machine()),
                      executable=artifact(Path(sys.executable)), python=sys.version,
                      environment={k:os.environ.get(k) for k in ("OMLX_MTP_PROMPT_PRIMING", "OMLX_MTP_PRIME_WINDOW", "MLX_METAL_PATH")},
                      source_artifacts=[artifact(p) for p in source_files],
                      metrics_artifact=artifact(args.metrics), metrics_sampling="before/after snapshots, not a peak",
                      accepted_manifest=manifest, accepted_manifest_artifact=artifact(args.manifest),
                      runtime_verification=runtime_verification,
                      runtime_inventory_artifact=artifact(out / "runtime-inventory.json"),
                      reverified_against_bn=required,
                      model_artifacts=model_pins, input_case_sha256=digest_json(CASES),
                      note="Model hashing precedes load and warms the filesystem cache; this is not cold-storage timing."))
            versions = {name:importlib.metadata.version(name) for name in ("mlx", "mlx-metal")}
            if versions != {"mlx":"0.32.5", "mlx-metal":"0.32.5"}:
                raise RuntimeError("E08 requires the accepted MLX/MLX-metal 0.32.5 pair")
            loaded_at = time.perf_counter()
            engine = Engine(str(args.model))
            runtime = imported_runtime()
            for name in ("mlx.core", "mlx_lm", "omlx"):
                origin = runtime["import_origins"].get(name, {}).get("path")
                if not origin or not Path(origin).is_relative_to(args.runtime):
                    raise RuntimeError("Unexpected imported runtime origin: " + name)
            save(dict(type="loaded", load_seconds=time.perf_counter()-loaded_at,
                      versions=versions, runtime=runtime, metrics=metrics.snapshot()))
            specs = [prepare_input(engine, case) for case in CASES]
            write_json(out / "tokenized-inputs.json", dict(cases=specs,
                       eos_token_ids=list(map(int, engine.tokenizer.eos_token_ids))))
            by_id = {spec["id"]:spec for spec in specs}
            for spec in specs:
                measured(lambda s=spec:run_shipping(engine, s), type="shipping_anchor",
                         id=spec["id"], warmup=True, block="worker-anchor")
            for variant in VARIANTS:
                for spec in specs:
                    measured(lambda s=spec,v=variant:run_profile(engine, s, v),
                             type="result", id=spec["id"], warmup=True,
                             variant=variant, block="warmup-"+variant, pair=None)
            for block in schedule:
                for key in block["ids"]:
                    spec = by_id[key]
                    measured(lambda s=spec,v=block["variant"]:run_profile(engine, s, v),
                             type="result", id=key, warmup=False,
                             variant=block["variant"], block=block["block"],
                             pair=block["pair"], order_seed=block["seed"])
            result = summarize(rows, specs)
            write_json(out / "summary.json", result)
            engine.close()
            engine = None
            save(dict(type="completed", finished=time.time(), metrics=metrics.snapshot(),
                      summary_path=str(out / "summary.json")))
        except BaseException as error:
            save(dict(type="failed", finished=time.time(),
                      error_type=type(error).__name__, error=str(error)))
            raise
        finally:
            if engine is not None:
                engine.close()


if __name__ == "__main__":
    main()
