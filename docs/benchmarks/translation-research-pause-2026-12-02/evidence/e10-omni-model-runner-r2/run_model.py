#!/usr/bin/env python3
"""Root-owned exact minimal8 / functional32 gate around immutable Omni audio smoke."""
import argparse
import array
import datetime
import hashlib
import importlib.util
import json
import math
import os
import pathlib
import platform
import signal
import struct
import subprocess
import sys
import time
import traceback
import wave

ROOT = pathlib.Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
PREP = ROOT / ".build/e10-omni-prep"
SELF = BASE / "e10-omni-model-runner-r2/run_model.py"
CHILD = SELF.with_name("child_origins.py")
CHILD_SHA = "acd7f95dd864aab13406c6331f6a5f1a33f812256b7c49ea0c5df0a367d5bd83"
OPS_RUNNER = BASE / "e10-omni-ops-runner-r1/run_ops.py"
OPS_RUNNER_SHA = "0fa4568a8e492b253ccfae543fbd35337eb99a44dea910fc3cb1b5ec23b19d67"
OPS_RUN = BASE / "e10-omni-ops-run-r1/run.json"
OPS_RUN_SHA = "0fba689d974f4318ff6029f46f1315ae5fe9254df3cea97cd5a4774379d5b57a"
OPS_REPORT = OPS_RUN.parent / "ops/report.json"
OPS_REPORT_SHA = "22092400db7ac383a0d8e90d399d2d8445c5b24f9540358eaa0b3e7f31e00326"
DOWNLOAD = PREP / "audio-download-manifest.json"
DOWNLOAD_SHA = "eb87c548243da16e403c359d1745f3540418aca22370e1da9e1e75a6871998fb"
MODEL = PREP / "weights-official2b-audio"
CORPUS = PREP / "fresh-texts/prepared-corpus.json"
CORPUS_SHA = "82f6f64d1cb194106b094a99cd476003419e2792e7f13342d4e11d5479a7bb30"
FIXTURES = PREP / "fresh-audio-v1/fixtures.json"
PROFILE = PREP / "audio-profile.json"
PROFILE_SHA = "a5e543523fe0f8e6b61a59a6408274e644ee7da9adda2e9d29cb41abfe3d1cb0"
AUDIO_CODE = PREP / "env-native-mps/site/transformers/models/qwen3_omni_moe/modeling_qwen3_omni_moe.py"
AUDIO_CODE_SHA = "a58e414ce37fac93c192a49a766a73ed3cefbe1af0a2b61b76f3c161aab1de47"
REVISION = "00303f1ec75bc736f81e3be0561e151ff0c4ec72"
ALL_IDS = ["omni-fresh-" + lang + "-" + f"{n:02}" for lang in ("en", "zh") for n in range(1, 5)]
MINIMAL_IDS = ["omni-fresh-en-01", "omni-fresh-zh-01"]
TASKS = {"en": ["en_asr", "en_to_zh"], "zh": ["zh_asr", "zh_to_en"]}
DEADLINES = {"minimal8": 900, "functional32": 2700}
SOURCE_FIELDS = ["id", "source", "target", "transcript", "text_file", "text_sha256",
                 "semantic_checks", "origin", "voice", "words_per_minute", "wav"]
MAX_FILE = 16 * 1024 * 1024
MPS = ("mps", "mps:0")
O = None


def need(ok, message):
    if not ok:
        raise RuntimeError(message)


def digest_ok(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value)


def signature(path):
    st = path.stat()
    return {"bytes": st.st_size, "device": st.st_dev, "inode": st.st_ino, "mtime_ns": st.st_mtime_ns}


def bounded_pin(path, expected=None, maximum=MAX_FILE):
    path = pathlib.Path(path)
    need(path.is_file() and not path.is_symlink() and path.resolve(strict=True) == path.absolute(),
         "Input must be an exact non-symlink file: " + str(path))
    before = signature(path)
    need(before["bytes"] <= maximum, "Bounded file too large: " + str(path))
    data = path.read_bytes()
    need(signature(path) == before and len(data) == before["bytes"], "Input changed while read: " + str(path))
    digest = hashlib.sha256(data).hexdigest()
    need(expected is None or digest == expected, "Input SHA mismatch: " + str(path))
    return data, {"path": str(path), "bytes": len(data), "sha256": digest}


def declared(entry, path=None, expected=None):
    need(isinstance(entry, dict) and digest_ok(entry.get("sha256")), "Missing exact admission pin")
    p = pathlib.Path(entry.get("path", ""))
    if not p.is_absolute():
        p = ROOT / p
    if path is not None:
        need(p.absolute() == path, "Admission path differs: " + str(path))
    else:
        need(p.parent.resolve(strict=True) == BASE, "Root decision/admission must be a direct continuation child")
    data, pin = bounded_pin(p, expected or entry["sha256"])
    need(pin["sha256"] == entry["sha256"], "Declared SHA differs")
    return json.loads(data), pin


def contract(phase):
    ids = MINIMAL_IDS if phase == "minimal8" else ALL_IDS
    return {"phase": phase, "fixture_ids": ids, "repeats": 2, "all_cases": phase == "functional32",
            "tasks_by_source": TASKS, "generate_calls": len(ids) * 4,
            "asr_calls": len(ids) * 2, "translation_calls": len(ids) * 2,
            "unique_audio_inputs": len(ids), "child_timeout_seconds": DEADLINES[phase]}


def permissions(inference=False, download=False):
    return {"allow_environment_setup": False, "allow_compatibility_smoke": inference,
            "allow_weight_download": download, "allow_inference": inference,
            "allow_product_integration": False, "allow_redistribution": False}


def common_scope(admission, scope, expected_permissions):
    need(admission.get("schema") == "kat.omni.admission.v1" and admission.get("host_id") == "m1-max",
         "Wrong root admission schema/host")
    need(admission.get("scenario_eligible") is True and admission.get("license_resolved") is True,
         "Scenario/license not explicitly admitted")
    need(admission.get("license_scope") == "isolated_local_research_no_redistribution" and
         admission.get("license_evidence") == scope["license_evidence"] and
         admission.get("model_revision") == REVISION, "License/source scope differs")
    need({k for k in admission if k.startswith("allow_")} == set(expected_permissions),
         "Unexpected permission field")
    for key, value in expected_permissions.items():
        need(admission.get(key) is value, "Incorrect permission " + key)


def policy(admission, phase):
    scope, _ = O.json_input(O.SCOPE, O.SCOPE_SHA)
    common_scope(admission, scope, permissions(inference=True))
    need(admission.get("phase") == phase and admission.get("execution") == contract(phase),
         "Exact phase selection/repeats/tasks/deadline not admitted")
    need(admission.get("compute_reserved") is True, "Root must reserve an exclusive M1 window")
    need(isinstance(admission.get("decision_reason"), str) and admission["decision_reason"].strip(),
         "Missing root reason")
    created = datetime.datetime.fromisoformat(admission["created"].replace("Z", "+00:00"))
    need(created.tzinfo is not None, "Admission needs timezone")
    age = (datetime.datetime.now(datetime.timezone.utc) - created).total_seconds()
    need(-60 <= age <= 3600, "Create a fresh root admission; old ops/download permission is insufficient")
    for key, path, sha in (
        ("scope_decision", O.SCOPE, O.SCOPE_SHA), ("environment_receipt", O.RECEIPT, O.RECEIPT_SHA),
        ("helper", O.HELPER, O.HELPER_SHA), ("child", CHILD, CHILD_SHA),
        ("ops_run", OPS_RUN, OPS_RUN_SHA), ("ops_report", OPS_REPORT, OPS_REPORT_SHA),
        ("audio_profile", PROFILE, PROFILE_SHA), ("source_corpus", CORPUS, CORPUS_SHA),
        ("download_manifest", DOWNLOAD, DOWNLOAD_SHA),
    ):
        O.pin_object(admission.get(key), path, sha)
        bounded_pin(path, sha)
    runner = admission.get("runner", {})
    need(digest_ok(runner.get("sha256")), "Root must pin the reviewed model runner")
    O.pin_object(runner, SELF, runner["sha256"])
    bounded_pin(SELF, runner["sha256"])
    need((phase == "minimal8" and admission.get("previous_minimal") is None) or
         (phase == "functional32" and isinstance(admission.get("previous_minimal"), dict)),
         "Functional32 requires a separate reviewed actual8 predecessor")
    return runner["sha256"]


def check_ops():
    run, _ = O.json_input(OPS_RUN, OPS_RUN_SHA)
    need(run.get("schema") == "kat.omni.ops-run.v1" and run.get("status") == "pass" and
         run.get("child_exit") == 0 and run.get("child_started") is True and
         run.get("errors") == [] and run.get("postflight_unchanged") is True,
         "Exact prerequisite ops process did not complete successfully")
    checked = O.verify_report(OPS_REPORT, run["admission"]["sha256"])
    need(checked["report"]["sha256"] == OPS_REPORT_SHA and run["acceptance"] == checked,
         "Ops outer/inner receipt binding differs")
    return {"run_sha256": OPS_RUN_SHA, "report_sha256": OPS_REPORT_SHA, "primitive_rows": 3}


def audio_header(path):
    # Bounded header only. The unchanged native loader hashes both full weight files
    # under verify_files=True inside the bounded child before loading them.
    before = signature(path)
    with path.open("rb") as stream:
        raw = stream.read(8)
        need(len(raw) == 8, "Short safetensors header")
        length = struct.unpack("<Q", raw)[0]
        need(0 < length <= MAX_FILE, "Unreasonable safetensors header")
        header_raw = stream.read(length)
    need(len(header_raw) == length and before == signature(path), "Header changed while read")
    header = json.loads(header_raw)
    groups = {"audio_model.": [], "connector.": []}
    for key, value in header.items():
        if key == "__metadata__":
            continue
        prefixes = [prefix for prefix in groups if key.startswith(prefix)]
        need(len(prefixes) == 1, "Unexpected audio tensor namespace")
        groups[prefixes[0]].append(value["dtype"])
    need(len(groups["audio_model."]) == 525 and len(groups["connector."]) == 4,
         "Wrong 2B audio/connector tensor counts")
    mapping = {"F32": "torch.float32", "F16": "torch.float16", "BF16": "torch.bfloat16"}
    result = {"header_sha256": hashlib.sha256(header_raw).hexdigest(), "header_bytes": length,
              "weight_sha_validation": "Pinned immutable loader verify_files=True; no outer full-weight rehash"}
    for group, values in groups.items():
        need(len(set(values)) == 1 and values[0] in mapping, "Unexpected mixed/unknown checkpoint dtype")
        result["audio_dtype" if group == "audio_model." else "connector_dtype"] = mapping[values[0]]
    return result


def model_snapshot(admission):
    manifest, manifest_pin = O.json_input(DOWNLOAD, DOWNLOAD_SHA)
    need(manifest.get("schema") == "kat.omni.audio-download.v1" and manifest.get("host_id") == "m1-max" and
         manifest.get("repo_id") == "IndexTeam/Index-Translate-omni-2B" and manifest.get("revision") == REVISION,
         "Wrong audio-only manifest")
    rows = manifest["files"]
    need(len(rows) == 37 and sum(r["bytes"] for r in rows) == 6116516678, "Wrong exact file inventory")
    paths = [r["path"] for r in rows]
    need(len(set(paths)) == 37 and not any("visual297" in p for p in paths), "Wrong model path set")
    need(MODEL.is_dir() and not MODEL.is_symlink() and MODEL.resolve(strict=True) == MODEL,
         "Model root changed")
    inputs, inputs_pin = O.json_input(MODEL / "download-input.json")
    need(inputs == manifest, "Actual loaded model is not bound to the exact manifest")
    receipt, receipt_pin = declared(admission.get("download_receipt"), MODEL / "download-receipt.json")
    need(receipt.get("schema") == "kat.omni.download-complete.v1" and receipt.get("host_id") == "m1-max" and
         receipt.get("status") == "pass" and receipt.get("completed") == paths and
         receipt.get("manifest_sha256") == DOWNLOAD_SHA and receipt.get("compatibility_sha256") == OPS_REPORT_SHA,
         "Need all 37 exact completed downloads, bound to accepted ops")
    download_admission, download_admission_pin = declared(admission.get("weight_admission"))
    scope, _ = O.json_input(O.SCOPE, O.SCOPE_SHA)
    common_scope(download_admission, scope, permissions(download=True))
    need(receipt.get("admission_sha256") == download_admission_pin["sha256"],
         "Download receipt/root admission binding differs")
    expected = set(paths) | {"download-input.json", "download-receipt.json"}
    actual = {str(p.relative_to(MODEL)) for p in MODEL.rglob("*") if p.is_file()}
    need(actual - {"download-progress.json"} == expected and not any(p.is_symlink() for p in MODEL.rglob("*")),
         "Unexpected or incomplete actual model tree; preserve partials")
    records = {}
    for row in rows:
        rel = pathlib.PurePosixPath(row["path"])
        need(not rel.is_absolute() and ".." not in rel.parts, "Unsafe model relative path")
        path = MODEL.joinpath(*rel.parts)
        need(path.is_file() and not path.is_symlink() and path.resolve(strict=True) == path,
             "Unexpected model artifact origin")
        meta = signature(path)
        need(meta["bytes"] == row["bytes"], "Wrong model artifact length: " + row["path"])
        records[row["path"]] = {"stat": meta, "expected_sha256": row["sha256"]}
        if not row["path"].endswith(".safetensors"):
            _, pin = bounded_pin(path, row["sha256"])
            records[row["path"]]["checked_sha256"] = pin["sha256"]
    native, _ = O.json_input(MODEL / "weights-manifest.json",
                            "b701a22b1879933a876cca4500217ca76ae547a3df62bcaa6bb4b7206471d141")
    native_rows = {r["path"]: r for r in native["files"]}
    for row in rows:
        if row["path"].endswith(".safetensors"):
            need(native_rows[row["path"]] == {k: row[k] for k in ("path", "bytes", "sha256")},
                 "Loader full-weight expected digest differs from download")
    config, _ = O.json_input(MODEL / "language/config.json")
    hidden = config.get("text_config", config)["hidden_size"]
    need(hidden == 2048, "Unexpected 2B language embedding width")
    return {"model_root": str(MODEL), "revision": REVISION, "manifest": manifest_pin, "input": inputs_pin,
            "receipt": receipt_pin, "weight_admission": download_admission_pin, "files": records,
            "audio_header": audio_header(MODEL / "modules/audio529.safetensors"), "embedding_width": hidden,
            "full_weight_verification": "Source-enforced in immutable loader before model load, inside child deadline"}


def fixture_snapshot(admission):
    original, original_pin = O.json_input(CORPUS, CORPUS_SHA)
    fixture, fixture_pin = declared(admission.get("fixtures"), FIXTURES)
    need(fixture.get("schema") == "kat.omni.audio-fixtures.v1" and fixture.get("synthesized") is True and
         fixture.get("live_microphone") is False and fixture.get("speaker_playback") is False,
         "Need synthesized file-only fixtures")
    rows, source_rows = fixture["cases"], original["cases"]
    need([r["id"] for r in rows] == ALL_IDS and [r["id"] for r in source_rows] == ALL_IDS,
         "Need all eight fixed fixture IDs in original order")
    files, wave_records = {}, {}
    for row, source in zip(rows, source_rows):
        need({k: row.get(k) for k in SOURCE_FIELDS} == {k: source[k] for k in SOURCE_FIELDS},
             "Fixture source/voice/task recipe changed: " + row["id"])
        for key in ("text_file", "wav"):
            need(pathlib.PurePath(row[key]).name == row[key], "Fixture path must be a sibling file")
        text, pin = bounded_pin(FIXTURES.parent / row["text_file"], row["text_sha256"])
        need(text == (row["transcript"] + "\n").encode("utf-8"), "Source transcript bytes changed")
        files[row["text_file"]] = pin
        need(digest_ok(row.get("wav_sha256")), "No completed WAV hash")
        wav_path = FIXTURES.parent / row["wav"]
        _, files[row["wav"]] = bounded_pin(wav_path, row["wav_sha256"])
        with wave.open(str(wav_path), "rb") as stream:
            need((stream.getnchannels(), stream.getsampwidth(), stream.getframerate(), stream.getcomptype()) ==
                 (1, 2, 16000, "NONE"), "Need mono PCM16 16kHz WAV")
            frames = stream.getnframes()
            samples = array.array("h", stream.readframes(frames))
        need(sys.byteorder == "little" and len(samples) == frames and frames > 0, "Invalid PCM data")
        duration = frames / 16000
        peak = max(abs(v) for v in samples) / 32768
        need(math.isfinite(row["duration_seconds"]) and abs(row["duration_seconds"] - duration) < 1 / 16000 and
             math.isfinite(row["absolute_peak"]) and abs(row["absolute_peak"] - peak) < 1 / 32768 and peak > 0,
             "Audio duration/peak metadata differs or fixture is silent")
        window = "short<=8s" if duration <= 8 else "long>8s"
        need(row.get("window_class") == window, "Audio window class differs")
        wave_records[row["id"]] = {"duration_seconds": duration, "absolute_peak": peak,
                                  "window_class": window, "wav_sha256": row["wav_sha256"]}
    return fixture, {"source": original_pin, "fixture": fixture_pin, "files": files, "audio": wave_records}


def snapshot(admission, runner_sha):
    sources = O.source_snapshot(OPS_RUNNER_SHA)
    extra = {}
    for path, digest in ((SELF, runner_sha), (CHILD, CHILD_SHA), (AUDIO_CODE, AUDIO_CODE_SHA),
                         (OPS_RUN, OPS_RUN_SHA), (OPS_REPORT, OPS_REPORT_SHA), (CORPUS, CORPUS_SHA)):
        extra[str(path)] = bounded_pin(path, digest)[1]
    fixture, fixtures = fixture_snapshot(admission)
    model = model_snapshot(admission)
    profile, profile_pin = O.json_input(PROFILE, PROFILE_SHA)
    identity = {"model_root": str(MODEL), "revision": REVISION, "download_receipt_sha256": model["receipt"]["sha256"],
                "download_input_sha256": model["input"]["sha256"], "fixture_sha256": fixtures["fixture"]["sha256"],
                "corpus_sha256": CORPUS_SHA, "profile_sha256": PROFILE_SHA, "environment_sha256": O.RECEIPT_SHA,
                "helper_sha256": O.HELPER_SHA, "runner_sha256": runner_sha, "child_sha256": CHILD_SHA}
    return fixture, profile, {"sources": sources, "extra_sources": extra, "ops": check_ops(),
                             "model": model, "fixtures": fixtures, "input_identity": identity}


def finite_number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value >= 0


def verify_report(path, phase, admission_sha, fixture, profile, snap):
    report, pin = O.json_input(path)
    expected_fields = {"schema": "kat.omni.compatibility.v1", "host_id": "m1-max", "mode": "audio-only",
                       "status": "pass", "environment_sha256": O.RECEIPT_SHA, "admission_sha256": admission_sha,
                       "autocast": "none", "mps_fallback": "disabled", "model_revision": REVISION,
                       "model_input_manifest_sha256": snap["model"]["input"]["sha256"]}
    for key, value in expected_fields.items():
        need(report.get(key) == value, "Wrong model report field: " + key)
    need(report.get("mps_built") is True and report.get("mps_available") is True, "MPS not available")
    for key in ("publisher_environment", "live_microphone", "speaker_playback"):
        need(report.get(key) is False, "Unexpected scope: " + key)
    plan, _ = O.json_input(O.PLAN, O.PLAN_SHA)
    need(report.get("versions") == {r["name"]: r["version"] for r in plan["packages"]}, "Version coverage differs")
    need(report.get("torch_file") == str(O.TORCH_INIT) and report.get("transformers_file") == str(O.TRANSFORMERS_INIT),
         "Wrong actual Torch/Transformers origins")
    actual = report["actual"]
    header = snap["model"]["audio_header"]
    need(actual.get("language_dtype") == "torch.bfloat16" and actual.get("language_device") in MPS and
         actual.get("audio_dtype") == header["audio_dtype"] and actual.get("audio_device") in MPS,
         "Observed language/audio dtype/device differs from pinned load policy/checkpoint")
    need("language_attention" in actual and "audio_attention" in actual, "Missing attention observations")
    generation_config = report["generation_config"]
    need(generation_config.get("num_beams") == 1 and generation_config.get("num_return_sequences") == 1 and
         generation_config.get("do_sample") is False, "Unexpected generation configuration")
    need(finite_number(report.get("load_and_verify_seconds")), "Missing load/verify time")
    ids = contract(phase)["fixture_ids"]
    by_id = {r["id"]: r for r in fixture["cases"]}
    expected = [(ident, task, repeat) for repeat in range(2) for ident in ids for task in TASKS[by_id[ident]["source"]]]
    rows = report.get("cases")
    need(isinstance(rows, list) and len(rows) == len(expected), "Wrong exact result count or empty corpus")
    need([(r.get("fixture_id"), r.get("task"), r.get("repeat")) for r in rows] == expected,
         "Duplicate, reordered or missing fixture/task/repeat tuple")
    for row in rows:
        source = by_id[row["fixture_id"]]
        need(row.get("source") == source["source"] and row.get("fixture_origin") == source["origin"] and
             row.get("wav_sha256") == source["wav_sha256"] and row.get("prompt") == profile["task_prompts"][row["task"]],
             "Actual request provenance differs")
        need(isinstance(row.get("text"), str) and row["text"].strip(), "Empty or non-text output")
        gen = row.get("generation", {})
        token_ids = gen.get("token_ids")
        need(isinstance(token_ids, list) and 1 <= len(token_ids) <= 256 and
             all(isinstance(t, int) and not isinstance(t, bool) and t >= 0 for t in token_ids) and
             gen.get("output_tokens") == len(token_ids) and gen.get("stop") == "eos" and
             token_ids[-1] in (248044, 248046), "Missing full token sequence or non-EOS/limited generation")
        need(gen.get("max_new_tokens") == 256 and gen.get("do_sample") is False and
             gen.get("temperature") is None and gen.get("eos_token_id") == [248044, 248046],
             "Actual generation arguments changed")
        need(isinstance(gen.get("input_embedding_tokens"), int) and gen["input_embedding_tokens"] > 0,
             "Missing actual input embedding count")
        need(row.get("functional_flags") == {"empty": False, "generation_limit": False}, "Helper functional failure")
        encoded = row.get("audio_encoding", {})
        segments = encoded.get("segments")
        need(isinstance(segments, list) and len(segments) == 1, "Need one observed encoded segment per WAV")
        segment = segments[0]
        shape = segment.get("shape")
        need(isinstance(shape, list) and len(shape) == 2 and
             all(isinstance(v, int) and not isinstance(v, bool) and v > 0 for v in shape) and
             shape[1] == snap["model"]["embedding_width"] and segment.get("device") in MPS and
             segment.get("dtype") == header["connector_dtype"], "Encoded audio shape/dtype/device differs")
        need(all(finite_number(v) for v in (row.get("seconds"), gen.get("seconds"), encoded.get("seconds"))),
             "Missing/invalid measured operation duration")
        for key in ("mps_allocated_bytes_after", "mps_driver_bytes_after", "process_maxrss_bytes"):
            need(isinstance(row.get(key), int) and not isinstance(row[key], bool) and row[key] >= 0,
                 "Missing process allocation observation: " + key)
    repeated = []
    for ident in ids:
        for task in TASKS[by_id[ident]["source"]]:
            pair = [r for r in rows if r["fixture_id"] == ident and r["task"] == task]
            repeated.append({"fixture_id": ident, "task": task,
                             "text_exact": pair[0]["text"] == pair[1]["text"],
                             "token_ids_exact": pair[0]["generation"]["token_ids"] == pair[1]["generation"]["token_ids"]})
    return {"report": pin, "phase": phase, "generate_calls": len(rows),
            "asr_calls": len(ids) * 2, "translation_calls": len(ids) * 2, "unique_audio_inputs": len(ids),
            "all_exact_tuples": True, "all_nonempty_terminal_eos": True, "all_generation_args_exact": True,
            "repeat_comparisons": repeated, "actual": actual, "observed_checkpoint_dtype_match": True,
            "quality_review": "pending separate root semantic review; completion is not quality acceptance",
            "memory_scope": "Standalone model process; sampled MPS allocations and lifetime process RSS, not whole app",
            "timing_scope": "Functional durations only; no paired speed claim or live/streaming latency"}


def verify_origins(path, pid, helper_argv):
    origins, pin = O.json_input(path)
    need(origins.get("schema") == "kat.omni.actual-imports.v1" and origins.get("status") == "completed" and
         origins.get("pid") == pid and origins.get("argv") == helper_argv and
         origins.get("helper") == str(O.HELPER) and origins.get("helper_sha256") == O.HELPER_SHA and
         origins.get("python_executable") == str(O.PYTHON.resolve(strict=True)) and
         origins.get("python_version", [])[:2] == [3, 11] and origins.get("no_site") is True and
         origins.get("dont_write_bytecode") is True, "Child origin/process provenance differs")
    modules = origins["modules"]
    required = {
        "torch": O.TORCH_INIT, "transformers": O.TRANSFORMERS_INIT,
        "index_omni": MODEL / "index_omni/__init__.py",
        "index_omni.loader": MODEL / "index_omni/loader.py",
        "index_omni.audio_generation": MODEL / "index_omni/audio_generation.py",
        "index_omni.audio_encoding_2b35b": MODEL / "index_omni/audio_encoding_2b35b.py",
        "index_omni.audio_frontends": MODEL / "index_omni/audio_frontends.py",
        "transformers.models.qwen3_5.modeling_qwen3_5": O.SITE / "transformers/models/qwen3_5/modeling_qwen3_5.py",
        "transformers.models.qwen3_omni_moe.modeling_qwen3_omni_moe": AUDIO_CODE,
    }
    for name, expected in required.items():
        need(modules.get(name) == str(expected), "Actual module origin differs: " + name)
    roots = {"index_omni": MODEL / "index_omni", "torch": O.TORCH_INIT.parent,
             "transformers": O.TRANSFORMERS_INIT.parent,
             "safetensors": (O.SITE / "safetensors").resolve(strict=True),
             "librosa": (O.SITE / "librosa").resolve(strict=True)}
    for name, origin in modules.items():
        root = roots[name.split(".")[0]]
        need(pathlib.Path(origin).is_relative_to(root), "Imported module escaped pinned root: " + name)
    paths = origins["sys_path"]
    need(paths[:2] == [str(MODEL), str(O.SITE)], "Model/site import precedence differs")
    need(all(p and pathlib.Path(p).resolve().is_relative_to(O.PYHOME / "lib") and
             "site-packages" not in pathlib.Path(p).parts for p in paths[2:]),
         "Unexpected post-helper import search path")
    return {"receipt": pin, "required_modules": list(required), "all_recorded_origins_bound": True}



def predecessor(admission, fixture, profile, snap):
    prior = admission["previous_minimal"]
    entry = prior.get("run", {})
    run_path = pathlib.Path(entry.get("path", ""))
    if not run_path.is_absolute():
        run_path = ROOT / run_path
    need(run_path.name == "run.json" and run_path.parent.parent.resolve(strict=True) == BASE and
         run_path.parent.name.startswith("e10-omni-minimal8-"), "Wrong actual8 predecessor location")
    run, run_pin = declared(entry, run_path)
    need(run.get("schema") == "kat.omni.model-run.v1" and run.get("host_id") == "m1-max" and
         run.get("phase") == "minimal8" and run.get("status") == "pass" and
         run.get("child_started") is True and run.get("child_exit") == 0 and
         run.get("errors") == [] and run.get("postflight_unchanged") is True and
         run.get("input_identity") == snap["input_identity"],
         "Prior process/inputs are not the successful exact actual8 phase")
    report_path = run_path.parent / "model/report.json"
    _, report_pin = declared(prior.get("report"), report_path)
    checked = verify_report(report_path, "minimal8", run["admission"]["sha256"], fixture, profile, snap)
    need(checked == run.get("acceptance") and checked["report"]["sha256"] == report_pin["sha256"],
         "Prior actual8 outer/inner report differs")
    checked_origins = verify_origins(run_path.parent / "model/import-origins.json",
                                     run["child_pid"], run["helper_argv"])
    need(checked_origins == run.get("origins"), "Prior actual imports differ")
    decision, decision_pin = declared(prior.get("semantic_decision"))
    expected_tuples = [[ident, task, repeat] for repeat in range(2) for ident in MINIMAL_IDS
                       for task in TASKS["en" if "-en-" in ident else "zh"]]
    need(decision.get("schema") == "kat.omni.minimal-review.v1" and
         decision.get("host_id") == "m1-max" and decision.get("decision") == "admit_functional32" and
         decision.get("minimal_run_sha256") == run_pin["sha256"] and
         decision.get("minimal_report_sha256") == report_pin["sha256"] and
         decision.get("reviewed_tuples") == expected_tuples and
         decision.get("asr_and_translation_read") is True and
         decision.get("language_numbers_negation_omission_reviewed") is True and
         decision.get("unresolved_gross_quality_failures") == [] and
         isinstance(decision.get("reason"), str) and decision["reason"].strip(),
         "Expansion needs a separately pinned root review of all eight complete ASR/translation results")
    return {"run": run_pin, "report": report_pin, "semantic_decision": decision_pin,
            "actual8_revalidated": True, "automatic_quality_acceptance": False}


def load_ops_module():
    bounded_pin(OPS_RUNNER, OPS_RUNNER_SHA)
    spec = importlib.util.spec_from_file_location("kat_omni_frozen_ops_guard", OPS_RUNNER)
    need(spec is not None and spec.loader is not None, "Cannot load frozen stdlib guard")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    global O
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", choices=tuple(DEADLINES), required=True)
    parser.add_argument("--admission", type=pathlib.Path, required=True)
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    need(pathlib.Path(__file__).resolve(strict=True) == SELF, "Use the reviewed owned runner path")
    O = load_ops_module()  # Pure stdlib module; no ML import or automatic main.
    out = args.out.absolute()
    need(out.parent.resolve(strict=True) == BASE and out.name.startswith("e10-omni-" + args.phase + "-") and
         not out.exists() and not out.is_symlink(), "Use a fresh direct phase output; preserve prior attempts")
    admission_path = args.admission.absolute()
    need(admission_path.parent.resolve(strict=True) == BASE and not admission_path.is_symlink(),
         "Separate root-issued admission must be a direct continuation child")
    child_out = out / "model"
    helper_args = ["--environment", str(O.RECEIPT), "--admission", str(admission_path),
                   "--out", str(child_out), "--model", str(MODEL), "--fixtures", str(FIXTURES), "--repeats", "2"]
    if args.phase == "functional32":
        helper_args.append("--all-cases")
    helper_args.append("--execute")
    helper_argv = [str(O.HELPER)] + helper_args
    argv = [str(O.PYTHON), "-S", "-B", str(CHILD), str(O.HELPER), O.HELPER_SHA,
            str(child_out / "import-origins.json"), "--"] + helper_args
    env = {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8",
        "PYTHONHOME": str(O.PYHOME), "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1",
        "PYTHONPATH": "", "PYTHONIOENCODING": "utf-8", "PYTORCH_ENABLE_MPS_FALLBACK": "0",
        "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
        "HF_HOME": str(child_out / "cache/hf"), "NUMBA_CACHE_DIR": str(child_out / "cache/numba"),
        "TORCH_HOME": str(child_out / "cache/torch"), "TMPDIR": str(out / "tmp"),
    }
    if not args.execute:
        print(json.dumps({"execute": False, "argv": argv, "env": env, "contract": contract(args.phase)}, indent=2))
        return 0
    need(platform.system() == "Darwin" and platform.machine() == "arm64" and
         platform.node().split(".")[0] == "<HOSTNAME>", "This runner is pinned to verified M1 host <HOSTNAME>")
    out.mkdir(mode=0o700)
    (out / "tmp").mkdir()
    result = {"schema": "kat.omni.model-run.v1", "host_id": "m1-max", "phase": args.phase, "status": "running",
              "started": O.now(), "pid": os.getpid(), "argv": argv, "helper_argv": helper_argv, "env": env,
              "environment_inheritance": "none; exact allowlisted child environment",
              "contract": contract(args.phase), "errors": [], "child_pid": None, "child_exit": None,
              "child_started": False, "cleanup_events": [], "product_integration": False, "redistribution": False,
              "deadline_scope": "Whole child including loader verification, load and calls; TERM/KILL grace <=10s"}
    O.write_json(out / "run.json", result)
    proc, before, runner_sha = None, None, None
    handlers = {}

    def interrupted(signum, frame):
        raise O.Stopped("Runner interrupted by signal " + str(signum))

    for signum in (signal.SIGINT, signal.SIGTERM):
        handlers[signum] = signal.signal(signum, interrupted)
    try:
        admission, admission_pin = O.json_input(admission_path)
        result["admission"] = admission_pin
        (out / "admission.json").write_bytes(O.small(admission_path, admission_pin["sha256"])[0])
        runner_sha = policy(admission, args.phase)
        fixture, profile, before = snapshot(admission, runner_sha)
        O.write_json(out / "before.json", before)
        result["input_identity"] = before["input_identity"]
        if args.phase == "functional32":
            result["predecessor"] = predecessor(admission, fixture, profile, before)
        hardware = subprocess.run(["/usr/sbin/sysctl", "-n", "machdep.cpu.brand_string"],
                                  env={"PATH": env["PATH"]}, capture_output=True, text=True, timeout=5, check=True)
        result["cpu_brand"] = hardware.stdout.strip()
        need(result["cpu_brand"] == "Apple M1 Max", "Require actual M1 Max hardware")
        O.write_json(out / "run.json", result)
        with (out / "stdout.log").open("xb") as stdout, (out / "stderr.log").open("xb") as stderr:
            started = time.monotonic()
            proc = subprocess.Popen(argv, cwd=str(ROOT), env=env, stdout=stdout, stderr=stderr, start_new_session=True)
            result.update(child_pid=proc.pid, child_started=True, child_started_at=O.now())
            O.write_json(out / "run.json", result)
            try:
                result["child_exit"] = proc.wait(timeout=DEADLINES[args.phase])
            except subprocess.TimeoutExpired:
                result["timed_out"] = True
                raise RuntimeError("Owned model child exceeded its fixed phase deadline")
            finally:
                O.stop_owned_child(proc, result["cleanup_events"])
                result.update(child_exit=proc.poll(), child_finished_at=O.now(),
                              child_elapsed_seconds=time.monotonic() - started)
        need(result["child_exit"] == 0, "Model child exited unsuccessfully; keep partial report/logs")
        result["acceptance"] = verify_report(child_out / "report.json", args.phase,
                                              admission_pin["sha256"], fixture, profile, before)
        result["origins"] = verify_origins(child_out / "import-origins.json", proc.pid, helper_argv)
    except BaseException as exc:
        result["errors"].append({"type": type(exc).__name__, "message": str(exc), "traceback": traceback.format_exc()})
    finally:
        try:
            O.stop_owned_child(proc, result["cleanup_events"])
            if proc is not None:
                result["child_exit"] = proc.poll()
        except BaseException as exc:
            result["errors"].append({"stage": "owned_child_cleanup", "type": type(exc).__name__, "message": str(exc)})
        try:
            if before is not None:
                _, _, after = snapshot(admission, runner_sha)
                O.write_json(out / "after.json", after)
                need(after == before, "Pinned sources/model metadata/audio inputs/environment changed")
                need(O.small(admission_path)[1] == result["admission"], "Root admission changed")
                if args.phase == "functional32":
                    need(predecessor(admission, fixture, profile, after) == result["predecessor"],
                         "Actual8 predecessor or root review changed")
                result["postflight_unchanged"] = True
        except BaseException as exc:
            result["errors"].append({"stage": "postflight", "type": type(exc).__name__, "message": str(exc)})
        for name in ("stdout.log", "stderr.log", "model/report.json", "model/import-origins.json"):
            path = out / name
            if path.exists():
                try:
                    result.setdefault("output_pins", {})[name] = bounded_pin(path)[1]
                except Exception as exc:
                    result["errors"].append({"stage": "output_pin", "file": name, "message": str(exc)})
        result["finished"] = O.now()
        result["status"] = "pass" if not result["errors"] else "fail"
        result["scope"] = "Exact file-only functional phase; separate semantic review required. No speed/app/live/cancel/product acceptance"
        result["placement_limit"] = "First tower parameter and encoded connector output observed; not every parameter or full state"
        O.write_json(out / "run.json", result)
        O.write_json(out / ("completed.json" if result["status"] == "pass" else "failed.json"), result)
        for signum, previous in handlers.items():
            signal.signal(signum, previous)
    print(json.dumps({"status": result["status"], "phase": args.phase, "child_pid": result["child_pid"],
                      "child_exit": result["child_exit"], "out": str(out)}, ensure_ascii=False))
    return 0 if result["status"] == "pass" else 1


if __name__ == "__main__":
    raise SystemExit(main())
