#!/usr/bin/env python3
"""Sequential E07 Mac Metal experiment, with iOS-like MTP2 and immutable inputs.

The existing v1.1 candidate is reused. By default a fresh d812 baseline is built
with the same SDK/compiler, because the historical static tree uses SDK 27.0.
No source/pin/app/signing/install/device/store writes occur. This launcher is
not physical iPhone, Android Vulkan/MTP1, whole-app memory or MLX acceptance.
Root scheduling must reserve an uncontended M1 Max window before execution.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import signal
import statistics
import subprocess
import sys
import tarfile
import time

from llama_build_candidate import BASELINE, CANDIDATE, ROOT, TRACE_PROTOCOL, sha
from llama_state_smoke import CASES, LONG_TEXT, LONG_TARGET, GUARD_BUDGET, SUFFIX, prefix, FixtureInsufficient, clean_success, cancel_passed

PREP = ROOT / ".build/translation-continuation-2026-12-01/llama-prep"
RESEARCH = ROOT / "scripts/research/mac-index-runtime"
PYHOME = ROOT / "Dependencies/build/macos15/StandalonePython/python"
PYTHON = PYHOME / "bin/python3.11"
CMAKE = ROOT / ".build/translation-experiments-2026-12-01/candidate/build-tools/cmake/data/bin/cmake"
METRICS = ROOT / ".build/mac-index-runtime/libmetrics.dylib"
NATIVE = ROOT / "shared/native/TranslationRuntime"
MODEL_SHA = "9cc6758b0007f4cbf42ea3400768cbff91ae74ef8d640e467158348426d33713"
MODEL_BYTES = 5780090304
MODEL_REVISION = "d01404384ba429b93f5f63d43573812d103b5bcd"
ARCHIVE_SHA = "00fe7d900aac2906edb7fee0a11c7255709f72c022ac1ba54a58984562eaf60c"
KINDS = ("nomtp", "nomtp-trace", "mtp-trace", "mtp")
UPSTREAM_CASES = ("rollback", "rollback_bound", "replay")
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def artifact(path):
    path = Path(path).resolve()
    return dict(path=str(path), bytes=path.stat().st_size, sha256=sha(path))


def write_new(path, value):
    with path.open("x") as stream:
        json.dump(value, stream, ensure_ascii=False, indent=2, allow_nan=False)
        stream.write("\n")


def update(path, value):
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n")
    temporary.replace(path)


def git(source, *arguments):
    return subprocess.check_output(["git", "-C", str(source), *arguments], text=True).strip()


def require_source():
    source = ROOT / "Dependencies/vendor/llama.cpp"
    if git(source, "rev-parse", "HEAD") != BASELINE or git(source, "status", "--porcelain"):
        raise RuntimeError("The baseline vendor source is not the expected clean d812 revision")
    return source


def verify_candidate_source(receipt):
    proof = receipt["source_proof"]["receipt"]
    source = Path(receipt["source"]).resolve()
    archive = PREP / "llama-v1.1.0.tar.gz"
    if proof["revision"] != CANDIDATE or proof["archive_sha256"] != ARCHIVE_SHA or sha(archive) != ARCHIVE_SHA:
        raise RuntimeError("Candidate source archive pin changed")
    expected = set()
    with tarfile.open(archive) as tar:
        for member in tar:
            if not member.isfile():
                continue
            root_prefix = source.name + "/"
            if not member.name.startswith(root_prefix):
                raise RuntimeError("Unexpected archived source root")
            relative = member.name[len(root_prefix):]
            path = source / relative
            if not path.resolve().is_relative_to(source):
                raise RuntimeError("Archived source path escapes the pinned tree")
            expected.add(relative)
            data = tar.extractfile(member).read()
            if not path.is_file() or sha(path) != hashlib.sha256(data).hexdigest():
                raise RuntimeError("Candidate source content changed: " + relative)
    actual = {str(p.relative_to(source)) for p in source.rglob("*") if p.is_file()}
    if actual != expected:
        raise RuntimeError("Candidate extracted tree contains missing or additional files")
    return dict(archive=artifact(archive), source=str(source), files_verified=len(expected))


def validate_build(directory, revision, require_trace=False):
    directory = directory.resolve()
    receipt_path = directory / "build-receipt.json"
    receipt = json.loads(receipt_path.read_text())
    if receipt.get("status") != "built_not_run" or receipt.get("revision") != revision:
        raise RuntimeError("Incomplete/wrong-revision build receipt: " + str(directory))
    if receipt.get("host_cpu") != "Apple M1 Max":
        raise RuntimeError("Runtime was not built on the required M1 Max")
    if any(entry["returncode"] != 0 for entry in receipt["commands"]):
        raise RuntimeError("Build receipt includes a failed command")
    for name, row in receipt["inputs"].items():
        if sha(NATIVE / name) != row["sha256"] or sha(directory / "native" / name) != row["sha256"]:
            raise RuntimeError("Native source changed since build: " + name)
    for name, row in receipt["artifacts"].items():
        if sha(directory / name) != row["sha256"]:
            raise RuntimeError("Built library changed: " + name)
    for path, row in receipt["static_libraries"].items():
        if sha(Path(path)) != row["sha256"]:
            raise RuntimeError("Built static archive changed: " + path)
    kinds = KINDS if require_trace else ("nomtp", "mtp-trace", "mtp")
    required = {"libTranslationRuntime-" + kind + ".dylib" for kind in kinds}
    if not required.issubset(receipt["artifacts"]):
        raise RuntimeError("Missing target-only/MTP2/trace artifacts")
    if require_trace:
        if receipt.get("trace_protocol") != TRACE_PROTOCOL:
            raise RuntimeError("Diagnostic wrapper must use trace protocol " + str(TRACE_PROTOCOL))
        for name, row in receipt["trace_generated_inputs"].items():
            if sha(directory / "trace" / name) != row["sha256"]:
                raise RuntimeError("Generated trace source changed: " + name)
    upstream = receipt.get("upstream_state_test_artifact")
    if upstream is not None:
        if (Path(upstream["path"]).stat().st_size != upstream["bytes"] or
                sha(Path(upstream["path"])) != upstream["sha256"]):
            raise RuntimeError("Pinned upstream executable changed")
    elif require_trace and revision == CANDIDATE:
        raise RuntimeError("Missing pre-execution upstream executable pin")
    return receipt, dict(receipt=artifact(receipt_path), artifacts=receipt["artifacts"],
                         inputs=receipt["inputs"], revision=revision,
                         trace_protocol=receipt.get("trace_protocol"),
                         upstream_executable=upstream)


def build_tree(receipt):
    paths = [Path(p) for p in receipt["static_libraries"] if Path(p).name == "libllama.a"]
    if len(paths) != 1:
        raise RuntimeError("Cannot identify the exact llama build tree")
    return paths[0].parent.parent


def build_toolchain(receipt):
    tree = build_tree(receipt)
    cache = (tree / "CMakeCache.txt").read_text()
    info = (tree / "common/build-info.cpp").read_text()
    def value(name):
        match = re.search(r"^" + re.escape(name) + r":[^=]*=(.*)$", cache, re.M)
        return match.group(1) if match else None
    compiler = re.search(r'LLAMA_COMPILER = "([^"]+)"', info)
    banner = re.search(r'LLAMA_COMMIT = "([^"]+)"', info)
    return dict(tree=str(tree), sdk=value("CMAKE_OSX_SYSROOT"),
                architecture=value("CMAKE_OSX_ARCHITECTURES"),
                deployment=value("CMAKE_OSX_DEPLOYMENT_TARGET"),
                compiler=compiler.group(1) if compiler else None,
                banner_commit=banner.group(1) if banner else None,
                banner_warning="Archive builds can inherit the parent Kat Git banner; exact source revision comes from the archive receipt.",
                configuration={name:value(name) for name in
                               ("CMAKE_BUILD_TYPE", "GGML_METAL", "GGML_BLAS",
                                "GGML_OPENMP", "GGML_NATIVE", "GGML_METAL_EMBED_LIBRARY")})


def read_smoke(path, model_sha, suite, library_sha):
    rows = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    if not rows or rows[-1].get("type") != "completed" or rows[-1].get("passed") is not True:
        raise RuntimeError("Incomplete/failed lifecycle result: " + str(path))
    if rows[0].get("corpus") != CASES or rows[0].get("model_sha256") != model_sha:
        raise RuntimeError("Lifecycle model or input corpus differs")
    if any(r.get("passed") is not True for r in rows if r.get("type") == "check"):
        raise RuntimeError("Lifecycle has an unsuccessful check")
    if rows[0].get("suite") != suite or rows[0].get("library_sha256") != library_sha:
        raise RuntimeError("Lifecycle suite/library pin mismatch")
    case_rows = [r for r in rows if r.get("type") == "case"]
    cases = {r["id"]:r for r in case_rows}
    if len(case_rows) != len(CASES) or set(cases) != {x["id"] for x in CASES}:
        raise RuntimeError("Lifecycle case set is incomplete or duplicated")
    if any(not clean_success(row) for row in case_rows) or any(row.get("watchdog_triggered") for row in rows):
        raise RuntimeError("Lifecycle includes an invalid response or watchdog cancellation")
    checks = {row["name"]:row for row in rows if row.get("type") == "check"}
    required = {"cancel-before", "cancel-partial", "same-input-recovery-before",
                "same-input-recovery-partial", "small-output-buffer", "input-overflow",
                "recovery-after-unload-reload"}
    if not required.issubset(checks):
        raise RuntimeError("Required basic ABI lifecycle check is missing")
    if not cancel_passed(checks["cancel-before"], "before") or not cancel_passed(checks["cancel-partial"], "partial"):
        raise RuntimeError("Recorded cancellation does not prove its declared phase")
    if suite == "full":
        cov = rows[-1].get("coverage", {})
        if cov.get("observed_prefill") != "passed" or cov.get("output_budget_guard") != "passed":
            raise RuntimeError("Diagnostic phase or output-budget coverage missing")
        required = {"cancel-after-observed-prefill-batch", "same-input-recovery-prefill",
                    "explicit-output-budget-guard"}
        if not required.issubset(checks) or not cancel_passed(checks["cancel-after-observed-prefill-batch"], "prefill"):
            raise RuntimeError("Observed prefill or budget-guard check is missing/invalid")
        refs = [row for row in rows if row.get("type") == "reference" and row.get("id") == "fresh-long"]
        if len(refs) != 1 or not clean_success(refs[0]) or refs[0]["text"] != LONG_TEXT or refs[0]["target"] != LONG_TARGET:
            raise RuntimeError("Fresh long reference is incomplete or uses a different fixture")
        for name in ("same-input-recovery-prefill", "same-input-recovery-partial"):
            row = checks[name]
            if (not clean_success(row) or row.get("input_text") != LONG_TEXT or
                    row.get("input_target") != LONG_TARGET or row.get("output") != refs[0]["output"]):
                raise RuntimeError("The cancelled input did not recover to its fresh complete reference")
    return rows, cases


def natural_context_coverage(rows):
    """The 4-token trace guard cannot establish the unchanged 2048 context boundary."""
    observations = [row for row in rows
                    if row.get("type") == "coverage" and row.get("name") == "natural_context_boundary"]
    if len(observations) != 1:
        return dict(covered=False, status="missing_or_ambiguous", observations=len(observations),
                    context_tokens=2048, integration_blocked=True)
    row = observations[0]
    trace = row.get("trace", {})
    tokens = row.get("prompt_tokens")
    covered = (row.get("status") == "observed_native_context_budget"
               and isinstance(tokens, int) and 0 < tokens <= 1536
               and row.get("code") == 1 and row.get("output") == ""
               and row.get("watchdog_triggered") is False
               and trace.get("configured_output_budget") == 0
               and trace.get("effective_budget") == 2048-tokens
               and trace.get("budget_hits") == 1)
    return dict(covered=covered, status=row.get("status"), context_tokens=2048,
                prompt_tokens=tokens, observed_effective_budget=trace.get("effective_budget"),
                configured_output_budget=trace.get("configured_output_budget"),
                budget_hits=trace.get("budget_hits"), integration_blocked=not covered,
                note="Natural limit attribution requires 2048 minus actual prompt tokens; trace budget 4 remains a separate guard test")


def trace_coverage(stderr, require_replay):
    text = ANSI.sub("", stderr.read_text())
    rounds = [tuple(map(int, x)) for x in re.findall(r"KAT_E07_VERIFY drafted=(\d+) accepted=(\d+)", text)]
    invalid = [dict(drafted=d, accepted=a) for d,a in rounds if a > d or d > 2]
    counts = dict(rounds=len(rounds), accepted_tokens=sum(a for d,a in rounds),
                  rejected_tokens=sum(d-a for d,a in rounds),
                  full_accept_rounds=sum(d > 0 and a == d for d,a in rounds),
                  partial_accept_rounds=sum(0 < a < d for d,a in rounds),
                  zero_accept_rounds=sum(d > 0 and a == 0 for d,a in rounds))
    allocation_lines = [line for line in text.splitlines()
                        if "RS buffer size" in line or ("rs_seq" in line and "size =" in line)]
    replay_lines = [line for line in allocation_lines if re.search(r"\brs_seq\s+replay\b", line)]
    passed = (not invalid and counts["accepted_tokens"] > 0 and counts["rejected_tokens"] > 0
              and counts["full_accept_rounds"] > 0 and counts["partial_accept_rounds"] > 0
              and "Kat Index: MTP enabled, 2 draft tokens" in text
              and bool(allocation_lines) and (bool(replay_lines) or not require_replay))
    return dict(passed=passed, counts=counts, invalid_rounds=invalid,
                replay_required=require_replay, replay_allocation_lines=replay_lines,
                allocation_lines=allocation_lines, log=artifact(stderr),
                scope="Natural accepted/rejected draft coverage during a completed lifecycle suite; no forced token decisions")


def differences(a, b, label):
    return [dict(comparison=label, id=item["id"], target=item["target"], text=item["text"],
                 baseline_output=a[item["id"]]["output"], candidate_output=b[item["id"]]["output"])
            for item in CASES if a[item["id"]]["output"] != b[item["id"]]["output"]]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root", type=Path, required=True)
    parser.add_argument("--candidate-build", type=Path, default=PREP / "candidate-build-r2")
    old = parser.add_mutually_exclusive_group()
    old.add_argument("--baseline-build", type=Path, help="Reuse a matching-toolchain d812 build receipt with diagnostic trace protocol 2")
    old.add_argument("--reuse-static", type=Path,
                     help="Diagnostic-only historical static relink; no valid timing comparison or source-identity claim")
    parser.add_argument("--model", type=Path, default=ROOT / "model-store/downloads/Index-Translate-9B.Q4_K_M.gguf")
    parser.add_argument("--ios-compile", action="store_true",
                        help="After Mac work, compile an isolated generic iOS arm64 MTP2 library; no signing or installation")
    args = parser.parse_args()
    def interrupted(signum, frame):
        raise KeyboardInterrupt("Launcher interrupted by signal " + str(signum))
    signal.signal(signal.SIGTERM, interrupted)
    brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    if platform.system() != "Darwin" or platform.machine() != "arm64" or brand != "Apple M1 Max":
        raise RuntimeError("E07 is restricted to the designated M1 Max")
    out = args.output_root.resolve()
    if not out.is_relative_to(ROOT / ".build"):
        raise ValueError("Use a new isolated output directory under project .build")
    out.mkdir(parents=True, exist_ok=False)
    state = dict(status="preflight", started=time.time(), commands=[])
    update(out / "state.json", state)
    env = dict(os.environ, DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer",
               PYTHONHOME=str(PYHOME), PYTHONPATH="", PYTHONNOUSERSITE="1",
               PYTHONDONTWRITEBYTECODE="1", HF_HUB_OFFLINE="1",
               TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1",
               TOKENIZERS_PARALLELISM="false")
    # Explicit Python argv uses the existing standalone runtime, not a restored venv.
    py = [str(PYTHON), "-S", "-B"]

    def run(name, argv, *, cwd=ROOT, timeout=1800):
        argv = list(map(str, argv))
        entry = dict(name=name, argv=argv, cwd=str(cwd), started=time.time(),
                     stdout=str(out / (name + ".stdout.log")),
                     stderr=str(out / (name + ".stderr.log")))
        state["commands"].append(entry)
        state["status"] = "running"
        update(out / "state.json", state)
        print(json.dumps(dict(event="start", name=name)), flush=True)
        proc = None
        try:
            with Path(entry["stdout"]).open("x") as stdout, Path(entry["stderr"]).open("x") as stderr:
                proc = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                        stdout=stdout, stderr=stderr, start_new_session=True)
                entry["pid"] = proc.pid
                update(out / "state.json", state)
                try:
                    entry["exit_code"] = proc.wait(timeout=timeout)
                except BaseException:
                    # SIGINT lets the nested run_series runner execute its
                    # own child cleanup (it gives each benchmark a new session).
                    os.killpg(proc.pid, signal.SIGINT)
                    try:
                        proc.wait(timeout=12)
                    except subprocess.TimeoutExpired:
                        os.killpg(proc.pid, signal.SIGKILL)
                        proc.wait()
                    raise
            if entry["exit_code"] == 3 and name.startswith("smoke-"):
                entry["classification"] = "fixture_insufficient"
                raise FixtureInsufficient(name + " cannot establish frozen fixture coverage; preserve this attempt")
            if entry["exit_code"] != 0:
                raise RuntimeError(name + " failed with exit " + str(entry["exit_code"]))
            return entry
        finally:
            entry["finished"] = time.time()
            update(out / "state.json", state)

    try:
        baseline_source = require_source()
        candidate_dir = args.candidate_build.resolve()
        candidate_receipt, candidate_pin = validate_build(candidate_dir, CANDIDATE)
        source_proof = verify_candidate_source(candidate_receipt)
        candidate_source = Path(candidate_receipt["source"])
        catalogue_path = ROOT / "assets/catalogs/models.json"
        catalogue = json.loads(catalogue_path.read_text())
        asset = next(x for x in catalogue["models"] if x["id"] == "index-translate-9b-q4km")
        if (asset["sha256"] != MODEL_SHA or asset["byteCount"] != MODEL_BYTES or
                MODEL_REVISION not in asset["remoteURL"]):
            raise RuntimeError("The pinned production GGUF identity changed")
        model = args.model.resolve()
        if model.stat().st_size != MODEL_BYTES or sha(model) != MODEL_SHA:
            raise RuntimeError("Existing Index9B GGUF does not match the fixed official Q4_K_M artifact")
        corpus_path = ROOT / "scripts/research/index-quantization/corpus.json"
        corpus = json.loads(corpus_path.read_text())
        case_ids = [x["id"] for x in corpus["cases"]]
        if not case_ids or len(case_ids) != len(set(case_ids)):
            raise RuntimeError("Invalid benchmark corpus")
        pins = dict(model=dict(**artifact(model), repository="IndexTeam/Index-Translate-9B-GGUF",
                               revision=MODEL_REVISION, catalogue_entry=asset),
                    candidate=candidate_pin, candidate_source=source_proof,
                    metrics=artifact(METRICS), corpus=artifact(corpus_path),
                    python=artifact(PYTHON), cmake=artifact(CMAKE),
                    source_artifacts=[artifact(p) for p in
                                      (Path(__file__), RESEARCH / "llama_build_candidate.py",
                                       RESEARCH / "llama_state_smoke.py", RESEARCH / "bench.py",
                                       RESEARCH / "run_series.py", RESEARCH / "analyze_series.py")],
                    host=dict(cpu=brand, memory_bytes=int(subprocess.check_output(
                        ["sysctl", "-n", "hw.memsize"], text=True)), macos=platform.mac_ver()[0]),
                    measurement="Fresh process per library/block; hashing warms storage cache, not a cold-disk measurement")
        write_new(out / "input-pins.json", pins)
        write_new(out / "predeclared-plan.json", dict(
            experiment="E07 llama.cpp 0.6.0 d812 to 1.1.0 171527, same Index9B GGUF",
            profile=dict(platform="Mac Metal, iOS-like MTP2", threads=4, gpu_layers=99,
                         flash_attention=True, context=2048, batch=512, ubatch=128,
                         sampler="existing native greedy", target_n_rs_seq=2, draft_n_rs_seq=0),
            sources=dict(baseline=BASELINE, candidate=CANDIDATE),
            functional_order=[v+"-"+k for v in ("baseline", "candidate") for k in KINDS],
            functional_cases=CASES, functional_corpus="new synthetic cases, kept separate from known timing corpus",
            functional_required=["successful full responses", "pre/prefill/after-partial cancellation",
                                 "empty cancelled raw output", "reuse after cancellation and limits",
                                 "long prefill", "natural 2048-token context budget (mandatory integration coverage)", "unload/reload",
                                 "ordinary MTP2 equals the same runtime trace output",
                                 "natural full/partial accept and rejection", "actual candidate replay allocation"],
            diagnostic_output_budget_guard=dict(tokens=GUARD_BUDGET, scope="Guard branch only; not actual 2048-token context exhaustion"),
            natural_context_required_profiles=[v+"-"+k for v in ("baseline", "candidate") for k in ("nomtp-trace", "mtp-trace")],
            missing_natural_context_policy="Preserve timing with a coverage limitation; block integration eligibility",
            baseline_static_reuse_diagnostic_only=bool(args.reuse_static),
            target_only_parity="Differences require independent semantic/correctness review; never automatically accepted.",
            upstream_cases=UPSTREAM_CASES,
            upstream_scope="Exact restored logits, rollback bounds and multi-sequence replay; includes dirty fill patterns. Test-specific n_rs_seq8/context overrides are complementary to product MTP2.",
            timings="Known corpus; seven blocks B1/C1,C2/B2,B3/C3,B1-end, one warmup per language direction",
            drift_max_absolute_percent=5, speed_target_percent=10, memory_target_percent=15,
            quality_policy="Every changed output and any repeated same-variant output drift needs independent review.",
            memory_scope="Sampled harness process memory and upstream allocation logs; not whole-app acceptance.",
            attribution="Whole llama runtime version, not isolated GDN causality; no comparison against Mac MLX.",
            ios_generic_compile_requested=args.ios_compile,
            device_limits=["Physical iPhone not covered", "Android MTP1/Vulkan/Mali not executed",
                           "No signing, App Store, install or production integration"]))
        # Extend only isolated wrapper copies when the retained candidate predates
        # phase/guard diagnostics. Existing binaries and receipts are never overwritten.
        if candidate_receipt.get("trace_protocol") != TRACE_PROTOCOL:
            seed_dir = candidate_dir
            candidate_dir = out / "candidate-wrapper-refresh"
            run("candidate-wrapper-refresh",
                [*py, RESEARCH / "llama_build_candidate.py", "--source", candidate_source,
                 "--revision", CANDIDATE, "--archive-receipt", PREP / "archive-manifest.json",
                 "--reuse-static", build_tree(candidate_receipt), "--out", candidate_dir,
                 "--cmake", CMAKE], timeout=900)
            candidate_receipt, candidate_pin = validate_build(candidate_dir, CANDIDATE, require_trace=True)
            write_new(out / "candidate-refresh-origin.json",
                      dict(seed_build=str(seed_dir), seed_receipt=pins["candidate"]["receipt"],
                           refreshed_receipt=candidate_pin["receipt"], static_tree_reused=True,
                           retained_seed_artifacts_unchanged=True))
        else:
            candidate_receipt, candidate_pin = validate_build(candidate_dir, CANDIDATE, require_trace=True)
        if args.baseline_build:
            baseline_dir = args.baseline_build.resolve()
        else:
            baseline_dir = out / "baseline-build"
            command = [*py, RESEARCH / "llama_build_candidate.py", "--source", baseline_source,
                       "--revision", BASELINE, "--out", baseline_dir, "--jobs", "4", "--cmake", CMAKE]
            if args.reuse_static:
                command += ["--reuse-static", args.reuse_static.resolve()]
            run("baseline-build", command, timeout=900)
        baseline_receipt, baseline_pin = validate_build(baseline_dir, BASELINE, require_trace=True)
        chains = dict(baseline=build_toolchain(baseline_receipt), candidate=build_toolchain(candidate_receipt))
        comparable_fields = ("sdk", "architecture", "deployment", "compiler", "configuration")
        toolchain_matched = all(chains["baseline"][k] == chains["candidate"][k] for k in comparable_fields)
        write_new(out / "runtime-pins.json", dict(baseline=baseline_pin, candidate=candidate_pin,
                                                toolchains=chains, toolchain_matched=toolchain_matched))
        if not toolchain_matched and not args.reuse_static:
            raise RuntimeError("Fresh/reused baseline and candidate toolchain settings do not match")
        libraries = {v:{k:directory / ("libTranslationRuntime-" + k + ".dylib") for k in KINDS}
                     for v,directory in (("baseline",baseline_dir),("candidate",candidate_dir))}
        smoke = {}
        coverage = {}
        lifecycle_coverage = {}
        natural_context = {}
        trace_parity = []
        for variant in ("baseline", "candidate"):
            for kind in KINDS:
                label = variant + "-" + kind
                result = out / ("smoke-" + label + ".jsonl")
                suite = "full" if kind.endswith("-trace") else "basic"
                command = [*py, RESEARCH / "llama_state_smoke.py",
                           "--library", libraries[variant][kind], "--model", model,
                           "--metrics", METRICS, "--output", result, "--label", "e07-"+label,
                           "--suite", suite, "--request-timeout", "180"]
                if suite == "full":
                    command.append("--context-exhaustion")
                entry = run("smoke-" + label, command, timeout=1800)
                rows, cases = read_smoke(result, MODEL_SHA, suite, sha(libraries[variant][kind]))
                smoke[label] = cases
                lifecycle_coverage[label] = rows[-1]["coverage"]
                if suite == "full":
                    natural_context[label] = natural_context_coverage(rows)
                if kind.startswith("mtp"):
                    text = Path(entry["stderr"]).read_text()
                    if "Kat Index: MTP enabled, 2 draft tokens" not in text:
                        raise RuntimeError("MTP2 silently fell back in " + label)
                if kind == "mtp-trace":
                    coverage[variant] = trace_coverage(Path(entry["stderr"]), variant == "candidate")
                    write_new(out / ("coverage-"+variant+".json"), coverage[variant])
                    if not coverage[variant]["passed"]:
                        raise RuntimeError("Natural MTP/replay path coverage incomplete: " + variant)
            for profile in ("nomtp", "mtp"):
                trace_cases = smoke[variant+"-"+profile+"-trace"]
                plain_cases = smoke[variant+"-"+profile]
                trace_delta = differences(trace_cases, plain_cases, variant+" "+profile+" trace parity")
                parity = dict(runtime=variant, profile=profile, cases=len(CASES), passed=not trace_delta,
                              comparisons=[dict(id=item["id"],
                                  ordinary_sha256=plain_cases[item["id"]]["output_sha256"],
                                  trace_sha256=trace_cases[item["id"]]["output_sha256"],
                                  equal=plain_cases[item["id"]]["output"] == trace_cases[item["id"]]["output"])
                                  for item in CASES])
                trace_parity.append(parity)
                write_new(out / ("trace-parity-"+variant+"-"+profile+".json"), parity)
                if trace_delta:
                    write_new(out / ("trace-output-differences-"+variant+"-"+profile+".json"), trace_delta)
                    raise RuntimeError("Diagnostic trace and ordinary outputs differ; investigate before timing")
        write_new(out / "lifecycle-coverage.json", lifecycle_coverage)
        expected_context_profiles = {v+"-"+k for v in ("baseline", "candidate") for k in ("nomtp-trace", "mtp-trace")}
        context_covered = (set(natural_context) == expected_context_profiles
                           and all(row["covered"] for row in natural_context.values()))
        write_new(out / "natural-context-coverage.json", dict(profiles=natural_context,
                  all_required_profiles_covered=context_covered, integration_blocked=not context_covered,
                  diagnostic_guard_tokens=GUARD_BUDGET, diagnostic_guard_is_context_exhaustion=False))
        functional_changes = []
        for variant in ("baseline", "candidate"):
            functional_changes += differences(smoke[variant+"-nomtp"], smoke[variant+"-mtp"],
                                              variant+" target-only versus MTP2")
        for profile in ("nomtp", "mtp"):
            functional_changes += differences(smoke["baseline-"+profile], smoke["candidate-"+profile],
                                              "runtime "+profile+" change")
        write_new(out / "functional-output-review.json", dict(
            requires_review=bool(functional_changes), changed=functional_changes,
            note="Target-only differences can be numerical or semantic; this file is not automatic correctness acceptance."))

        upstream_binary = Path(candidate_receipt["upstream_state_test"])
        upstream_pin = artifact(upstream_binary)
        if upstream_pin != candidate_receipt["upstream_state_test_artifact"]:
            raise RuntimeError("Upstream executable changed before its first execution")
        write_new(out / "upstream-input-pin.json", upstream_pin)
        upstream_work = out / "upstream-work"
        upstream_work.mkdir()
        entry = run("upstream-recurrent-state",
                    [upstream_binary, "-m", model, "-ngl", "99", "-t", "4", "-tb", "4",
                     "-fa", "on", "-c", "2048", "-b", "512", "-ub", "128",
                     "--test", "|".join(UPSTREAM_CASES), "--logs", out / "upstream-logs"],
                    cwd=upstream_work, timeout=1800)
        if artifact(upstream_binary) != upstream_pin:
            raise RuntimeError("Upstream executable changed during execution")
        upstream_text = ANSI.sub("", Path(entry["stderr"]).read_text())
        totals = {k:int(v) for k,v in re.findall(r"^(cases|passed|skipped|failed)\s*:\s*(\d+)\s*$",
                                                upstream_text, re.M)}
        verdicts = {k:v for k,v in re.findall(r"^(rollback|rollback_bound|replay)\s+(OK|SKIP|FAIL)\b",
                                              upstream_text, re.M)}
        upstream_pass = totals == dict(cases=3, passed=3, skipped=0, failed=0) and all(
            verdicts.get(name) == "OK" for name in UPSTREAM_CASES)
        write_new(out / "upstream-state-verdict.json",
                  dict(passed=upstream_pass, totals=totals, verdicts=verdicts,
                       executable=artifact(upstream_binary), source_revision=CANDIDATE,
                       banner_commit=chains["candidate"]["banner_commit"],
                       banner_not_source_identity=True,
                       stdout=artifact(Path(entry["stdout"])), stderr=artifact(Path(entry["stderr"]))))
        if not upstream_pass:
            raise RuntimeError("Upstream recurrent tests failed or skipped; zero exit status alone is insufficient")

        runs = []
        sequence = [("baseline",1),("candidate",1),("candidate",2),("baseline",2),
                    ("baseline",3),("candidate",3),("baseline",0)]
        for position,(variant,pair) in enumerate(sequence,1):
            rid = "e07-%02d-" % position + variant
            result = out / (rid + ".jsonl")
            argv = [*py, str(RESEARCH / "bench.py"), "--engine", "gguf", "--prompt-profile", "index",
                    "--label", rid, "--output", str(result), "--model", str(model),
                    "--library", str(libraries[variant]["mtp"]), "--metrics", str(METRICS),
                    "--corpus", str(corpus_path), "--repeats", "1",
                    "--order-seed", str(8700+(pair or 1)), "--manifest", str(out / "input-pins.json")]
            runs.append(dict(id=rid, variant="llama-"+("0.6.0" if variant=="baseline" else "1.1.0")+"-mtp2",
                             argv=argv, result=str(result), expected_ids=case_ids, expected_passes=1,
                             time_key="total_seconds", timeout_seconds=1800))
        schedule = out / "timing-schedule.json"
        write_new(schedule, dict(cwd=str(ROOT), environment={k:env[k] for k in
            ("DEVELOPER_DIR","PYTHONHOME","PYTHONPATH","PYTHONNOUSERSITE","PYTHONDONTWRITEBYTECODE",
             "HF_HUB_OFFLINE","TRANSFORMERS_OFFLINE","HF_HUB_DISABLE_TELEMETRY","TOKENIZERS_PARALLELISM")}, runs=runs))
        run("timing-series", [*py, RESEARCH / "run_series.py", "--config", schedule,
                              "--output-dir", out / "timing-receipts"], timeout=14400)
        analysis = [*py, RESEARCH / "analyze_series.py", "--config", schedule,
                    "--receipts", out / "timing-receipts/state.json", "--output", out / "timing-summary.json",
                    "--drift", runs[0]["id"]+":"+runs[-1]["id"]]
        for a,b in ((0,1),(3,2),(4,5)):
            analysis += ["--pair", runs[a]["id"]+":"+runs[b]["id"]]
        run("timing-analysis", analysis, timeout=180)
        summary = json.loads((out / "timing-summary.json").read_text())
        drift = summary["drift"]["ordinary_full"]["delta_percent"]
        paired = [x["ordinary_full"]["delta_percent"] for x in summary["pairs"]]
        measured = {}
        for row in runs:
            measured[row["id"]] = {x["id"]:x for x in
                (json.loads(line) for line in Path(row["result"]).read_text().splitlines())
                if x.get("type") == "result" and not x["warmup"]}
        quality_changes = []
        inputs = {x["id"]:x for x in corpus["cases"]}
        for case in case_ids:
            old_outputs = sorted({measured[r["id"]][case]["output"] for r in runs if "baseline" in r["id"]})
            new_outputs = sorted({measured[r["id"]][case]["output"] for r in runs if "candidate" in r["id"]})
            if old_outputs != new_outputs or len(old_outputs) != 1 or len(new_outputs) != 1:
                quality_changes.append(dict(**inputs[case], baseline_outputs=old_outputs, candidate_outputs=new_outputs))
        write_new(out / "timed-output-review.json", dict(
            corpus="known corpus; separate from new functional cases",
            changed=quality_changes, requires_review=bool(quality_changes),
            note="Full raw outputs preserved. Repeats are not independent translation-quality examples."))
        timing_valid = abs(drift) <= 5 and toolchain_matched and not args.reuse_static
        decision = dict(
            status="screen_completed_pending_device_and_quality_acceptance" if context_covered else "screen_completed_context_coverage_incomplete",
            functional_lifecycle="passed" if context_covered else "incomplete_natural_context_coverage",
            natural_context_coverage=natural_context, required_runtime_coverage_passed=context_covered,
            integration_blocked_by_coverage=not context_covered,
            diagnostic_guard_tokens=GUARD_BUDGET, diagnostic_guard_is_context_exhaustion=False,
            baseline_static_reuse_diagnostic_only=bool(args.reuse_static),
            timing_coverage_limitation=None if context_covered else "Ordinary-case timings only; required natural 2048-token boundary is unproven",
            static_reuse_limitation="Source/SDK provenance not established for arbitrary reused baseline archives; diagnostic-only" if args.reuse_static else None,
            upstream_recurrent_state="passed",
            trace_coverage=coverage, toolchain_matched=toolchain_matched,
            control_drift_percent=drift, paired_delta_percent_descriptive=paired,
            timing_comparison_valid=timing_valid, exact_speedup_claim_permitted=timing_valid,
            speed_gate_all_three_pairs=timing_valid and all(value <= -10 for value in paired),
            independent_quality_review_required=bool(functional_changes or quality_changes),
            whole_application_memory_acceptance=False, physical_iphone_acceptance=False,
            android_mtp1_vulkan_acceptance=False, production_integration=False,
            interpretation="Mac harness evidence only. A 15% process-memory change does not establish a 15% whole-app peak change.")
        if not timing_valid:
            decision["status"] = ("timing_inconclusive_preserve_all_results" if context_covered
                                  else "timing_inconclusive_and_context_coverage_incomplete")
        write_new(out / "screen-decision.json", decision)

        if args.ios_compile:
            ios = out / "ios-generic"
            ios.mkdir()
            sdk = subprocess.check_output(["xcrun","--sdk","iphoneos","--show-sdk-path"], env=env, text=True).strip()
            ios_build = ios / "llama-cmake"
            run("ios-configure", [CMAKE, "-S", candidate_source, "-B", ios_build, "-G", "Unix Makefiles",
                "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_SYSTEM_NAME=iOS", "-DCMAKE_OSX_DEPLOYMENT_TARGET=18.0",
                "-DCMAKE_OSX_SYSROOT="+sdk, "-DCMAKE_OSX_ARCHITECTURES=arm64",
                "-DBUILD_SHARED_LIBS=OFF", "-DLLAMA_BUILD_TESTS=OFF", "-DLLAMA_BUILD_EXAMPLES=OFF",
                "-DLLAMA_BUILD_TOOLS=OFF", "-DLLAMA_BUILD_APP=OFF", "-DLLAMA_BUILD_COMMON=ON",
                "-DLLAMA_BUILD_SERVER=OFF", "-DLLAMA_BUILD_MTMD=OFF", "-DLLAMA_CURL=OFF", "-DLLAMA_OPENSSL=OFF",
                "-DGGML_METAL=ON", "-DGGML_METAL_EMBED_LIBRARY=ON", "-DGGML_BLAS=ON",
                "-DGGML_OPENMP=OFF", "-DGGML_NATIVE=OFF", "-DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO"])
            run("ios-build", [CMAKE, "--build", ios_build, "--target", "llama-common", "--parallel", "4"], timeout=900)
            libs = sorted((ios_build / "src").rglob("*.a")) + sorted((ios_build / "ggml/src").rglob("*.a"))
            libs += [ios_build / "common/libllama-common.a", ios_build / "common/libllama-common-base.a",
                     ios_build / "vendor/cpp-httplib/libcpp-httplib.a"]
            extra = ios_build / "vendor/hash/libvendor-hash.a"
            if extra.exists():
                libs.append(extra)
            library = ios / "libTranslationRuntime-mtp2-ios.dylib"
            native_copy = candidate_dir / "native"
            run("ios-link", ["xcrun","--sdk","iphoneos","clang++","-target","arm64-apple-ios18.0",
                "-isysroot",sdk,"-std=c++17","-O2","-dynamiclib",native_copy/"TranslationRuntime.cpp",
                native_copy/"IndexMTP.cpp","-DKAT_IOS_MTP=1","-I"+str(candidate_source/"common"),
                "-I"+str(candidate_source/"vendor"),"-I"+str(candidate_source/"include"),
                "-I"+str(candidate_source/"ggml/include"),"-Wl,-all_load",*libs,
                "-framework","Foundation","-framework","Metal","-framework","MetalKit","-framework","Accelerate",
                "-Wl,-exported_symbols_list,"+str(native_copy/"exports.txt"),
                "-install_name","@rpath/libTranslationRuntime-mtp2-ios.dylib","-o",library])
            entry = run("ios-platform-inspect", ["xcrun","vtool","-show-build",library], timeout=30)
            platform_text = Path(entry["stdout"]).read_text()
            if not re.search(r"\bplatform\s+IOS\b", platform_text):
                raise RuntimeError("Generic iOS binary platform is not proven by LC_BUILD_VERSION")
            write_new(ios / "receipt.json", dict(
                status="generic_ios_compile_and_link_passed", source_revision=CANDIDATE,
                artifact=artifact(library), static_archives=[artifact(p) for p in libs],
                platform_inspection=platform_text, signing_identity_used=False,
                xcode_project_changed=False, installed=False, physical_device_run=False,
                scope="Standalone C ABI compile/link for iOS arm64; no Swift/app/package/device acceptance"))
        require_source()
        validate_build(candidate_dir, CANDIDATE, require_trace=True)
        validate_build(baseline_dir, BASELINE, require_trace=True)
        state["status"] = "completed"
    except FixtureInsufficient as error:
        state.update(status="blocked_fixture_insufficient", error_type=type(error).__name__, error=str(error),
                     interpretation="The frozen fixture did not establish coverage; this is not evidence of a candidate runtime defect.")
        raise
    except BaseException as error:
        state.update(status="failed", error_type=type(error).__name__, error=str(error))
        raise
    finally:
        state["finished"] = time.time()
        update(out / "state.json", state)


if __name__ == "__main__":
    main()
