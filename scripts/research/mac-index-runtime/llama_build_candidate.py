#!/usr/bin/env python3
"""Build isolated llama runtime controls; never modify vendor or production artifacts.

The source is a previously downloaded exact revision. An archive receipt or Git
HEAD must prove that revision. This command does not download, run inference,
sign, install, or publish anything. Root scheduling owns heavy CPU/GPU work.
"""
import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
BASELINE = "d81235049384534c167caea52b85a694f6103d14"
CANDIDATE = "171527522610996f5f0acf12334e185156ca8f44"


def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def exact_replace(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError("Instrumentation source changed: " + old)
    return text.replace(old, new)



TRACE_PROTOCOL = 2
TRACE_EXPORTS = (
    "ot_mt_trace_version", "ot_mt_trace_configure", "ot_mt_trace_prefill_batches",
    "ot_mt_trace_prefill_cancelled", "ot_mt_trace_cancel_seconds",
    "ot_mt_trace_effective_budget", "ot_mt_trace_budget_hits",
)


def prepare_trace_sources(bodies):
    """Pure source transformation; only isolated diagnostic wrappers get hooks."""
    result = dict(bodies)
    helper = """
namespace {
struct KatE07Trace {
    int cancel_after_batch = 0, budget_limit = 0;
    int prefill_batches = 0, prefill_cancelled = 0, effective_budget = 0, budget_hits = 0;
    double cancel_seconds = -1;
    std::chrono::steady_clock::time_point started;
};
thread_local KatE07Trace kat_e07_trace;
}
void kat_e07_trace_begin() {
    kat_e07_trace.prefill_batches = 0;
    kat_e07_trace.prefill_cancelled = 0;
    kat_e07_trace.effective_budget = 0;
    kat_e07_trace.budget_hits = 0;
    kat_e07_trace.cancel_seconds = -1;
    kat_e07_trace.started = std::chrono::steady_clock::now();
}
void kat_e07_trace_prefill_batch(void *flag) {
    ++kat_e07_trace.prefill_batches;
    if (kat_e07_trace.cancel_after_batch > 0 &&
        kat_e07_trace.prefill_batches == kat_e07_trace.cancel_after_batch) {
        static_cast<std::atomic_bool *>(flag)->store(true, std::memory_order_relaxed);
        ++kat_e07_trace.prefill_cancelled;
        kat_e07_trace.cancel_seconds = std::chrono::duration<double>(
            std::chrono::steady_clock::now() - kat_e07_trace.started).count();
    }
}
size_t kat_e07_trace_budget(size_t real_budget) {
    const size_t effective = kat_e07_trace.budget_limit > 0
        ? std::min(real_budget, static_cast<size_t>(kat_e07_trace.budget_limit)) : real_budget;
    kat_e07_trace.effective_budget = static_cast<int>(effective);
    return effective;
}
void kat_e07_trace_budget_hit() { ++kat_e07_trace.budget_hits; }
extern "C" {
int ot_mt_trace_version() { return 2; }
void ot_mt_trace_configure(int cancel_after_batch, int budget_limit) {
    kat_e07_trace.cancel_after_batch = cancel_after_batch;
    kat_e07_trace.budget_limit = budget_limit;
}
int ot_mt_trace_prefill_batches() { return kat_e07_trace.prefill_batches; }
int ot_mt_trace_prefill_cancelled() { return kat_e07_trace.prefill_cancelled; }
double ot_mt_trace_cancel_seconds() { return kat_e07_trace.cancel_seconds; }
int ot_mt_trace_effective_budget() { return kat_e07_trace.effective_budget; }
int ot_mt_trace_budget_hits() { return kat_e07_trace.budget_hits; }
}
"""
    code = exact_replace(result["TranslationRuntime.cpp"], "#include <cmath>", "#include <cmath>\n" + helper)
    code = exact_replace(code, "if (level == GGML_LOG_LEVEL_ERROR) std::fputs(message, stderr);",
                         "if (level >= GGML_LOG_LEVEL_INFO) std::fputs(message, stderr);")
    code = exact_replace(code, "    out[0] = 0; *first = -1;",
                         "    kat_e07_trace_begin();\n    out[0] = 0; *first = -1;")
    code = exact_replace(code, "const size_t output_budget = context_capacity - tokens.size();",
                         "const size_t output_budget = kat_e07_trace_budget(context_capacity - tokens.size());")
    code = exact_replace(code,
        "            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;\n"
        "        }\n        llama_sampler *sampler",
        "            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;\n"
        "            kat_e07_trace_prefill_batch(flag);\n"
        "        }\n        llama_sampler *sampler")
    code = exact_replace(code, "if (i == output_budget) return 1;",
                         "if (i == output_budget) { kat_e07_trace_budget_hit(); return 1; }")
    result["TranslationRuntime.cpp"] = code
    code = exact_replace(result["IndexMTP.cpp"], "#include <cstring>",
        "#include <cstring>\n#include <cstdio>\n"
        "extern void kat_e07_trace_prefill_batch(void *);\n"
        "extern size_t kat_e07_trace_budget(size_t);\n"
        "extern void kat_e07_trace_budget_hit();")
    code = exact_replace(code, "const int budget = context - static_cast<int>(input.size());",
        "const int budget = static_cast<int>(kat_e07_trace_budget(context - input.size()));")
    code = exact_replace(code,
        "            if (!common_speculative_process(spec.get(), batch)) return cancelled(flag) ? 2 : -1;\n"
        "        }\n        llama_token last",
        "            if (!common_speculative_process(spec.get(), batch)) return cancelled(flag) ? 2 : -1;\n"
        "            kat_e07_trace_prefill_batch(flag);\n"
        "        }\n        llama_token last")
    code = exact_replace(code, "if (emitted == budget) return 1;",
                         "if (emitted == budget) { kat_e07_trace_budget_hit(); return 1; }")
    code = exact_replace(code, "common_speculative_accept(spec.get(), 0, verified.size() - 1);",
        'common_speculative_accept(spec.get(), 0, verified.size() - 1);\n'
        '            std::fprintf(stderr, "KAT_E07_VERIFY drafted=%zu accepted=%zu\\n", '
        'draft.size(), verified.size() - 1);')
    result["IndexMTP.cpp"] = code
    result["exports.txt"] += "\n" + "\n".join("_" + name for name in TRACE_EXPORTS) + "\n"
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--revision", choices=(BASELINE, CANDIDATE), required=True)
    parser.add_argument("--archive-receipt", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--reuse-static", type=Path,
                        help="Reuse a previously built tree; does not compile it")
    parser.add_argument("--cmake", type=Path, help="Existing CMake executable; no installation occurs")
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()
    source = args.source.resolve()
    out = args.out.resolve()
    if not out.is_relative_to((ROOT / ".build").resolve()):
        parser.error("--out must be a new directory within this project's .build")
    if out.exists():
        parser.error("--out already exists; preserve the attempt and choose a new directory")
    if not 1 <= args.jobs <= 10:
        parser.error("--jobs must be 1..10")
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("This experiment is restricted to arm64 macOS")
    brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    if brand != "Apple M1 Max":
        parser.error("This experiment is restricted to the owner's M1 Max")
    if (source / ".git").exists():
        revision = subprocess.check_output(["git", "-C", str(source), "rev-parse", "HEAD"], text=True).strip()
        dirty = subprocess.check_output(["git", "-C", str(source), "status", "--porcelain"], text=True)
        if revision != args.revision or dirty:
            parser.error("Source revision is wrong or source has unreviewed changes")
        source_proof = {"git_revision": revision}
    else:
        if not args.archive_receipt:
            parser.error("Non-Git source requires --archive-receipt")
        receipt = json.loads(args.archive_receipt.read_text())
        recorded_source = Path(receipt["source"])
        if not recorded_source.is_absolute():
            recorded_source = ROOT / recorded_source
        if receipt["revision"] != args.revision or recorded_source.resolve() != source:
            parser.error("Archive receipt does not identify this source/revision")
        archive = args.archive_receipt.parent / "llama-v1.1.0.tar.gz"
        if not archive.is_file() or sha(archive) != receipt["archive_sha256"]:
            parser.error("Source archive differs from the recorded download")
        # Compare extracted files against the archive before trusting the build.
        import tarfile
        checked = 0
        with tarfile.open(archive) as tar:
            prefix = source.name + "/"
            for member in tar:
                if not member.isfile():
                    continue
                if not member.name.startswith(prefix):
                    parser.error("Archive source root differs")
                path = source / member.name[len(prefix):]
                if not path.is_file():
                    parser.error("Extracted source file missing: " + str(path))
                expected = hashlib.sha256(tar.extractfile(member).read()).hexdigest()
                if sha(path) != expected:
                    parser.error("Extracted source file changed: " + str(path))
                checked += 1
        source_proof = {"receipt": receipt, "source_files_verified": checked}
    out.mkdir(parents=True)
    env = os.environ.copy()
    developer = Path("/Applications/Xcode.app/Contents/Developer")
    if developer.exists():
        env["DEVELOPER_DIR"] = str(developer)
    receipt = {
        "started": time.time(), "source": str(source), "revision": args.revision,
        "source_proof": source_proof, "host_cpu": brand,
        "os": platform.mac_ver()[0], "machine": platform.machine(),
        "status": "in_progress", "commands": [], "inputs": {},
        "scope": "Mac Metal harness, iOS-like MTP2; no physical iPhone claim",
    }

    def save():
        (out / "build-receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")

    def run(argv, label):
        stamp = time.time()
        path = out / (label + ".log")
        print(label + ": " + " ".join(map(str, argv)), flush=True)
        with path.open("x") as stream:
            result = subprocess.run(list(map(str, argv)), cwd=ROOT, env=env,
                                    stdout=stream, stderr=subprocess.STDOUT)
        receipt["commands"].append({"argv": list(map(str, argv)), "log": str(path),
                                    "started": stamp, "seconds": time.time() - stamp,
                                    "returncode": result.returncode})
        save()
        if result.returncode:
            raise RuntimeError(label + " failed, see " + str(path))

    try:
        sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"],
                                      env=env, text=True).strip()
        has_context_test = (source / "tests/test-llama-context.cpp").is_file()
        build = args.reuse_static.resolve() if args.reuse_static else out / "llama-cmake"
        if args.reuse_static:
            if not build.is_relative_to((ROOT / ".build").resolve()) or not build.is_dir():
                parser.error("--reuse-static must exist inside this project's .build")
        else:
            cmake = str(args.cmake.resolve()) if args.cmake else shutil.which("cmake")
            if not cmake or not Path(cmake).is_file() or not os.access(cmake, os.X_OK):
                raise RuntimeError("CMake is unavailable; pass --cmake with an existing executable")
            receipt["cmake"] = {"path": cmake, "sha256": sha(cmake)}
            run([cmake, "-S", source, "-B", build, "-G", "Unix Makefiles",
                 "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0",
                 "-DCMAKE_OSX_SYSROOT=" + sdk, "-DCMAKE_OSX_ARCHITECTURES=arm64",
                 "-DBUILD_SHARED_LIBS=OFF", "-DLLAMA_BUILD_TESTS=" + ("ON" if has_context_test else "OFF"),
                 "-DLLAMA_BUILD_EXAMPLES=OFF", "-DLLAMA_BUILD_TOOLS=OFF",
                 "-DLLAMA_BUILD_APP=OFF", "-DLLAMA_BUILD_COMMON=ON",
                 "-DLLAMA_BUILD_SERVER=OFF", "-DLLAMA_BUILD_MTMD=OFF",
                 "-DLLAMA_CURL=OFF", "-DLLAMA_OPENSSL=OFF",
                 "-DGGML_METAL=ON", "-DGGML_METAL_EMBED_LIBRARY=ON",
                 "-DGGML_BLAS=ON", "-DGGML_OPENMP=OFF", "-DGGML_NATIVE=OFF"],
                "configure")
            targets = ["llama-common"] + (["test-llama-context"] if has_context_test else [])
            run([cmake, "--build", build, "--config", "Release", "--target",
                 *targets, "--parallel", args.jobs], "compile")
        libs = sorted((build / "src").rglob("*.a")) + sorted((build / "ggml/src").rglob("*.a"))
        libs += [build / "common/libllama-common.a",
                 build / "common/libllama-common-base.a",
                 build / "vendor/cpp-httplib/libcpp-httplib.a"]
        optional = build / "vendor/hash/libvendor-hash.a"
        if optional.exists():
            libs.append(optional)
        if not libs or any(not p.is_file() for p in libs):
            raise RuntimeError("Expected static libraries are missing")
        receipt["static_libraries"] = {str(p): {"sha256": sha(p), "bytes": p.stat().st_size} for p in libs}
        native = ROOT / "shared/native/TranslationRuntime"
        files = ["TranslationRuntime.cpp", "TranslationRuntime.h", "IndexMTP.cpp", "IndexMTP.h", "exports.txt"]
        receipt["inputs"] = {f: {"sha256": sha(native / f), "bytes": (native / f).stat().st_size} for f in files}
        copied = out / "native"
        copied.mkdir()
        for f in files:
            shutil.copyfile(native / f, copied / f)
        trace = out / "trace"
        trace.mkdir()
        generated = prepare_trace_sources({f:(native / f).read_text() for f in files})
        for f, body in generated.items():
            (trace / f).write_text(body)
        receipt["trace_protocol"] = TRACE_PROTOCOL
        receipt["trace_generated_inputs"] = {
            f: {"sha256": sha(trace / f), "bytes": (trace / f).stat().st_size} for f in files
        }
        for label, src, mtp in [("nomtp", copied, False), ("mtp", copied, True),
                                ("nomtp-trace", trace, False), ("mtp-trace", trace, True)]:
            output = out / ("libTranslationRuntime-" + label + ".dylib")
            argv = ["xcrun", "clang++", "-target", "arm64-apple-macos14.0", "-isysroot", sdk,
                    "-std=c++17", "-O2", "-dynamiclib", src / "TranslationRuntime.cpp"]
            if mtp:
                argv += [src / "IndexMTP.cpp", "-DKAT_IOS_MTP=1", "-I" + str(source / "common"),
                         "-I" + str(source / "vendor")]
            argv += ["-I" + str(source / "include"), "-I" + str(source / "ggml/include"),
                     "-Wl,-all_load", *libs, "-framework", "Foundation", "-framework", "Metal",
                     "-framework", "MetalKit", "-framework", "Accelerate",
                     "-Wl,-exported_symbols_list," + str(src / "exports.txt"),
                     "-install_name", "@rpath/" + output.name, "-o", output]
            run(argv, "link-" + label)
        receipt["artifacts"] = {p.name: {"sha256": sha(p), "bytes": p.stat().st_size} for p in out.glob("*.dylib")}
        test = build / "bin/test-llama-context"
        receipt["upstream_state_test"] = str(test) if test.exists() else None
        receipt["upstream_state_test_artifact"] = (
            {"path": str(test), "sha256": sha(test), "bytes": test.stat().st_size} if test.exists() else None
        )
        receipt["builder_sha256"] = sha(__file__)
        receipt["status"] = "built_not_run"
    except BaseException as error:
        receipt.update(status="failed", error_type=type(error).__name__, error=str(error))
        raise
    finally:
        receipt["finished"] = time.time()
        save()


if __name__ == "__main__":
    main()
