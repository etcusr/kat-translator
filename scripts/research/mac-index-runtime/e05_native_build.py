#!/usr/bin/env python3
"""Build the E05 production bridge and separate decode diagnostic using frozen CT2 4.6 archives."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import subprocess
import time

ROOT = Path(__file__).resolve().parents[3]
BASE = ROOT / ".build/translation-continuation-2026-12-01"
SOURCE = ROOT / "shared/native/OpusRuntime"


def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir", type=Path, default=BASE / "e04a-cpu/build-4.6.0")
    parser.add_argument("--output-dir", type=Path, default=BASE / "e05-native-production")
    args = parser.parse_args()
    build = args.build_dir.resolve()
    out = args.output_dir.resolve()
    if platform.system() != "Darwin" or subprocess.check_output(
        ["sysctl", "-n", "machdep.cpu.brand_string"], text=True
    ).strip() != "Apple M1 Max":
        raise RuntimeError("Only the designated M1 Max may build this experiment")
    if not out.is_relative_to(ROOT / ".build"):
        raise ValueError("Isolated .build destination required")
    out.mkdir(parents=True, exist_ok=False)
    baseline = build / "OpusRuntime.framework/Versions/A/OpusRuntime"
    if sha(baseline) != "cab4de08fb50405ee413681acbbc4bf11681ef932912d635371624b12d405c74":
        raise RuntimeError("Pinned E04a baseline changed")
    flags = {}
    for line in (build / "CMakeFiles/OpusRuntime.dir/flags.make").read_text().splitlines():
        match = re.fullmatch(r"(CXX_DEFINES|CXX_INCLUDES|CXX_FLAGS) = (.*)", line)
        if match:
            flags[match.group(1)] = shlex.split(match.group(2))
    if set(flags) != {"CXX_DEFINES", "CXX_INCLUDES", "CXX_FLAGS"}:
        raise RuntimeError("Missing original compiler flags")
    link_template = shlex.split((build / "CMakeFiles/OpusRuntime.dir/link.txt").read_text())
    archives = [build / value for value in link_template if value.endswith(".a")]
    state = {
        "status": "building", "started": time.time(),
        "baseline": {"path": str(baseline), "sha256": sha(baseline)},
        "archives": [{"path": str(p), "sha256": sha(p)} for p in archives],
        "source": [{"path": str(SOURCE / p), "sha256": sha(SOURCE / p)}
                   for p in ("OpusRuntime.cpp", "OpusRuntime.h", "exports.txt", "CMakeLists.txt")],
        "commands": [], "artifacts": {},
        "policy": "Same verified CT2 4.6 and SentencePiece static archives/compiler/SDK as E04a; no production dependency replacement."
    }

    def save():
        (out / "receipt.json").write_text(json.dumps(state, indent=2) + "\n")

    def run(command, log_name):
        entry = {"argv": command, "started": time.time(), "log": log_name}
        state["commands"].append(entry)
        save()
        with (out / log_name).open("x") as log:
            result = subprocess.run(command, cwd=build, stdout=log, stderr=subprocess.STDOUT,
                                    env=dict(os.environ, DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"),
                                    timeout=120)
        entry.update(exit_code=result.returncode, finished=time.time())
        save()
        if result.returncode:
            raise RuntimeError("Native build failed: " + log_name)

    original = (SOURCE / "OpusRuntime.cpp").read_text()
    trace = original.replace("struct Cancelled {};", """struct Cancelled {};
thread_local bool trace_in_decode = false;
thread_local int trace_steps = 0;
thread_local int trace_cancel_after = 0;
struct DecodeTraceScope {
    bool previous;
    DecodeTraceScope() : previous(trace_in_decode) { trace_in_decode = true; }
    ~DecodeTraceScope() { trace_in_decode = previous; }
};""")
    trace = trace.replace("void kat_opus_check_cancel() {", """void kat_opus_check_cancel() {
    if (trace_in_decode) {
        ++trace_steps;
        if (trace_cancel_after > 0 && trace_steps == trace_cancel_after && active_flag) {
            const_cast<std::atomic_bool *>(active_flag)->store(true, std::memory_order_relaxed);
            trace_cancel_after = 0;
        }
    }""")
    for inputs in ("{input}", "inputs"):
        anchor = "const auto results = context.replica->translate(" + inputs + ", {}, options);"
        if trace.count(anchor) != 1:
            raise RuntimeError("Decode instrumentation anchor changed")
        trace = trace.replace(anchor, """const auto results = [&] {
            DecodeTraceScope scope;
            return context.replica->translate(""" + inputs + """, {}, options);
        }();""")
    trace += """
extern "C" {
OT_OPUS_API void ot_opus_trace_arm(int step) { trace_steps = 0; trace_cancel_after = step > 0 ? step : 0; }
OT_OPUS_API int ot_opus_trace_steps() { return trace_steps; }
OT_OPUS_API int ot_opus_trace_inside() { return trace_in_decode ? 1 : 0; }
}
"""
    framework = out / "OpusRuntime.framework"
    shutil.copytree(build / "OpusRuntime.framework", framework, symlinks=True)
    (framework / "Versions/A/Headers").mkdir(parents=True, exist_ok=True)
    if not (framework / "Headers").exists():
        (framework / "Headers").symlink_to("Versions/Current/Headers")
    (framework / "Versions/A/Headers/OpusRuntime.h").write_bytes((SOURCE / "OpusRuntime.h").read_bytes())
    try:
        for label, body in (("production", original), ("trace", trace)):
            stage = out / label
            stage.mkdir()
            cpp = stage / "OpusRuntime.cpp"
            cpp.write_text(body)
            (stage / "OpusRuntime.h").write_bytes((SOURCE / "OpusRuntime.h").read_bytes())
            exports = stage / "exports.txt"
            exports.write_text((SOURCE / "exports.txt").read_text() + (
                "\n_ot_opus_trace_arm\n_ot_opus_trace_steps\n_ot_opus_trace_inside\n" if label == "trace" else ""))
            obj = stage / "OpusRuntime.o"
            artifact = framework / "Versions/A/OpusRuntime" if label == "production" else out / "libOpusBatchTrace.dylib"
            compile_command = [link_template[0], *flags["CXX_DEFINES"], *flags["CXX_INCLUDES"],
                               *flags["CXX_FLAGS"], "-c", str(cpp), "-o", str(obj)]
            link = list(link_template)
            replacements = 0
            for index, value in enumerate(link):
                if value.startswith("-Wl,-exported_symbols_list,"):
                    link[index] = "-Wl,-exported_symbols_list," + str(exports)
                    replacements += 1
                elif value == "CMakeFiles/OpusRuntime.dir/OpusRuntime.cpp.o":
                    link[index] = str(obj)
                    replacements += 1
            if replacements != 2:
                raise RuntimeError("Unexpected original link recipe")
            link[link.index("-o") + 1] = str(artifact)
            if label == "trace":
                link[link.index("-install_name") + 1] = "@rpath/libOpusBatchTrace.dylib"
            run(compile_command, label + "-compile.log")
            run(link, label + "-link.log")
            state["artifacts"][label] = {"path": str(artifact), "bytes": artifact.stat().st_size,
                                           "sha256": sha(artifact), "source_sha256": sha(cpp)}
            save()
        for row in [state["baseline"], *state["archives"], *state["source"]]:
            if sha(row["path"]) != row["sha256"]:
                raise RuntimeError("Input changed during build: " + row["path"])
        state.update(status="completed", baseline_preserved=True)
    except BaseException as error:
        state.update(status="failed", error=str(error), error_type=type(error).__name__)
        raise
    finally:
        state["finished"] = time.time()
        save()
    print(json.dumps({"status": state["status"], "artifacts": state["artifacts"]}))


if __name__ == "__main__":
    main()
