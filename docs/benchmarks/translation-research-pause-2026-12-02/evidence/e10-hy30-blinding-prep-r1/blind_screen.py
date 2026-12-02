#!/usr/bin/env python3
"""Build identity-masked Hy30 screen packets only after all three schedules finish.

Stdlib/data only. Never imports the benchmark, model, runtime or native library.
The private occurrence map preserves every run/profile/seed and exact output hash.
Use --self-check for synthetic data only; --execute-after-completion is explicit.
"""
import argparse
import collections
import hashlib
import hmac
import json
import math
import platform
import random
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SMALL = 2 * 1024 * 1024
RAW_LIMIT = 64 * 1024 * 1024
COHORTS = ("known29", "fresh8", "stress1", "supplemental_warm")
STRESS_ID = "mtp-synthetic_long_ru"
BN = "accepted-bn-index9b-mlx-mtp2"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def utf8(text):
    require(isinstance(text, str), "Output/source is not a string")
    return text.encode("utf-8", "strict")


def pairs(items):
    result = {}
    for key, value in items:
        require(key not in result, "Duplicate JSON object key")
        result[key] = value
    return result


def decode(data):
    def bad_constant(value):
        raise ValueError("Non-finite JSON value: " + value)
    return json.loads(data, object_pairs_hook=pairs, parse_constant=bad_constant)


def relative(path):
    path = Path(path)
    if not path.is_absolute():
        path = ROOT / path
    return str(path.resolve().relative_to(ROOT))


def arg(argv, flag):
    require(argv.count(flag) == 1, "Missing/duplicate argument: " + flag)
    return argv[argv.index(flag) + 1]


class Inputs:
    """Only explicit bounded files; no directory traversal or weight inspection."""
    def __init__(self):
        self.cache = {}
        self.pins = {}

    def read(self, path, limit=SMALL, expected=None):
        rel = relative(path)
        if rel not in self.cache:
            p = ROOT / rel
            require(p.is_file() and p.stat().st_size <= limit, "Missing/oversized input: " + rel)
            before = p.stat()
            data = p.read_bytes()
            after = p.stat()
            identity = lambda st: (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns)
            require(identity(before) == identity(after) and len(data) == before.st_size,
                    "Input changed while reading: " + rel)
            self.cache[rel] = data
            self.pins[rel] = dict(path=rel, bytes=len(data), sha256=digest(data),
                                  stat=list(identity(after)))
        data = self.cache[rel]
        require(len(data) <= limit, "Input exceeds requested bound")
        if expected is not None:
            require(digest(data) == expected, "Pinned input SHA mismatch: " + rel)
        return data

    def json(self, path, limit=SMALL, expected=None):
        return decode(self.read(path, limit, expected))

    def jsonl(self, path, expected=None):
        data = self.read(path, RAW_LIMIT, expected)
        rows = []
        for number, line in enumerate(data.splitlines(), 1):
            require(bool(line.strip()), "Blank line in raw evidence")
            row = decode(line)
            require(isinstance(row, dict), "Non-object JSONL record")
            rows.append((number, row, digest(line)))
        require(rows, "Empty raw evidence")
        return rows

    def unchanged(self):
        for rel, pin in self.pins.items():
            st = (ROOT / rel).stat()
            require([st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns] == pin["stat"],
                    "Input changed during packet preparation: " + rel)


def full_output(row):
    """Deduplicate exact fullest recorded UTF-8 bytes, never normalized text."""
    output = row.get("output")
    require(isinstance(output, str) and bool(output.strip()), "Missing/empty returned output")
    require(digest(utf8(output)) == row.get("output_sha256"), "Returned-output SHA mismatch")
    if "raw_output" in row:
        raw = row["raw_output"]
        require(digest(utf8(raw)) == row.get("raw_output_sha256"), "Raw-output SHA mismatch")
        require(raw.strip() == output, "Unexpected raw/returned output relationship")
        return raw, "raw_output"
    return output, "output"


def result_population(rows, run, metadata, warm):
    expected = {(p, key) for p in range(1, run["expected_passes"] + 1)
                for key in run["expected_ids"]}
    measured = []
    warm_rows = []
    for line, row, line_sha in rows:
        require(row.get("type") in ("metadata", "loaded", "result", "completed"),
                "Unaccounted record type; explicit successor needed")
        if row.get("type") != "result":
            require("output" not in row and "raw_output" not in row, "Unaccounted output-bearing record")
            continue
        require(type(row.get("pass_number")) is int and type(row.get("warmup")) is bool,
                "Invalid pass/warmup marker")
        require(row.get("code") == 0, "Nonzero result cannot be silently omitted")
        require(type(row.get("thermal_valid")) is bool, "Missing thermal validity")
        full_output(row)
        entry = (line, row, line_sha)
        (warm_rows if row["warmup"] else measured).append(entry)
    keys = [(row["pass_number"], row["id"]) for _, row, _ in measured]
    require(len(keys) == len(set(keys)) and set(keys) == expected, "Measured coverage mismatch")
    require(all(row["thermal_valid"] for _, row, _ in measured), "Measured thermal invalidity")
    warm_keys = [(row["pass_number"], row["id"]) for _, row, _ in warm_rows]
    require(warm_keys == [(0, x["id"]) for x in warm], "Warm coverage/order mismatch")
    expected_orders = []
    seed = int(arg(run["argv"], "--order-seed"))
    for number in range(1, run["expected_passes"] + 1):
        ids = list(run["expected_ids"])
        random.Random(seed + number - 1).shuffle(ids)
        expected_orders.append(dict(seed=seed + number - 1, ids=ids))
    require(metadata.get("measured_orders") == expected_orders, "Frozen measured order mismatch")
    require([key for _, key in keys] == [key for order in expected_orders for key in order["ids"]],
            "Actual measured order mismatch")
    all_results = [row for _, row, _ in rows if row.get("type") == "result"]
    require([x["warmup"] for x in all_results] == [True] * len(warm) + [False] * len(measured),
            "Warm/measured phases interleaved")
    require([x.get("first_after_load") for x in all_results] ==
            [True] + [False] * (len(all_results) - 1), "First-use marker mismatch")
    return measured, warm_rows


def answer_label(index):
    label = ""
    index += 1
    while index:
        index, rem = divmod(index - 1, 26)
        label = chr(65 + rem) + label
    return label


def mask_cases(cases, occurrences, key):
    """No run/profile/seed/order/frequency field is copied into a public packet."""
    packets = {cohort: dict(schema=1, cohort=cohort, cases=[]) for cohort in COHORTS}
    mappings = []
    by_case = collections.defaultdict(list)
    for occurrence in occurrences:
        by_case[occurrence["case_id"]].append(occurrence)
    for case in cases:
        values = by_case[case["original_id"]]
        require(values, "Case has no retained output")
        unique = {}
        for occurrence in values:
            data = utf8(occurrence["full_text"])
            unique.setdefault(data, []).append(occurrence)
        # Secret fixed before reading outputs. Sorting is independent for each case.
        ordered = sorted(unique, key=lambda data: (
            hmac.new(key, utf8(case["public_id"]) + b"\0" + data, hashlib.sha256).digest(), data))
        answers = []
        mapping = dict(id=case["public_id"], original_id=case["original_id"],
                       cohort=case["cohort"], source_text_sha256=digest(utf8(case["text"])),
                       source=case["text"], target=case["target"], answers=[])
        for index, data in enumerate(ordered):
            label = answer_label(index)
            answers.append(dict(label=label, text=data.decode("utf-8"), text_sha256=digest(data)))
            entries = []
            for value in unique[data]:
                entry = dict(value)
                del entry["full_text"]
                entries.append(entry)
            mapping["answers"].append(dict(label=label, text_sha256=digest(data),
                                           bytes=len(data), occurrences=entries))
        packets[case["cohort"]]["cases"].append(dict(
            id=case["public_id"], source_language="ru" if case["target"] == "en" else "en",
            target_language=case["target"], source=case["text"],
            source_text_sha256=digest(utf8(case["text"])), answers=answers))
        mappings.append(mapping)
    require(set(by_case) == {case["original_id"] for case in cases}, "Unknown output case")
    require(sum(len(a["occurrences"]) for c in mappings for a in c["answers"]) == len(occurrences),
            "Not every occurrence was mapped exactly once")
    refs = [(x["result_path"], x["line"]) for x in occurrences]
    require(len(refs) == len(set(refs)), "Duplicated occurrence reference")
    return packets, mappings


def metadata_check(meta, loaded, run, context, inputs):
    argv = run["argv"]
    is_bn = run["variant"] == BN
    profile = None if is_bn else dict(
        mode=arg(argv, "--sampler-mode"), seed=int(arg(argv, "--sampling-seed")),
        stop=arg(argv, "--stop-profile"), native_control="--native-control" in argv)
    require(meta.get("type") == "metadata" and loaded.get("type") == "loaded", "Missing metadata/load")
    require(meta.get("label") == run["id"] and meta.get("engine") == ("mlx" if is_bn else "gguf"),
            "Run identity/engine mismatch")
    require(meta.get("script_sha256") == context["bench_sha"], "Bench source mismatch")
    require(meta.get("model") == arg(argv, "--model"), "Model path differs from frozen command")
    expected_model = context["bn_model_directory"] if is_bn else str(ROOT / context["hy_model"]["path"])
    require(Path(meta["model"]).resolve() == Path(expected_model).resolve(), "Actual model path not bound to accepted manifest")
    require(meta.get("executable") == argv[0], "Interpreter differs from frozen command")
    require(meta.get("repeats") == run["expected_passes"] and meta.get("case_ids") == run["expected_ids"],
            "Metadata expected-case mismatch")
    require(meta.get("corpus_cases") == len(run["expected_ids"]) and
            meta.get("corpus_total_cases") == len(run["expected_ids"]), "Unexpected subset")
    require(meta.get("corpus_sha256") == digest(inputs.read(arg(argv, "--corpus"))), "Corpus SHA mismatch")
    require([x["id"] for x in inputs.json(arg(argv, "--corpus"))["cases"]] == run["expected_ids"],
            "Scheduled IDs are not exact frozen corpus IDs")
    manifest = inputs.json(arg(argv, "--manifest"))
    require(meta.get("manifest_sha256") == digest(inputs.read(arg(argv, "--manifest"))) and
            meta.get("manifest") == manifest, "Embedded manifest mismatch")
    require(meta.get("metrics_sha256") == context["metrics_sha"], "Metrics source pin mismatch")
    if is_bn:
        require(meta.get("prompt_profile") == "index" and meta.get("library") is None,
                "Bn prompt/native path mismatch")
        require(meta.get("worker_sha256") == context["worker_sha"], "Bn worker SHA mismatch")
        require(meta.get("python_paths") == [arg(argv, "--python-path")], "Bn runtime path mismatch")
        runtime = loaded.get("runtime")
        require(isinstance(runtime, dict) and runtime.get("versions", {}).get("mlx") == "0.32.5",
                "Bn runtime does not report accepted MLX version")
    else:
        spec = meta.get("prompt_spec", {})
        sampler = spec.get("research_sampler", {})
        expected_library = context["control_sha"] if profile["native_control"] else context["library_sha"]
        require(meta.get("library") == arg(argv, "--library") and
                meta.get("library_sha256") == expected_library, "Native library pin mismatch")
        require(meta.get("model_bytes") == context["hy_model"]["bytes"], "Hy30 recorded model size mismatch")
        require(meta.get("prompt_profile") == "hymt3-30b" and
                spec.get("profile_script_sha256") == context["profile_sha"], "Prompt source mismatch")
        for field in ("revision", "chat_template_sha256", "license_sha256"):
            expected = context["model_manifest"]["base_revision" if field == "revision" else field]
            require(spec.get(field) == expected, "Hy30 metadata pin mismatch: " + field)
        require(sampler.get("wrapper_sha256") == context["wrapper_sha"] and
                sampler.get("mode") == profile["mode"] and sampler.get("seed") == profile["seed"] and
                sampler.get("stop_profile") == profile["stop"] and
                sampler.get("runtime_profile") == ("production-control" if profile["native_control"] else "isolated-research") and
                sampler.get("budget_profile") == "product2048" and
                sampler.get("requested_limits") == [2048, 1536, 0], "Sampler/wrapper metadata mismatch")
    return dict(variant=run["variant"], profile=profile,
                metadata_sha256=digest(json.dumps(meta, sort_keys=True, ensure_ascii=False).encode()),
                library_sha256=meta.get("library_sha256"), worker_sha256=meta.get("worker_sha256"),
                manifest_sha256=meta["manifest_sha256"],
                reported_runtime=loaded.get("runtime"))


def native_smoke_audit(inputs, descriptor, context):
    rows = inputs.jsonl(descriptor["paths"]["native_smoke"], descriptor["deferred_native_smoke_sha256"])
    first, last = rows[0][1], rows[-1][1]
    require(first.get("type") == "metadata" and last.get("type") == "completed" and
            last.get("two_engine_check") is True, "Native smoke incomplete")
    require(not any(row.get("type") in ("failed", "watchdog", "not-run") for _, row, _ in rows),
            "Native smoke contains an unsuccessful/incomplete attempt")
    checks = [row for _, row, _ in rows if row.get("type") == "check"]
    require(len(checks) == last.get("checks") and all(row.get("passed") is True for row in checks),
            "Native smoke check coverage/failure")
    require(first.get("script_sha256") == context["smoke_script_sha"] and
            first.get("library_sha256") == context["library_sha"] and
            first.get("native_control_sha256") == context["control_sha"] and
            first.get("preparation_manifest_sha256") == context["prepared_manifest_sha"],
            "Native smoke source/runtime pins mismatch")
    require(first.get("model", {}).get("sha256_actual") == context["hy_model"]["sha256"] and
            first.get("model", {}).get("full_sha_verified") is True, "Native smoke model SHA evidence mismatch")
    require(Path(first["model"]["path"]).resolve() == (ROOT / context["hy_model"]["path"]).resolve(),
            "Native smoke model path differs from accepted manifest")
    controls = {r["case"]["id"]: r for _, r, _ in rows if r.get("type") == "control-output"}
    research = {r["case"]["id"]: r for _, r, _ in rows if r.get("type") == "research-output"}
    expected = {c["id"]: c for c in descriptor["native_smoke_cases"]}
    require(len(controls) == len(research) == len(expected) and set(controls) == set(research) == set(expected),
            "Native smoke production/research case coverage")
    parity = []
    for case_id, case in expected.items():
        a, b = controls[case_id], research[case_id]
        require(a.get("case") == b.get("case") == case and a.get("code") == b.get("code") == 0,
                "Native smoke case or status mismatch")
        raw_a, _ = full_output(a)
        raw_b, _ = full_output(b)
        require(raw_a == raw_b, "Native smoke raw production/research mismatch")
        parity.append(dict(id=case_id, technical_only=case.get("technical_only", False),
                           raw_sha256=digest(utf8(raw_a)), exact=True))
    return dict(checks=len(checks), two_engine_check=True, raw_pair_count=len(parity),
                parity=parity, scope="Separate native functional evidence; not screen semantic cases")


def compare_profiles(occurrences, left, right, cases):
    result = []
    for case in cases:
        if case["cohort"] == "supplemental_warm":
            continue
        def signatures(variant):
            return sorted({(x["full_text_sha256"], x["output_sha256"], x["prompt_tokens"])
                           for x in occurrences if x["case_id"] == case["original_id"] and
                           x["variant"] == variant and x["phase"] == "measured"})
        a, b = signatures(left), signatures(right)
        require(a and b, "Missing profile comparison case")
        result.append(dict(id=case["original_id"], left_observed=a, right_observed=b,
                           all_observed_equal=a == b))
    return dict(left=left, right=right, cases=result,
                all_observed_equal=all(x["all_observed_equal"] for x in result))


def build(output):
    inputs = Inputs()
    freeze = inputs.json(HERE / "source-manifest.json")
    inputs.read(__file__, expected=freeze["helper_sha256"])
    descriptor = inputs.json(HERE / "input-pins.private.json", expected=freeze["inputs_sha256"])
    key_data = inputs.read(HERE / "label-key.private-until-review.hex", expected=freeze["label_key_sha256"])
    key = bytes.fromhex(key_data.decode().strip())
    require(len(key) == 32, "Invalid private permutation key")
    output = Path(output).resolve()
    output.relative_to(ROOT / ".build")
    require(not output.exists() and output != HERE and not output.is_relative_to(HERE),
            "Output must be a fresh separate owned directory")
    for pin in descriptor["pins"]:
        data = inputs.read(pin["path"], SMALL, pin["sha256"])
        require(len(data) == pin["bytes"], "Pinned small input size mismatch")
    paths = descriptor["paths"]
    screen = ROOT / paths["screen"]
    plan = inputs.json(paths["plan"])
    require(plan["sequence"] == ["greedy", "fresh", "profiles"], "Unexpected schedule scope")
    known = inputs.json(screen / "known-corpus.json")["cases"]
    fresh = inputs.json(screen / "fresh-corpus.json")["cases"]
    combined = inputs.json(screen / "profile-screen-corpus.json")
    require(combined["cases"] == known + fresh, "Combined corpus is not exact known + fresh")
    require(combined["cohorts"] == dict(known=[x["id"] for x in known], fresh=[x["id"] for x in fresh]),
            "Combined cohort map mismatch")
    cases = []
    counters = collections.Counter()
    for cohort, group in [("known29", [x for x in known if x["id"] != STRESS_ID]),
                          ("fresh8", fresh), ("stress1", [x for x in known if x["id"] == STRESS_ID]),
                          ("supplemental_warm", descriptor["warm_cases"])]:
        for case in group:
            counters[cohort] += 1
            cases.append(dict(original_id=case["id"], target=case["target"], text=case["text"], cohort=cohort,
                              public_id={"known29": "K", "fresh8": "F", "stress1": "S",
                                         "supplemental_warm": "W"}[cohort] + "%03d" % counters[cohort]))
    require(dict(counters) == descriptor["expected"]["cohorts"], "Frozen cohort size mismatch")
    by_id = {c["original_id"]: c for c in cases}
    require(len(by_id) == len(cases) and all(c["target"] in ("en", "ru") for c in cases), "Invalid/overlapping case IDs")
    bn = inputs.json(paths["bn_manifest"])
    bnfiles = {x["path"]: x for x in bn["files"]}
    require(bn.get("status") == "PASS", "Fresh Bn verification not PASS")
    prepared = inputs.json(paths["prepared_manifest"])
    built = inputs.json(paths["build_receipt"])
    model = inputs.json(paths["model_manifest"])
    require(model.get("full_sha_verified") is True and len(model["artifacts"]) == 1, "Hy30 model receipt incomplete")
    hashes = {x["path"]: x["sha256"] for x in descriptor["pins"]}
    source_dir = "scripts/research/mac-index-runtime/"
    bn_model_parents = {str((ROOT / x["path"]).parent) for x in bn["files"] if x["path"].startswith("model-store/")}
    require(len(bn_model_parents) == 1, "Ambiguous accepted Bn model root")
    context = dict(bn_model_directory=next(iter(bn_model_parents)),
        bench_sha=hashes[source_dir + "bench.py"], wrapper_sha=hashes[source_dir + "hy30_bench.py"],
        profile_sha=hashes[source_dir + "hy30_profile.py"], smoke_script_sha=hashes[source_dir + "hy30_native_smoke.py"],
        worker_sha=bnfiles["shared/native/IndexMLX/index_mlx.py"]["sha256"],
        metrics_sha=bnfiles[".build/mac-index-runtime/libmetrics.dylib"]["sha256"],
        library_sha=built["sha256"], control_sha=prepared["native_control_library"]["sha256"],
        hy_model=model["artifacts"][0], model_manifest=model,
        prepared_manifest_sha=hashes[paths["prepared_manifest"]])
    # Complete all receipts before opening any measured output.
    scheduled = []
    for name in plan["sequence"]:
        config_path = screen / (name + "-schedule.json")
        config = inputs.json(config_path)
        state = inputs.json(screen / (name + "-receipts/state.json"))
        copied = inputs.json(screen / (name + "-receipts/schedule.json"))
        require(state.get("status") == "completed" and copied == config, "Series incomplete/copied schedule differs")
        require(state.get("config_sha256") == digest(inputs.read(config_path)) and
                state.get("runner_sha256") == hashes[source_dir + "run_series.py"], "Series receipt pin mismatch")
        require([r["id"] for r in state["runs"]] == [r["id"] for r in config["runs"]], "Run receipt coverage mismatch")
        for run, receipt in zip(config["runs"], state["runs"]):
            require(receipt.get("status") == "completed" and receipt.get("exit_code") == 0 and
                    receipt.get("skipped_results") == 0 and receipt.get("result") == run["result"] and
                    receipt.get("variant") == run["variant"], "Incomplete/nonmatching run receipt")
            require(run["expected_passes"] == 1 and not run.get("allowed_skips"), "Unplanned repeats/skips")
            require(relative(run["result"]).startswith(paths["screen"] + "/"), "Result outside frozen screen")
            require(arg(run["argv"], "--output") == run["result"] and arg(run["argv"], "--label") == run["id"],
                    "Frozen argv/result identity mismatch")
            scheduled.append((name, run, receipt))
    require(len(scheduled) == descriptor["expected"]["runs"], "Unexpected run count")
    occurrences = []
    run_audits = []
    for name, run, receipt in scheduled:
        rows = inputs.jsonl(run["result"], receipt["jsonl_sha256"])
        require(rows[-1][1].get("type") == "completed", "Raw does not end with completed")
        require(collections.Counter(r.get("type") for _, r, _ in rows) ==
                {"metadata": 1, "loaded": 1, "result": len(run["expected_ids"]) + 2, "completed": 1},
                "Raw schema/record counts differ from fixed harness")
        metadata, loaded = rows[0][1], rows[1][1]
        run_audit = metadata_check(metadata, loaded, run, context, inputs)
        measured, warm_rows = result_population(rows, run, metadata, descriptor["warm_cases"])
        require(receipt.get("measured_results") == len(measured), "Receipt/raw measured count mismatch")
        run_audit.update(schedule=name, run=run["id"], result=relative(run["result"]),
                         result_sha256=receipt["jsonl_sha256"], measured=len(measured), warm=len(warm_rows))
        run_audits.append(run_audit)
        for line, row, line_sha in measured + warm_rows:
            case = by_id[row["id"]]
            require(row.get("target") == case["target"], "Result direction mismatch")
            text, field = full_output(row)
            profile = run_audit["profile"]
            if profile and not profile["native_control"]:
                config = row.get("research_config", {})
                expected = dict(mode=int(profile["mode"] == "readme"), seed=profile["seed"], temperature=.7,
                                top_k=-1, top_p=1., repetition=1., stop_profile=int(profile["stop"] == "hf30"))
                require(set(config) == set(expected) and all(
                    type(config[k]) in (int, float) and math.isclose(config[k], v, rel_tol=1e-6, abs_tol=1e-7)
                    for k, v in expected.items()), "Actual research sampler readback mismatch")
                require(row.get("actual_limits") == dict(context=2048, prompt_cap=1536, max_generated=0),
                        "Actual research budget mismatch")
                diagnostic = row.get("research_diagnostics", {})
                require(set(diagnostic) == {"last_sampled_token", "stop_token", "sampled_count", "decoded_count"},
                        "Missing research stop evidence")
                if profile["stop"] == "hf30":
                    require(diagnostic["stop_token"] == 120025, "HF stop ID mismatch")
            occurrences.append(dict(case_id=row["id"], schedule=name, run_id=run["id"], variant=run["variant"],
                profile=profile, phase="warmup" if row["warmup"] else "measured", pass_number=row["pass_number"],
                result_path=relative(run["result"]), result_sha256=receipt["jsonl_sha256"], line=line,
                line_sha256_without_newline=line_sha, target=case["target"],
                source_text_sha256=digest(utf8(case["text"])), full_text=text, full_text_field=field,
                full_text_sha256=digest(utf8(text)), output_sha256=row["output_sha256"],
                raw_output_sha256=row.get("raw_output_sha256"), output_bytes=len(utf8(row["output"])),
                full_text_bytes=len(utf8(text)), prompt_tokens=row["prompt_tokens"], code=row["code"],
                thermal_valid=row["thermal_valid"], research_diagnostics=row.get("research_diagnostics")))
    counts = collections.Counter(x["phase"] for x in occurrences)
    require(counts == {"measured": descriptor["expected"]["measured_results"],
                       "warmup": descriptor["expected"]["warm_results"]}, "Whole-screen occurrence coverage mismatch")
    smoke = native_smoke_audit(inputs, descriptor, context)
    packets, mapping = mask_cases(cases, occurrences, key)
    stability = []
    for case in cases:
        for variant in sorted({x["variant"] for x in occurrences if x["case_id"] == case["original_id"]}):
            values = [x for x in occurrences if x["case_id"] == case["original_id"] and x["variant"] == variant]
            stability.append(dict(id=case["original_id"], variant=variant, occurrences=len(values),
                unique_full_sha256=sorted({x["full_text_sha256"] for x in values}),
                unique_returned_sha256=sorted({x["output_sha256"] for x in values})))
    private_audit = dict(schema=1, status="COMPLETE_STRUCTURE_AND_PROVENANCE_AUDIT",
        source_freeze_sha256=digest(inputs.read(HERE / "source-manifest.json")),
        run_audits=run_audits, source_and_raw_pins=[{k: v for k, v in x.items() if k != "stat"} for x in inputs.pins.values()],
        native_smoke=smoke, stability=stability,
        production_research_greedy_parity=compare_profiles(occurrences, "hy30-production", "hy30-greedy-native", cases),
        native_HF_stop_parity=compare_profiles(occurrences, "hy30-greedy-native", "hy30-greedy-hf", cases),
        conditioning_results=0, conditioning_reason="Frozen bench saves only two warmups and one measured pass.",
        policy="All measured controls/repeats/seeds plus all warm unique values retained; no best seed or successful subset chosen.",
        limits=["Preparer sees identities and must not claim blinded semantic review.",
                "Native smoke examples remain separate technical evidence, not screen quality cases.",
                "Full raw strings are retained. Bn lacks a separate native-style raw_output field; its complete recorded output is used.",
                "No speed/drift calculation, model/runtime rehash, model loading or acceptance decision is performed.",
                "Historical source/output exposure can limit reviewer blinding; reviewers must state prior exposure."])
    coverage = dict(schema=1, status="ALL_SCREEN_OUTPUT_OCCURRENCES_COVERED",
        source_freeze_sha256=private_audit["source_freeze_sha256"], measured_occurrences=counts["measured"],
        supplemental_warm_occurrences=counts["warmup"], conditioning_occurrences=0,
        case_counts=dict(counters), distinct_answers={k: sum(len(c["answers"]) for c in p["cases"]) for k, p in packets.items()},
        text_policy="Exact UTF-8 raw_output when recorded, otherwise exact output; no normalization.",
        deduplication="Only identical full answer bytes within the same case; all origins retained privately.",
        masking="Per-case independent deterministic permutation; labels have no global profile identity. Frequencies and origins omitted.",
        review="Review every answer and shared error; keep ordinary known, fresh, stress and supplemental cohorts separate.")
    inputs.unchanged()
    output.mkdir(parents=True, mode=0o700, exist_ok=False)
    def write(name, value):
        p = output / name
        with p.open("x") as stream:
            json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
            stream.write("\n")
        p.chmod(0o444)
        return dict(path=name, bytes=p.stat().st_size, sha256=digest(p.read_bytes()))
    public = [write(k + ".json", p) for k, p in packets.items()]
    public.append(write("coverage.json", coverage))
    private = [write("mapping.private-until-review.json", dict(schema=1, cases=mapping)),
               write("audit.private-until-review.json", private_audit)]
    key_path = output / "label-key.private-until-review.hex"
    with key_path.open("xb") as stream:
        stream.write(key_data)
    key_path.chmod(0o400)
    private.append(dict(path=key_path.name, bytes=len(key_data), sha256=digest(key_data)))
    inputs.unchanged()
    manifest = write("packet-manifest.json", dict(schema=1, status="FROZEN_BLIND_PACKETS",
        public_files=public, private_files=private, instructions="Do not open private files before both semantic reviews freeze."))
    return dict(status="FROZEN_BLIND_PACKETS", output=relative(output),
                manifest_sha256=manifest["sha256"], public_files=public,
                measured_occurrences=counts["measured"], warm_occurrences=counts["warmup"],
                private_mapping_printed=False)


def self_check():
    """Small synthetic evidence checks only; no real corpus or output files read."""
    checks = []
    key = bytes(range(32))
    cases = [dict(original_id="c1", public_id="K001", cohort="known29", text="Источник", target="en"),
             dict(original_id="c2", public_id="F001", cohort="fresh8", text="Source", target="ru")]
    values = []
    for i, (case_id, text, variant) in enumerate([
        ("c1", "same", "p1"), ("c1", "same", "p2"), ("c1", "same\n", "p3"),
        ("c1", "different", "p1"), ("c2", "same", "p1"), ("c2", "same", "p2")]):
        values.append(dict(case_id=case_id, full_text=text, variant=variant, seed=10+i,
                           result_path="synthetic", line=i+1, full_text_sha256=digest(utf8(text))))
    a, mapping = mask_cases(cases, values, key)
    b, _ = mask_cases(cases, list(reversed(values)), key)
    require(a == b, "Label order depends on input order")
    checks.append("labels_deterministic_independent_of_occurrence_order")
    require(len(a["known29"]["cases"][0]["answers"]) == 3, "Whitespace was normalized/different answer dropped")
    checks.append("distinct_bytes_and_repeat_instability_preserved")
    require(len(a["fresh8"]["cases"][0]["answers"]) == 1, "Cross-case or identical dedup error")
    checks.append("same_case_only_exact_dedup")
    require(sum(len(z["occurrences"]) for c in mapping for z in c["answers"]) == 6, "Occurrence loss")
    checks.append("every_profile_seed_occurrence_mapped")
    def keys(value):
        if isinstance(value, dict):
            return set(value) | set().union(*(keys(v) for v in value.values()))
        if isinstance(value, list):
            return set().union(*(keys(v) for v in value)) if value else set()
        return set()
    require(not keys(a) & {"variant", "seed", "profile", "run_id", "seconds", "occurrences"}, "Identity leakage")
    checks.append("public_key_allowlist_no_profile_seed_frequency_timing")
    row = dict(output="same", output_sha256=digest(b"same"), raw_output="same\n", raw_output_sha256=digest(b"same\n"))
    require(full_output(row) == ("same\n", "raw_output"), "Full raw not selected")
    checks.append("full_recorded_raw_bytes_preferred")
    bad = dict(row, output_sha256="0"*64)
    try:
        full_output(bad)
    except ValueError:
        checks.append("corrupt_output_hash_rejected")
    else:
        raise AssertionError("Corrupt output hash accepted")
    try:
        mask_cases(cases, values + [values[0]], key)
    except ValueError:
        checks.append("duplicate_occurrence_reference_rejected")
    else:
        raise AssertionError("Duplicate occurrence accepted")
    require(answer_label(0) == "A" and answer_label(25) == "Z" and answer_label(26) == "AA", "Label overflow")
    checks.append("more_than_26_unique_answers_supported")
    warm = [dict(id="w1"), dict(id="w2")]
    run = dict(expected_passes=1, expected_ids=["c1", "c2"], argv=["--order-seed", "23"])
    order = list(run["expected_ids"]); random.Random(23).shuffle(order)
    meta = dict(type="metadata", measured_orders=[dict(seed=23, ids=order)])
    rows = [(1, meta, "m"), (2, dict(type="loaded"), "l")]
    for i, identifier in enumerate(["w1", "w2"] + order):
        r = dict(type="result", id=identifier, pass_number=0 if i < 2 else 1,
                 warmup=i < 2, first_after_load=i == 0, code=0, thermal_valid=True,
                 output="ok", output_sha256=digest(b"ok"))
        rows.append((i+3, r, "r"))
    rows.append((7, dict(type="completed"), "c"))
    m, w = result_population(rows, run, meta, warm)
    require(len(m) == len(w) == 2, "Synthetic population accepted incorrect counts")
    checks.append("complete_measured_and_warm_population_accepted")
    for title, changed in [("missing_measured_rejected", [x for x in rows if x[1].get("id") != "c1"]),
                           ("missing_warm_rejected", [x for x in rows if x[1].get("id") != "w1"]),
                           ("duplicate_measured_rejected", rows[:-1] + [rows[-2], rows[-1]])]:
        try:
            result_population(changed, run, meta, warm)
        except ValueError:
            checks.append(title)
        else:
            raise AssertionError(title)
    return dict(schema=1, status="SYNTHETIC_SOURCE_CHECKS_PASS", checks=checks,
                helper_sha256=digest(Path(__file__).read_bytes()), actual_result_reads=0,
                runtime_imports=False, model_execution=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--self-check", action="store_true")
    mode.add_argument("--execute-after-completion", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    require(platform.system() == "Darwin" and
            subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip() == "Apple M1 Max",
            "Designated M1 Max required")
    if args.self_check:
        result = self_check()
        args.output.resolve().relative_to(HERE)
        with args.output.open("x") as stream:
            json.dump(result, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
        print(json.dumps(dict(status=result["status"], checks=len(result["checks"]),
                              sha256=digest(args.output.read_bytes()), actual_result_reads=0)))
    else:
        print(json.dumps(build(args.output), ensure_ascii=False))


if __name__ == "__main__":
    main()
