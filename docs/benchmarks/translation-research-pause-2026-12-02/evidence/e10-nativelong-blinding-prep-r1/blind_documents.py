#!/usr/bin/env python3
"""Frozen data-only NativeLong document masking; explicit GO only after completion.
No model/runtime/helper imports, generation, subprocess inference or binary hashing.
Only --self-check may run before the completed candidate screen is authorized.
"""
import argparse
import collections
import hashlib
import hmac
import json
import platform
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
BASE = HERE.parent
SMALL = 2 * 1024 * 1024
RAW_LIMIT = 16 * 1024 * 1024
COHORTS = {"known-prior-context-corpus": "known3",
           "new-e10-document-screen": "fresh4"}


def need(ok, message):
    if not ok:
        raise ValueError(message)


def digest(value):
    return hashlib.sha256(value).hexdigest()


def utf8(value):
    need(isinstance(value, str), "Source/output must be a string")
    return value.encode("utf-8", "strict")


def object_pairs(items):
    result = {}
    for key, value in items:
        need(key not in result, "Duplicate JSON object key")
        result[key] = value
    return result


def decode(data):
    def nonfinite(value):
        raise ValueError("Non-finite JSON value: " + value)
    return json.loads(data, object_pairs_hook=object_pairs, parse_constant=nonfinite)


class Evidence:
    def __init__(self):
        self.data = {}
        self.pins = {}

    def read(self, value, limit=SMALL, expected=None):
        path = Path(value)
        path = (ROOT / path).resolve() if not path.is_absolute() else path.resolve()
        need(path.is_relative_to(ROOT), "Evidence outside project")
        name = str(path.relative_to(ROOT))
        if name not in self.data:
            before = path.stat()
            need(path.is_file() and before.st_size <= limit, "Missing/oversized evidence: " + name)
            raw = path.read_bytes()
            after = path.stat()
            identity = lambda st: [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns]
            need(identity(before) == identity(after) and len(raw) == before.st_size,
                 "Evidence changed while reading: " + name)
            self.data[name] = raw
            self.pins[name] = dict(path=name, bytes=len(raw), sha256=digest(raw),
                                   stat=identity(after))
        raw = self.data[name]
        need(len(raw) <= limit, "Evidence exceeds requested bound")
        if expected is not None:
            need(digest(raw) == expected, "Pinned evidence differs: " + name)
        return raw

    def json(self, value, expected=None):
        return decode(self.read(value, expected=expected))

    def jsonl(self, value, expected=None):
        raw = self.read(value, RAW_LIMIT, expected)
        result = []
        for number, line in enumerate(raw.splitlines(), 1):
            need(bool(line.strip()), "Blank line in raw evidence")
            row = decode(line)
            need(isinstance(row, dict), "Non-object JSONL row")
            result.append(dict(line=number, row_sha256=digest(line), row=row))
        need(result, "Empty results")
        return result

    def unchanged(self):
        for name, old in self.pins.items():
            path = ROOT / name
            stat = path.stat()
            need([stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns] == old["stat"]
                 and digest(path.read_bytes()) == old["sha256"],
                 "Evidence changed before publication: " + name)


def same_pin(value, pin):
    return (value["path"], value["bytes"], value["sha256"]) == (
        pin["path"], pin["bytes"], pin["sha256"])


def completed_rows(rows, series, plan, cases):
    need(rows[0]["row"]["type"] == "metadata"
         and rows[-1]["row"]["type"] == "completed", "Unfinished " + series)
    counts = collections.Counter(x["row"]["type"] for x in rows)
    need(counts["metadata"] == counts["completed"] == 1 and counts["failed"] == 0,
         "Failed/ambiguous completion: " + series)
    docs = [x for x in rows if x["row"]["type"] == "document"]
    expected = [(x["case_id"], x["repeat"]) for x in plan["schedule"]]
    need(len(expected) == 14 and len(set(expected)) == 14
         and [(x["row"]["case_id"], x["row"]["repeat"]) for x in docs] == expected,
         "Wrong order/missing/duplicate documents: " + series)
    need(set(expected) == {(case, repeat) for case in cases for repeat in (1, 2)},
         "Not exactly two repetitions of all seven cases")
    for item in docs:
        row = item["row"]
        case = cases[row["case_id"]]
        need(row["run_id"] == case["id"] + "-r" + str(row["repeat"]),
             "Run ID differs from frozen schedule")
        for field in ("cohort", "layout", "source", "target"):
            need(row[field] == case[field], "Case metadata differs: " + field)
    end = rows[-1]["row"]
    if series == "bn":
        need(end["documents"] == 14, "Bn completion count differs")
    else:
        need(end["status"] == "requires_quality_review"
             and end["complete"] + end["budget_rejected"] + end["incomplete"] == 14,
             "Candidate completion count/status differs")
    controls = [x for x in rows if x["row"]["type"] == "control"]
    expected_controls = [(phase, c["id"]) for phase in ("warmup", "before", "after")
                         for c in plan["controls"]]
    need([(x["row"]["phase"], x["row"]["case_id"]) for x in controls] == expected_controls,
         "Control coverage differs: " + series)
    return docs, dict(counts)


def operation_gate(receipt, plan_path, producer_path, python_path):
    need(receipt.get("host_id") == "m1-max" and receipt.get("status") == "completed"
         and receipt.get("exit_code") == 0 and not receipt.get("timed_out", False),
         "Actual outer command did not complete successfully")
    argv = receipt["argv"]
    need(argv.count("--plan") == 1 and "run" in argv and python_path in argv,
         "Wrong document operation argv")
    cwd = Path(receipt["cwd"]).resolve()
    resolve = lambda value: (cwd / value).resolve()
    need(resolve(argv[argv.index("--plan") + 1]) == Path(plan_path).resolve(),
         "Operation used another plan")
    need(any(resolve(x) == Path(producer_path).resolve() for x in argv
             if x.endswith(".py")), "Operation used another producer")


def masked(cases, occurrences, key):
    """Deduplicate exact output UTF-8 bytes within a case, never across cases."""
    packets = {name: [] for name in COHORTS.values()}
    mapping = []
    for cohort, public_cohort in COHORTS.items():
        subset = sorted((x for x in cases.values() if x["cohort"] == cohort),
                        key=lambda x: hmac.digest(key, b"case\0" + utf8(x["id"]), "sha256"))
        for index, case in enumerate(subset, 1):
            public_id = ("K" if public_cohort == "known3" else "F") + f"{index:02d}"
            selected = [x for x in occurrences if x["case_id"] == case["id"]]
            need(len(selected) == 4, "Each case must retain four raw occurrences")
            groups = {}
            for origin in selected:
                groups.setdefault(utf8(origin["output"]), []).append(origin)
            ordered = sorted(groups, key=lambda raw: hmac.digest(
                key, b"answer\0" + utf8(case["id"]) + b"\0" + raw, "sha256"))
            answers = []
            for number, raw in enumerate(ordered):
                label = chr(ord("A") + number)
                text = raw.decode("utf-8", "strict")
                answers.append(dict(label=label, output=text, output_sha256=digest(raw)))
                mapping.append(dict(public_id=public_id, label=label, case_id=case["id"],
                                    output_sha256=digest(raw), output=text,
                                    origins=groups[raw]))
            source = "\n\n".join(case["blocks"])
            packets[public_cohort].append(dict(
                id=public_id, cohort=public_cohort, source_language=case["source"],
                target_language=case["target"], layout=case["layout"],
                source_blocks=list(case["blocks"]), source_text=source,
                source_sha256=digest(utf8(source)), answers=answers))
    need(sum(len(x["origins"]) for x in mapping) == len(occurrences) == 28,
         "Lost or duplicated raw output origin")
    return packets, mapping


def execute(args):
    evidence = Evidence()
    freeze = evidence.json(HERE / "source-manifest.json")
    for record in freeze["files"]:
        evidence.read(HERE / record["path"], expected=record["sha256"])
    descriptor = evidence.json(HERE / "input-pins.private.json")
    need(descriptor["schema"] == "kat.nativelong.masking-inputs.v1",
         "Wrong input descriptor")
    records = descriptor["inputs"]
    values = {}
    for name, record in records.items():
        raw = evidence.read(record["path"], expected=record["sha256"])
        need(len(raw) == record["bytes"], "Input byte count differs")
        if name not in ("candidate_producer", "bn_producer"):
            values[name] = decode(raw)
    plan, bnplan = values["candidate_plan"], values["bn_plan"]
    need(same_pin(plan["bn_plan"], records["bn_plan"])
         and same_pin(plan["corpus"], records["corpus"])
         and same_pin(plan["bridge_manifest"], records["bridge_manifest"]),
         "Plan pins are not the descriptor pins")
    need(plan["schedule"] == bnplan["schedule"] and plan["controls"] == bnplan["controls"],
         "Baseline/candidate source order or controls differ")
    cases_list = values["corpus"]["cases"]
    need(cases_list == values["known_corpus"]["cases"] + values["fresh_corpus"]["cases"],
         "Whole-document source differs from the baseline corpus")
    cases = {x["id"]: x for x in cases_list}
    need(len(cases) == len(cases_list) == 7
         and collections.Counter(x["cohort"] for x in cases_list) ==
         {"known-prior-context-corpus": 3, "new-e10-document-screen": 4},
         "Expected seven unique cases in separate cohorts")
    for case in cases.values():
        need(case["blocks"] and all(isinstance(x, str) and x for x in case["blocks"]),
             "Empty source block")
    key = evidence.read(HERE / "label-key.private.bin", 32)
    need(len(key) == 32, "Expected frozen 32-byte permutation key")
    need(args.candidate_operation_receipt.resolve() == Path(descriptor["candidate_operation_receipt"]).resolve(),
         "Use the declared actual candidate operation receipt")
    operation = evidence.json(args.candidate_operation_receipt)
    operation_gate(operation, records["candidate_plan"]["path"],
                   records["candidate_producer"]["path"], plan["python"]["path"])
    operation_gate(values["bn_operation"], records["bn_plan"]["path"],
                   records["bn_producer"]["path"], bnplan["python"]["path"])
    bnraw = descriptor["bn_results"]
    bn_rows = evidence.jsonl(bnraw["path"], expected=bnraw["sha256"])
    need(len(evidence.data[str(Path(bnraw["path"]).resolve().relative_to(ROOT))]) == bnraw["bytes"],
         "Bn raw size differs")
    candidate_path = Path(records["candidate_plan"]["path"]).parent / "results.jsonl"
    candidate_rows = evidence.jsonl(candidate_path, expected=descriptor["candidate_results_sha256"])
    bdocs, bcounts = completed_rows(bn_rows, "bn", bnplan, cases)
    cdocs, ccounts = completed_rows(candidate_rows, "candidate", plan, cases)
    bm, cm = bn_rows[0]["row"], candidate_rows[0]["row"]
    need(bm["plan_sha256"] == records["bn_plan"]["sha256"]
         and cm["plan_sha256"] == records["candidate_plan"]["sha256"]
         and cm["mode"] == "results", "Raw metadata is from another plan/mode")
    need(bm["versions"] == {"mlx": "0.32.5", "mlx-metal": "0.32.5"}
         and bm["runtime_inventory_sha256"] == descriptor["bn_runtime_inventory_sha256"],
         "Baseline identity differs")
    admission = cm["admission"]
    admission_bytes = evidence.read(admission["path"], expected=descriptor["admission_sha256"])
    need(admission["sha256"] == descriptor["admission_sha256"]
         and len(admission_bytes) == admission["bytes"], "Admission linkage differs")
    for record in plan["helpers"]:
        raw = evidence.read(record["path"], expected=record["sha256"])
        need(len(raw) == record["bytes"], "Pinned producer/helper size differs")
    weight = cm["weight"]
    need(weight["path"] == plan["model"] and weight["bytes"] == plan["model_expected"]["bytes"]
         and weight["sha256"] == plan["model_expected"]["sha256"]
         and weight["full_sha_verified"] is True, "Recorded candidate weight verification differs")
    bridge = values["bridge_manifest"]
    build_path = Path(records["bridge_manifest"]["path"]).parent / "build-receipt.json"
    built = evidence.json(build_path)
    need(built["status"] == "compiled"
         and built["manifest_sha256"] == records["bridge_manifest"]["sha256"]
         and cm["bridge"]["path"] == built["library"] == bridge["library"]
         and cm["bridge"]["sha256"] == built["sha256"]
         and bridge["budget"] == plan["budget"], "Actual bridge/build/profile linkage differs")
    smoke_rows = evidence.jsonl(candidate_path.parent / "smoke.jsonl")
    smoke_end = smoke_rows[-1]["row"]
    need(smoke_end.get("type") == "completed" and smoke_end.get("status") == "PASS"
         and smoke_end["library_sha256"] == built["sha256"]
         and smoke_end["model_sha256"] == weight["sha256"]
         and not any(x["row"].get("type") == "failed" for x in smoke_rows),
         "Exact completed native smoke missing")
    smoke_checks = [x["row"] for x in smoke_rows if x["row"].get("type") == "check"]
    need(smoke_rows[0]["row"]["plan_sha256"] == records["candidate_plan"]["sha256"]
         and len(smoke_checks) == smoke_end["checks"] == 14
         and all(x["passed"] is True for x in smoke_checks),
         "Smoke plan/check coverage differs")
    need(cm["native_probe"][:4] == [8192, 4096, 4096, 0],
         "Actual candidate context/budgets/MTP differ")
    token_checks = cm["token_checks"]
    need(len(token_checks) == 7 and {x["case_id"] for x in token_checks} == set(cases),
         "Actual tokenizer/source coverage differs")
    for row in token_checks:
        case = cases[row["case_id"]]
        need(row["source_sha256"] == digest(utf8("\n\n".join(case["blocks"])))
             and row["direction"] == case["source"] + "-" + case["target"],
             "Actual source token-check linkage differs")
    stops = cm["official_stop_ids"]
    need(set(stops) == {248044, 248046}, "Official stop profile differs")
    occurrences = []
    baseline = {}
    for item in bdocs:
        row = item["row"]
        case = cases[row["case_id"]]
        planner = row["planner"]
        inputs = ["\n\n".join(case["blocks"])] if case["layout"] == "text" else case["blocks"]
        need(planner["event"] == "result" and planner["ok"] and planner["source_coverage"]
             and ["".join(x) for x in planner["planned_pieces"]] == inputs
             and "\n\n".join(planner["block_outputs"]) == planner["output"],
             "Bn actual Swift source/output coverage differs")
        native = [x["row"] for x in bn_rows
                  if x["row"].get("type") == "native-output" and x["row"]["run_id"] == row["run_id"]]
        need(len(native) == row["native_attempts"] == len(planner["trace"]),
             "Bn native attempt coverage differs")
        for actual, trace in zip(native, planner["trace"]):
            need((actual["block"], actual["attempt"], actual["source_piece"], actual["code"], actual["output"]) ==
                 (trace["block"], trace["attempt"], trace["source"], trace["code"], trace["output"]),
                 "Bn full native trace differs from Swift record")
        output = planner["output"]
        utf8(output)
        baseline[(row["case_id"], row["repeat"])] = row
        occurrences.append(dict(series="bn", case_id=row["case_id"], repeat=row["repeat"],
                                output=output, source_file=bnraw["path"], **item))
    statuses = collections.Counter()
    for item in cdocs:
        row = item["row"]
        case = cases[row["case_id"]]
        reference = baseline[(row["case_id"], row["repeat"])]
        need(row["source_text"] == "\n\n".join(case["blocks"])
             and row["bn_output"] == reference["planner"]["output"]
             and row["bn_native_attempts"] == reference["native_attempts"],
             "Candidate did not use the exact Bn source/reference")
        utf8(row["output"])
        statuses[row["status"]] += 1
        if row["status"] == "complete":
            need(row["code"] == 0 and row["output"] and row["diagnostics"][1] in stops,
                 "Invalid complete/EOS claim")
        elif row["status"] == "budget-rejected":
            need(row["whole_prompt_tokens"] > plan["budget"]["prompt_cap"] and row["output"] == "",
                 "Invalid prompt-rejection claim")
        else:
            need(row["status"] == "incomplete_or_failed" and row["code"] >= 0,
                 "Unexpected document status/backend failure")
        occurrences.append(dict(series="candidate", case_id=row["case_id"], repeat=row["repeat"],
                                output=row["output"], source_file=str(candidate_path), **item))
    end = candidate_rows[-1]["row"]
    need([statuses[x] for x in ("complete", "budget-rejected", "incomplete_or_failed")] ==
         [end["complete"], end["budget_rejected"], end["incomplete"]],
         "Completion totals hide a missing/incomplete output")
    packets, mapping = masked(cases, occurrences, key)
    evidence.unchanged()
    output = args.output.resolve()
    need(output.parent == BASE and output.name.startswith("e10-nativelong-blind-")
         and not output.exists(), "Fresh owned direct output directory required")
    output.mkdir()
    def save(name, value, private=False):
        path = output / name
        raw = (json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()
        with path.open("xb") as stream:
            stream.write(raw)
        path.chmod(0o400 if private else 0o444)
        return dict(path=name, bytes=len(raw), sha256=digest(raw))
    public_files = []
    for cohort, rows in packets.items():
        public_files.append(save(cohort + ".json", dict(
            schema="kat.translation.document-blind.v1", cohort=cohort, cases=rows,
            instructions="Review every full source and every answer, including empty/partial answers. "
                         "Labels are independent for each case. Do not infer identity or frequency. "
                         "Dedup is exact UTF-8 within one case; C/D remain if repeats vary.",
            limitation="Model-assisted identity-masked comparison. Prior baseline answers may be familiar. "
                       "Fresh4 means new at initial E10 corpus freeze, not unseen after baseline review. "
                       "Timing, model origins, execution status and repetition frequency are withheld.")))
    unique = sum(len(x["answers"]) for rows in packets.values() for x in rows)
    public_files.append(save("coverage.json", dict(
        schema="kat.translation.document-blind-coverage.v1", status="complete",
        cases=7, source_blocks=sum(len(x["blocks"]) for x in cases.values()),
        cohorts={key:dict(cases=len(rows), unique_answers=sum(len(x["answers"]) for x in rows))
                 for key, rows in packets.items()},
        preserved_document_occurrences=28, unique_answers=unique,
        deduplication="Exact output UTF-8 bytes, within a single case only; no trim/normalization.",
        excluded="Native fragments/controls/smoke stay in unchanged raw and private audit; "
                 "they are not independent document quality examples.")))
    save("mapping.private-until-review.json", dict(
        schema="kat.nativelong.document-origin-map.v1", descriptor=descriptor,
        all_source_cases=cases_list, answers=mapping), True)
    save("audit.private-until-review.json", dict(
        schema="kat.nativelong.document-masking-audit.v1", status="complete",
        raw_counts=dict(bn=bcounts, candidate=ccounts),
        candidate_status_counts=dict(statuses), input_pins=evidence.pins,
        operation=operation, build=built, bn_metadata=bm, candidate_metadata=cm,
        bn_completed=bn_rows[-1]["row"], candidate_completed=end,
        excluded_raw=dict(
            bn=[x for x in bn_rows if x["row"]["type"] != "document"],
            candidate=[x for x in candidate_rows if x["row"]["type"] != "document"]),
        smoke_completion=smoke_end, smoke_file_sha256=digest(evidence.read(candidate_path.parent / "smoke.jsonl", RAW_LIMIT)),
        provenance_scope="Existing producer weight/native verification receipts linked; "
                         "masker does not rehash weights, runtimes or native binaries."), True)
    manifest = save("packet-manifest.json", dict(
        schema="kat.translation.document-blind-manifest.v1", status="complete",
        files=public_files, cases=7, preserved_document_occurrences=28,
        unique_answers=unique, private_mapping_closed_until_reviews_freeze=True))
    print(json.dumps(dict(status="complete", public_files=public_files,
                          manifest=manifest, cases=7, occurrences=28, unique_answers=unique)))


def self_check():
    case = dict(id="c", cohort="known-prior-context-corpus", source="ru", target="en",
                layout="text", blocks=["Одна строка.", "Вторая строка."])
    copies = [dict(series=str(i // 2), case_id="c", repeat=i % 2 + 1, output=text)
              for i, text in enumerate(["Text", "Text", "Text ", ""])]
    # Seven synthetic cases retain 28 origins without touching actual source/output files.
    cases = {}
    occurrences = []
    for i in range(7):
        row = dict(case, id="c" + str(i), cohort=list(COHORTS)[int(i >= 3)])
        cases[row["id"]] = row
        occurrences += [dict(x, case_id=row["id"]) for x in copies]
    key = bytes(range(32))
    packets, mapping = masked(cases, occurrences, key)
    need([len(packets[x]) for x in ("known3", "fresh4")] == [3, 4], "Cohort separation")
    need(len(mapping) == 21 and sum(len(x["origins"]) for x in mapping) == 28,
         "Exact dedup/full occurrence coverage")
    need({x["output"] for x in mapping} == {"Text", "Text ", ""}, "Whitespace/empty outputs altered")
    need(masked(cases, list(reversed(occurrences)), key)[0] == packets, "Labels depend on run order")
    need(all(set(x) == {"label", "output", "output_sha256"}
             for rows in packets.values() for row in rows for x in row["answers"]),
         "Origin/status/timing leaked into public answer")
    try:
        decode('{"a":1,"a":2}')
    except ValueError:
        pass
    else:
        raise AssertionError("Duplicate JSON key accepted")
    try:
        decode('{"a":NaN}')
    except ValueError:
        pass
    else:
        raise AssertionError("Nonfinite JSON accepted")
    plan = dict(schedule=[dict(case_id=x, repeat=r) for r in (1, 2) for x in cases],
                controls=[dict(id="control-a"), dict(id="control-b")])
    documents = [dict(type="document", case_id=x["case_id"], repeat=x["repeat"],
                      run_id=x["case_id"]+"-r"+str(x["repeat"]),
                      **{k: cases[x["case_id"]][k] for k in ("cohort", "layout", "source", "target")})
                 for x in plan["schedule"]]
    controls = [dict(type="control", phase=phase, case_id=x["id"])
                for phase in ("warmup", "before", "after") for x in plan["controls"]]
    fake = [dict(row=dict(type="metadata"))] + [dict(row=x) for x in controls + documents]
    fake.append(dict(row=dict(type="completed", documents=14)))
    need(len(completed_rows(fake, "bn", plan, cases)[0]) == 14, "Valid synthetic completion rejected")
    for bad in (fake[:-1], fake[:-2]+fake[-1:], fake+[dict(row=dict(type="failed"))],
                fake[:-2]+[dict(row=documents[0])]+fake[-1:]):
        try:
            completed_rows(bad, "bn", plan, cases)
        except (ValueError, KeyError):
            pass
        else:
            raise AssertionError("Incomplete/duplicate/failed synthetic series accepted")
    print(json.dumps(dict(status="SYNTHETIC_ONLY_PASS", checks=12,
                          actual_candidate_outputs_read=False, helper_sha256=digest(Path(__file__).read_bytes()))))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--self-check", action="store_true")
    mode.add_argument("--execute-after-completion", action="store_true")
    parser.add_argument("--candidate-operation-receipt", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    need(platform.system() == "Darwin" and platform.machine() == "arm64", "M1 Max only")
    need(subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"],
                                 text=True, timeout=10).strip() == "Apple M1 Max", "Wrong host")
    if args.self_check:
        need(args.candidate_operation_receipt is None and args.output is None,
             "Self-check must not receive actual output paths")
        self_check()
    else:
        need(args.candidate_operation_receipt is not None and args.output is not None,
             "Completed operation receipt and fresh output required")
        execute(args)


if __name__ == "__main__":
    main()
