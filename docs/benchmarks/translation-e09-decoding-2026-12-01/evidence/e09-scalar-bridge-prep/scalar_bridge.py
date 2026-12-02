#!/usr/bin/env python3
"""Conditional E09 actual-scalar bridge. Preparation is stdlib-only.
Root alone runs verify/probe after completed confirmation100 and frozen semantic admission.
No product edits, app acceptance or performance conclusions. Never imports at module load.
"""
import argparse
import ast
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import time

ROOT = Path("<REPO>")
RESEARCH = ROOT / "scripts/research/mac-index-runtime"
LIMIT = 32 * 1024 * 1024
ROUTES = [("en", "ru"), ("ru", "en")]
CANDIDATE_EXPRESSION = '3 if (request["source"], request["target"]) in (("en", "ru"), ("ru", "en")) else 5'
CARDS = [
    dict(id="bridge-en-ru", source="en", target="ru", text="Leave the blue box in room 204, but do not open it."),
    dict(id="bridge-en-uk", source="en", target="uk", text="Leave the blue box in room 204, but do not open it."),
    dict(id="bridge-en-be", source="en", target="be", text="Leave the blue box in room 204, but do not open it."),
    dict(id="bridge-ru-en", source="ru", target="en", text="Оставьте синюю коробку в комнате 204, но не открывайте её."),
    dict(id="bridge-uk-en", source="uk", target="en", text="Залиште синю коробку в кімнаті 204, але не відкривайте її."),
    dict(id="bridge-be-en", source="be", target="en", text="Пакіньце сінюю скрынку ў пакоі 204, але не адкрывайце яе."),
]

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def bounded(path):
    path = Path(path).resolve()
    require(path.is_file() and path.stat().st_size <= LIMIT, "Missing/excessive small input: " + str(path))
    return path.read_bytes()

def read(path):
    return json.loads(bounded(path))

def pin(path):
    path = Path(path).resolve()
    raw = bounded(path)
    return dict(path=str(path), bytes=len(raw), sha256=sha(raw))

def check(record):
    require(pin(record["path"]) == record, "Pinned small input changed: " + record["path"])

def save(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("x") as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")

def host():
    cpu = subprocess.check_output(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    require(cpu == "Apple M1 Max" and platform.machine() == "arm64", "M1 Max only")

def fresh(path):
    path = Path(path).resolve()
    require(path.is_relative_to(ROOT / ".build"), "Use a fresh project research output")
    path.mkdir(parents=True, exist_ok=False)
    return path

def generated_call(tree, method):
    engine = next(n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == "Engine")
    fn = next(n for n in engine.body if isinstance(n, ast.FunctionDef) and n.name == method)
    calls = [n for n in ast.walk(fn) if isinstance(n, ast.Call) and
             isinstance(n.func, ast.Attribute) and n.func.attr == "generate"]
    require(len(calls) == 1, "Exactly one generation call per production method")
    return fn, calls[0]

def bind_model_files(manifest, model):
    model = Path(model).resolve()
    names = {"README.md", "config.json", "generation_config.json", "model.safetensors",
             "source.spm", "special_tokens_map.json", "target.spm", "tokenizer_config.json", "vocab.json"}
    expected = {direction + "/" + name for direction in ("en-zle", "zle-en") for name in names}
    records = manifest.get("artifacts")
    require(isinstance(records, list) and len(records) == 18, "Exact 18-file accepted Big manifest")
    mapped = {}
    for record in records:
        path = Path(record["path"])
        path = (path if path.is_absolute() else ROOT / path).resolve()
        require(path.is_relative_to(model), "Manifest artifact is outside actual model root")
        relative = path.relative_to(model).as_posix()
        require(relative in expected and relative not in mapped, "Unexpected/duplicate model manifest path")
        mapped[relative] = dict(path=str(path), bytes=record["bytes"], sha256=record["sha256"])
    require(set(mapped) == expected, "Both exact model subtrees must be pinned")
    return dict(model_root=str(model), files=[mapped[key] for key in sorted(mapped)])

def check_model_layout(p):
    binding = bind_model_files(read(p["model_manifest"]["path"]), p["model"])
    require(binding == p["model_binding"], "Prepared model-root/manifest binding changed")
    root = Path(binding["model_root"])
    actual = set()
    for direction in ("en-zle", "zle-en"):
        folder = root / direction
        require(folder.is_dir() and not folder.is_symlink(), "Actual model direction directory")
        for path in folder.rglob("*"):
            if path.name == ".DS_Store":
                continue
            if path.is_file():
                require(not path.is_symlink() and path.resolve() == path, "Model file alias rejected")
                actual.add(str(path))
    require(actual == {x["path"] for x in binding["files"]}, "Actual model file set differs from pinned subtrees")
    for record in binding["files"]:
        require(Path(record["path"]).stat().st_size == record["bytes"], "Actual model size changed")
    return binding

def candidate_source(raw):
    source = raw.decode("utf-8")
    tree = ast.parse(source)
    _, call = generated_call(tree, "run")
    beam = next(k.value for k in call.keywords if k.arg == "num_beams")
    _, batch_call = generated_call(tree, "run_batch")
    batch_beam = next(k.value for k in batch_call.keywords if k.arg == "num_beams")
    require(isinstance(beam, ast.Constant) and beam.value == 5 and
            isinstance(batch_beam, ast.Constant) and batch_beam.value == 5,
            "Start from current scalar5/ready5 production worker")
    require(beam.lineno == beam.end_lineno, "Unexpected generation literal")
    lines = source.splitlines(keepends=True)
    line = lines[beam.lineno - 1]
    require(line[:beam.col_offset].isascii() and line[beam.col_offset:beam.end_col_offset] == "5",
            "Exact source span required")
    lines[beam.lineno - 1] = line[:beam.col_offset] + CANDIDATE_EXPRESSION + line[beam.end_col_offset:]
    candidate = "".join(lines).encode("utf-8")
    changed = ast.parse(candidate)
    _, changed_call = generated_call(changed, "run")
    kw = next(k for k in changed_call.keywords if k.arg == "num_beams")
    require(ast.dump(kw.value, include_attributes=False) ==
            ast.dump(ast.parse(CANDIDATE_EXPRESSION, mode="eval").body, include_attributes=False),
            "Exact conditional profile")
    kw.value = ast.Constant(value=5)
    require(ast.dump(changed, include_attributes=False) == ast.dump(tree, include_attributes=False),
            "Candidate changes more than scalar num_beams")
    return candidate

def argument(argv, flag):
    require(argv.count(flag) == 1, "Ambiguous argv flag: " + flag)
    return argv[argv.index(flag) + 1]

def signature(row):
    require(row["code"] == 0 and len(row["segment_outputs"]) == 1, "Successful singleton reference required")
    segment = row["segment_outputs"][0]
    require(segment["code"] == 0 and segment["eos_observed"] is True and segment["output"] == row["output"],
            "Complete reference output")
    return dict(output=row["output"], generated_token_ids=segment["generated_token_ids"],
                prompt_tokens=row["prompt_tokens"])

def prepare(a):
    host()
    admission = read(a.admission)
    require(admission.get("schema") == "kat.e09.scalar-bridge-admission.v1" and
            admission.get("allow_functional_bridge") is True and admission.get("production_adoption") is False,
            "Explicit completed-quality functional admission required")
    require(admission.get("candidate_routes") == [list(r) for r in ROUTES] and
            admission.get("candidate_beam") == 3 and admission.get("other_scalar_beam") == 5 and
            admission.get("ready_beam") == 5, "Frozen RU/EN-only profile")
    stage = Path(a.confirmation).resolve()
    state = read(stage / "state.json")
    plan = read(stage / "predeclared-plan.json")
    audit = read(a.audit)
    require(state["status"] == "completed" and plan["phase"] == "confirmation" and
            plan["candidate_beams"] == [3] and plan["baseline_beam"] == 5 and plan["batch"] == 1,
            "Completed unretuned confirmation100 only")
    require(audit["status"] == "RAW_INTEGRITY_SUPPORTED" and audit["phase"] == "confirmation" and
            audit["stage"] == str(stage) and audit["unique_cases"] == 100, "Completed raw arithmetic audit")
    require(admission["confirmation_plan_sha256"] == pin(stage / "predeclared-plan.json")["sha256"] and
            admission["confirmation_audit_sha256"] == pin(a.audit)["sha256"], "Admission belongs to this confirmation")
    check(admission["quality_decision"])
    require(admission.get("reason", "").strip(), "Explain admission")
    for record in (plan["runtime"], plan["corpus"], plan["manifest"], plan["runtime_input_receipt"]):
        check(record)
    corpus = read(plan["corpus"]["path"])
    cases = corpus["cases"]
    require(len(cases) == len({x["id"] for x in cases}) == 100 and
            all((x["source"], x["target"]) in ROUTES and "segments" not in x for x in cases),
            "This bridge binds scalar RU/EN-only confirmation100")
    runtime = read(plan["runtime_input_receipt"]["path"])
    require(runtime["frozen"] is True, "Frozen actual runtime")
    source = bounded(plan["runtime"]["path"])
    candidate = candidate_source(source)
    scenario = state["scenarios"]["beam3"]
    audit_inputs = {x["path"]: x["sha256"] for x in audit["evidence_inputs"]}
    bound_evidence = [pin(stage / "state.json"), pin(stage / "predeclared-plan.json"),
                      pin(scenario["result"]["config"]), pin(scenario["result"]["receipts"])]
    for record in bound_evidence:
        require(audit_inputs.get(record["path"]) == record["sha256"], "Audited reference metadata changed")
    cfg = read(scenario["result"]["config"])
    receipts = read(scenario["result"]["receipts"])
    require(len(cfg["runs"]) == len(receipts["runs"]) == 7 and receipts["status"] == "completed" and
            receipts["config_sha256"] == pin(scenario["result"]["config"])["sha256"],
            "Seven completed process references with exact config receipt")
    references = {"baseline": {}, "candidate": {}}
    raw_inputs = []
    models = set()
    for index, (run, receipt) in enumerate(zip(cfg["runs"], receipts["runs"])):
        models.add(str(Path(argument(run["argv"], "--model")).resolve()))
        expected_beam = 3 if index in (1, 2, 5) else 5
        require(int(argument(run["argv"], "--beam")) == expected_beam and
                str(Path(argument(run["argv"], "--manifest")).resolve()) == plan["manifest"]["path"] and
                str(Path(argument(run["argv"], "--corpus")).resolve()) == plan["corpus"]["path"] and
                run["id"] == receipt["id"] and receipt["status"] == "completed" and receipt["exit_code"] == 0,
                "Exact audited beam slots, manifest/corpus and run receipt")
        if index == 6:
            continue
        role = "candidate" if index in (1, 2, 5) else "baseline"
        raw = bounded(run["result"])
        require(receipt["exit_code"] == 0 and sha(raw) == receipt["jsonl_sha256"] ==
                audit_inputs[str(Path(run["result"]).resolve())], "Reference raw receipt SHA")
        raw_inputs.append(pin(run["result"]))
        rows = [json.loads(line) for line in raw.splitlines() if line.strip()]
        selected = [x for x in rows if x.get("type") == "result" and x.get("phase") == "measurement"]
        require(len(selected) == 100, "Reference row count")
        for row in selected:
            value = signature(row)
            old = references[role].setdefault(row["id"], value)
            require(old == value, "Unstable reference value requires a separate diagnosis")
    require(len(models) == 1 and all(set(v) == {x["id"] for x in cases} for v in references.values()),
            "Same exact model root and complete references")
    model_binding = bind_model_files(read(plan["manifest"]["path"]), next(iter(models)))
    out = fresh(a.output)
    (out / "baseline_opus_gpu.py").write_bytes(source)
    (out / "candidate_scalar_ruen_opus_gpu.py").write_bytes(candidate)
    save(out / "cases.json", dict(cases=cases, routing_cards=CARDS,
        quality_scope="100 confirmation cases unchanged; six route specifications share four new unique texts; route smoke is not new UK/BE quality qualification."))
    save(out / "references.json", references)
    inputs = [pin(out / name) for name in
              ("baseline_opus_gpu.py", "candidate_scalar_ruen_opus_gpu.py", "cases.json", "references.json")]
    fixed = dict(schema="kat.e09.scalar-bridge-prepared.v2", prepared_unix=time.time(),
        model=next(iter(models)), model_binding=model_binding, confirmation=str(stage),
        reference_metadata_pins=bound_evidence,
        source_worker=plan["runtime"], runtime_receipt=plan["runtime_input_receipt"],
        model_manifest=plan["manifest"], model_manifest_base=str(ROOT),
        admission=pin(a.admission), quality_decision=admission["quality_decision"],
        confirmation_plan=pin(stage / "predeclared-plan.json"), confirmation_audit=pin(a.audit),
        reference_raw_inputs=raw_inputs, source_pins=runtime["source_pins"],
        helper=pin(__file__), inputs=inputs,
        executable=runtime["version_probe"]["observed"]["executable"],
        environment=runtime["version_probe"]["environment"],
        runtime_observed=runtime["version_probe"]["observed"],
        profiles=dict(baseline="scalar5 all supported routes", candidate="scalar3 EN<->RU only; scalar5 EN<->UK/BE",
                      ready="run_batch remains beam5; never exercised/promoted as beam3"),
        performance_claim=False, product_adoption=False)
    save(out / "prepared.json", fixed)
    print(json.dumps(dict(status="prepared_not_executed", prepared=str(out / "prepared.json"),
                          sha256=pin(out / "prepared.json")["sha256"], cases=100, routing_specifications=6)))

def prepared(path):
    record = read(path)
    require(record["schema"] == "kat.e09.scalar-bridge-prepared.v2", "Prepared schema")
    require(record["helper"] == pin(__file__), "Frozen bridge helper changed")
    for item in record["inputs"] + record["source_pins"] + record["reference_raw_inputs"] + record["reference_metadata_pins"] + [
            record["source_worker"], record["runtime_receipt"], record["model_manifest"],
            record["admission"], record["quality_decision"], record["confirmation_plan"],
            record["confirmation_audit"]]:
        check(item)
    require(bind_model_files(read(record["model_manifest"]["path"]), record["model"]) == record["model_binding"],
            "Model root must remain bound to the exact accepted manifest")
    return record

def verify(a):
    host()
    p = prepared(a.prepared)
    out = fresh(a.output)
    # This explicit root-run phase hashes existing runtime/models and imports packages in a subprocess.
    # It is never executed by prepare or source checks, and must run outside any timing window.
    sys.path.insert(0, str(RESEARCH))
    from ct2_e09 import verify_runtime_inputs
    from ct2_series import verify_manifest
    started = time.time()
    runtime = verify_runtime_inputs(Path(p["runtime_receipt"]["path"]))
    binding = check_model_layout(p)
    model_files = verify_manifest(Path(p["model_manifest"]["path"]), Path(p["model_manifest_base"]))
    require(sorted(model_files["artifacts"], key=lambda x:x["path"]) ==
            sorted(binding["files"], key=lambda x:x["path"]), "Live model hashes must cover the actual bound subtrees")
    check_model_layout(p)
    prepared(a.prepared)
    save(out / "verified.json", dict(schema="kat.e09.scalar-bridge-verification.v1", status="verified",
        phase=a.phase, prepared=pin(a.prepared), started_unix=started, finished_unix=time.time(),
        runtime=runtime, model_files=model_files, scope="Root-run live runtime/model rehash and runtime import pre/postflight; no inference."))
    print(json.dumps(dict(status="verified", path=str(out / "verified.json"),
                          sha256=pin(out / "verified.json")["sha256"])))

def check_verification(path, ppath, phase):
    v = read(path)
    require(v["schema"] == "kat.e09.scalar-bridge-verification.v1" and v["status"] == "verified" and
            v["phase"] == phase and v["prepared"] == pin(ppath), "Exact root-run runtime/model verification")
    return v

def expected_beam(role, item):
    return 3 if role == "candidate" and (item["source"], item["target"]) in ROUTES else 5

def probe(a):
    host()
    p = prepared(a.prepared)
    verification = check_verification(a.before, a.prepared, "before")
    require(verification["finished_unix"] >= p["prepared_unix"], "Fresh preflight required")
    out = fresh(a.output)
    require(str(Path(sys.executable).resolve()) == p["executable"] and sys.flags.no_site and
            sys.flags.dont_write_bytecode, "Use exact frozen Python -S -B")
    for key, value in p["environment"].items():
        require(os.environ.get(key) == value, "Exact recorded environment: " + key)
    require(platform.python_version() == p["runtime_observed"]["python_version"] and
            str(Path(sys.prefix).resolve()) == p["runtime_observed"]["prefix"], "Actual Python identity")
    own_inputs = {Path(x["path"]).name: x for x in p["inputs"]}
    worker = own_inputs["baseline_opus_gpu.py" if a.variant == "baseline" else "candidate_scalar_ruen_opus_gpu.py"]
    spec = importlib.util.spec_from_file_location("e09_actual_scalar_bridge_" + a.variant, worker["path"])
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    require(str(Path(module.__file__).resolve()) == worker["path"] and pin(module.__file__) == worker,
            "Actual isolated worker origin before Engine init")
    check_model_layout(p)  # Exact loaded root/file layout before Engine init; pre/postflight hash these bytes.
    rows_path = out / "requests.jsonl"
    rows_file = rows_path.open("x")
    records = []
    engine = None
    started = time.time()
    def emit(row):
        records.append(row)
        rows_file.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
        rows_file.flush()
    try:
        engine = module.Engine(p["model"])
        from importlib import metadata as distribution_metadata
        for name, known in p["runtime_observed"]["packages"].items():
            mod = importlib.import_module(name)
            require(str(Path(mod.__file__).resolve()) == known["module_file"] and
                    distribution_metadata.version(name) == known["metadata_version"], "Actual runtime import differs: " + name)
        require(engine.torch.backends.mps.is_available(), "MPS required")
        inputs = read(own_inputs["cases.json"]["path"])
        references = read(own_inputs["references.json"]["path"])[a.variant]
        loads = []
        current = {}
        captures = []
        original_load = engine.load
        def observed_load(direction):
            model = original_load(direction)
            loads.append(direction)
            original_generate = model.generate
            def generated(*args, **kwargs):
                require(not args and kwargs["num_beams"] == expected_beam(a.variant, current) and
                        kwargs["max_new_tokens"] == 512 and kwargs["do_sample"] is False and
                        kwargs["stopping_criteria"] is engine.stopping, "Actual generation profile")
                actual = {k: kwargs[k].detach().cpu().tolist() for k in ("input_ids", "attention_mask")}
                require(actual == current["tensors"], "Actual scalar generation tensors differ")
                result = original_generate(**kwargs)
                ids = result.tolist()
                require(len(ids) == 1, "Actual scalar output shape")
                captures.append(dict(profile=dict(num_beams=kwargs["num_beams"], max_new_tokens=512,
                    do_sample=False, same_stopping_object=True), input_tensors=actual,
                    raw_generated_token_ids=ids[0]))
                return result
            model.generate = generated
            return model
        engine.load = observed_load
        def perform(item, category, reference=None, allow_limit=False):
            nonlocal current
            request = {key: item[key] for key in ("source", "target", "text")}
            direction, tokenizer, routed = engine.inputs(request)
            expected_direction = "en-zle" if item["source"] == "en" else "zle-en"
            tags = {"ru": "rus", "uk": "ukr", "be": "bel"}
            expected_text = ">>" + tags[item["target"]] + "<< " + item["text"] if item["source"] == "en" else item["text"]
            require(direction == expected_direction and routed == expected_text, "Actual six-route prefix mapping")
            count = engine.count(request)
            require(count["code"] == 0, "Production count")
            one = tokenizer(routed, return_tensors="pt", truncation=False)
            listed = tokenizer([routed], return_tensors="pt", padding=True, truncation=False)
            tensors = {key: one[key].tolist() for key in ("input_ids", "attention_mask")}
            require(tensors == {key: listed[key].tolist() for key in tensors} and
                    len(tensors["input_ids"]) == 1 and len(tensors["input_ids"][0]) == count["count"],
                    "Scalar/list tokenizer and exact count equality")
            require(allow_limit or 0 < count["count"] <= 480, "Unexpected admitted input limit")
            current = dict(item, tensors=tensors)
            captures.clear()
            before = len(loads)
            response = engine.run(request)
            trace = copy.deepcopy(captures)
            row = dict(type="request", category=category, id=item["id"], input=item, direction=direction,
                routed_text=routed, count=count["count"], scalar_list_tensors_equal=True,
                expected_beam=expected_beam(a.variant, item), response=response, generation=trace,
                loads_before=before, loads_after=len(loads), resident_directions=sorted(engine.models))
            if reference is not None:
                row["reference"] = reference
            emit(row)
            if response["code"] == 0:
                require(response.get("device") == "mps:0" and response.get("precision") == "float16" and
                        bool(response.get("text")) and len(trace) == 1, "Actual successful scalar result")
                ids = trace[0]["raw_generated_token_ids"]
                require(module.complete(ids, engine.models[direction].config.eos_token_id), "Actual complete EOS")
                if reference is not None:
                    require(response["text"] == reference["output"] and ids == reference["generated_token_ids"] and
                            count["count"] == reference["prompt_tokens"], "Actual scalar differs from its fixed research profile")
            return row
        emit(dict(type="metadata", schema="kat.e09.scalar-bridge-rows.v1", variant=a.variant,
            actual_pid=os.getpid(), prepared=pin(a.prepared), before_verification=pin(a.before),
            worker=worker, model=p["model"], performance_claim=False, api="actual isolated production Engine.run"))
        for item in inputs["cases"]:
            row = perform(item, "confirmation", references[item["id"]])
            require(row["response"]["code"] == 0, "Confirmation scalar failed")
        cards = {}
        for item in inputs["routing_cards"]:
            row = perform(item, "routing")
            require(row["response"]["code"] == 0, "Routing scalar failed")
            cards[item["id"]] = row
        # Functional cancellation is observed inside the existing production stopping criterion.
        item = inputs["routing_cards"][0]
        reference = cards[item["id"]]
        original_stopping = engine.stopping
        trace = []
        cancelled = {"value": False}
        base = original_stopping[0]
        class Observed(type(base)):
            def __call__(self, input_ids, scores, **kwargs):
                number = len(trace) + 1
                if number == 3:
                    cancelled["value"] = True
                answer = base(input_ids, scores, **kwargs)
                trace.append(dict(step=number, decoder_length=int(input_ids.shape[1]),
                    sequence_count=int(input_ids.shape[0]), cancelled=cancelled["value"],
                    all_stopped=bool(answer.all().item())))
                return answer
        try:
            engine.stopped = lambda: cancelled["value"]
            engine.stopping = original_stopping.__class__([Observed(), *original_stopping[1:]])
            stopped = perform(item, "observed_decode_cancel")
            emit(dict(type="decode_cancel_trace", input_id=item["id"], observations=trace))
            require(stopped["response"] == {"code": 2} and len(trace) >= 3 and
                    trace[-1]["all_stopped"] and trace[-1]["decoder_length"] >= 4,
                    "Observed decode cancel must return no public contents")
        finally:
            engine.stopping = original_stopping
            engine.stopped = lambda: False
        same = perform(item, "same_input_recovery")
        require(same["response"] == reference["response"] and same["generation"] == reference["generation"] and
                same["loads_before"] == same["loads_after"], "Exact same-input recovery and reuse")
        limited = dict(id="bridge-input-limit", source="en", target="ru", text="blue " * 1200)
        limit = perform(limited, "input_limit", allow_limit=True)
        require(limit["count"] > 480 and limit["response"] == {"code": 1} and not limit["generation"] and
                limit["loads_before"] == limit["loads_after"], "Input limit precedes load/generation")
        engine.models.clear()
        engine.torch.mps.synchronize()
        engine.torch.mps.empty_cache()
        require(not engine.models, "Explicit unload")
        reloaded = perform(item, "unload_reload")
        require(reloaded["response"] == reference["response"] and reloaded["generation"] == reference["generation"] and
                reloaded["loads_after"] == reloaded["loads_before"] + 1, "Exact reload recovery")
        emit(dict(type="completed", status="passed", variant=a.variant, actual_pid=os.getpid(),
            confirmation_requests=100, routing_requests=6, lifecycle_requests=4,
            total_scalar_run_requests=110, additional_count_calls=110, loads=loads, performance_claim=False, product_adoption=False))
        prepared(a.prepared)
        save(out / "summary.json", dict(status="passed", variant=a.variant, actual_pid=os.getpid(),
            started_unix=started, finished_unix=time.time(), prepared=pin(a.prepared),
            before_verification=pin(a.before), raw=pin(rows_path),
            confirmation_requests=100, routing_requests=6, lifecycle_requests=4, total_scalar_run_requests=110, additional_count_calls=110,
            scope="Functional source bridge only; scalar RU/EN candidate3, other scalar5, ready5 unchanged; no speed/app/Voice/UK-BE quality adoption."))
        print(json.dumps(dict(status="passed", variant=a.variant, output=str(out), requests=110)))
    except BaseException as error:
        emit(dict(type="failed", error_type=type(error).__name__, error=str(error)))
        save(out / "failure.json", dict(status="failed", error_type=type(error).__name__, error=str(error),
            prepared=pin(a.prepared), variant=a.variant, actual_pid=os.getpid(), raw=pin(rows_path)))
        raise
    finally:
        if engine is not None:
            engine.models.clear()
            engine.torch.mps.synchronize()
            engine.torch.mps.empty_cache()
        rows_file.close()

def execute(a):
    host()
    p = prepared(a.prepared)
    out = fresh(a.output)
    verify(argparse.Namespace(prepared=a.prepared, phase="before", output=out / "before"))
    before = out / "before/verified.json"
    operations = []
    for role in ("baseline", "candidate"):
        target = out / role
        argv = [p["executable"], "-S", "-B", str(Path(__file__).resolve()), "probe",
                "--prepared", str(Path(a.prepared).resolve()), "--before", str(before),
                "--variant", role, "--output", str(target)]
        begin = time.time()
        with (out / (role + "-launch.log")).open("x") as log:
            proc = subprocess.Popen(argv, cwd=ROOT, env=dict(os.environ, **p["environment"]),
                                    stdout=log, stderr=subprocess.STDOUT)
            save(out / (role + "-started.json"), dict(role=role, pid=proc.pid, argv=argv,
                environment=p["environment"], started_unix=begin, prepared=pin(a.prepared)))
            timed_out = False
            try:
                code = proc.wait(timeout=1800)
            except subprocess.TimeoutExpired:
                timed_out = True
                proc.terminate()
                try:
                    code = proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    code = proc.wait(timeout=10)
        receipt = dict(role=role, pid=proc.pid, argv=argv, environment=p["environment"],
            exit_code=code, timed_out=timed_out, started_unix=begin, finished_unix=time.time(),
            prepared=pin(a.prepared), log=pin(out / (role + "-launch.log")))
        save(out / (role + "-operation.json"), receipt)
        operations.append(receipt)
        require(not timed_out and code == 0, "Actual scalar process did not exit successfully")
    save(out / "operations.json", dict(status="completed", prepared=pin(a.prepared), operations=operations))
    verify(argparse.Namespace(prepared=a.prepared, phase="after", output=out / "after"))
    compare(argparse.Namespace(prepared=a.prepared, baseline=out / "baseline", candidate=out / "candidate",
        after=out / "after/verified.json", operations=out / "operations.json", output=out / "comparison"))
    save(out / "completed.json", dict(status="completed", prepared=pin(a.prepared),
        comparison=pin(out / "comparison/decision.json"), operations=pin(out / "operations.json"),
        total_scalar_run_requests=220, additional_count_calls=220, performance_claim=False,
        product_adoption=False))
    print(json.dumps(dict(status="completed", output=str(out), scalar_run_requests=220)))

def compare(a):
    host()
    p = prepared(a.prepared)
    after = check_verification(a.after, a.prepared, "after")
    summaries = [read(Path(path) / "summary.json") for path in (a.baseline, a.candidate)]
    operations = read(a.operations)
    require(operations["status"] == "completed" and operations["prepared"] == pin(a.prepared) and
            len(operations["operations"]) == 2, "Actual parent process receipts")
    for role, operation, summary in zip(("baseline", "candidate"), operations["operations"], summaries):
        require(operation["role"] == role and operation["exit_code"] == 0 and not operation["timed_out"] and
                operation["pid"] == summary["actual_pid"] and operation["prepared"] == pin(a.prepared),
                "Matching successful actual process exit")
    rows = []
    for expected_role, summary in zip(("baseline", "candidate"), summaries):
        require(summary["status"] == "passed" and summary["variant"] == expected_role and
                summary["prepared"] == pin(a.prepared), "Successful exact prepared variant")
        check(summary["raw"])
        rows.append([json.loads(line) for line in bounded(summary["raw"]["path"]).splitlines() if line.strip()])
    require(summaries[0]["actual_pid"] != summaries[1]["actual_pid"], "Independent process per profile")
    require(after["started_unix"] >= max(x["finished_unix"] for x in summaries), "Actual postflight after both probes")
    maps = [{x["id"]: x for x in data if x.get("category") == "routing"} for data in rows]
    unchanged = []
    for card in CARDS:
        if (card["source"], card["target"]) not in ROUTES:
            left, right = maps[0][card["id"]], maps[1][card["id"]]
            require(left["expected_beam"] == right["expected_beam"] == 5 and
                    left["response"] == right["response"] and left["generation"] == right["generation"],
                    "Non-RU/EN default beam5 route changed")
            unchanged.append(card["id"])
    out = fresh(a.output)
    save(out / "decision.json", dict(status="FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED", prepared=pin(a.prepared),
        variants=[pin(Path(path) / "summary.json") for path in (a.baseline, a.candidate)],
        after_verification=pin(a.after), operations=pin(a.operations), total_scalar_run_requests=220,
        additional_count_calls=220,
        confirmation_profile_matches=200, scalar_route_specifications=12, unchanged_non_ruen_routes=unchanged,
        ready_batch_AST_unchanged=True, ready_batch_executed=False, performance_claim=False, production_adoption=False,
        limitations=["Exact current research-to-actual Engine.run link for fixed confirmation100, not an app timing comparison.",
                     "Candidate beam3 applies only to scalar EN/RU; UK/BE remain beam5 and are checked with four unchanged-route smoke requests.",
                     "Ready batch8 remains beam5; no compound beam3+batch8 result or multiplication of gains.",
                     "Direct observed cancellation is functional; worker wire, actual application, Voice/Quick, process/app memory and release/device gates remain separate."]))
    print(json.dumps(dict(status="FUNCTIONAL_SCALAR_BRIDGE_SUPPORTED", output=str(out), requests=220)))

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subs = parser.add_subparsers(dest="action", required=True)
    q = subs.add_parser("prepare")
    for name in ("confirmation", "audit", "admission", "output"):
        q.add_argument("--" + name, required=True, type=Path)
    q = subs.add_parser("verify")
    q.add_argument("--prepared", required=True, type=Path)
    q.add_argument("--phase", required=True, choices=("before", "after"))
    q.add_argument("--output", required=True, type=Path)
    q = subs.add_parser("probe")
    q.add_argument("--prepared", required=True, type=Path)
    q.add_argument("--before", required=True, type=Path)
    q.add_argument("--variant", required=True, choices=("baseline", "candidate"))
    q.add_argument("--output", required=True, type=Path)
    q = subs.add_parser("execute")
    q.add_argument("--prepared", required=True, type=Path)
    q.add_argument("--output", required=True, type=Path)
    q = subs.add_parser("compare")
    for name in ("prepared", "baseline", "candidate", "after", "operations", "output"):
        q.add_argument("--" + name, required=True, type=Path)
    args = parser.parse_args()
    globals()[args.action](args)

if __name__ == "__main__":
    main()
