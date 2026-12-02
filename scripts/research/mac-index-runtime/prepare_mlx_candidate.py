#!/usr/bin/env python3
"""Prepare an isolated MLX 0.32.5 candidate; never modifies production runtimes.

The candidate changes the official MLX frontend/backend pair and rebuilds the two
pinned oMLX extensions for nanobind 3.1.0. No model is loaded and no inference runs.
All generated data and downloaded wheels stay under an explicit fresh candidate root.
Preparation requires --baseline-runtime pointing at the immutable 0.32.2 input;
build/smoke reuse that identity from the prepared manifest. Original E01 evidence
is protected. Use --check-baseline-only for a read-only preflight.

Example:
  python3 scripts/research/mac-index-runtime/prepare_mlx_candidate.py \
    --baseline-runtime .build/translation-experiments-2026-12-01/baseline/IndexPython \
    --candidate-root .build/research/mlx-0325-recheck --phase all
  python3 scripts/research/mac-index-runtime/prepare_mlx_candidate.py \
    --candidate-root .build/research/mlx-0325-recheck --phase build
"""
import argparse
import hashlib
import difflib
import email.parser
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import time
import urllib.request
import zipfile

WHEELS = [
    dict(name="mlx", version="0.32.5", filename="mlx-0.32.5-cp311-cp311-macosx_26_0_arm64.whl",
         url="https://files.pythonhosted.org/packages/49/ed/6916adac21dc714e54dc4380d138e78e576353f47f3f28d90a62388a67da/mlx-0.32.5-cp311-cp311-macosx_26_0_arm64.whl",
         sha256="da5d138c6f12a5573a2efb2c50acdecdf3fe4962d8a931de937df4e61b5640a2", bytes=676122, role="runtime"),
    dict(name="mlx-metal", version="0.32.5", filename="mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl",
         url="https://files.pythonhosted.org/packages/e7/a3/d8420d6f61fb704fd14be453eb1993baa01310155783c128739db3d7acd7/mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl",
         sha256="b63657c86bcdce634536717b2415464da7b944ef09134cb96e90b3dc8ad043eb", bytes=80318564, role="runtime"),
    dict(name="nanobind", version="3.1.0", filename="nanobind-3.1.0-py3-none-any.whl",
         url="https://files.pythonhosted.org/packages/36/c1/6fd56f7a02a478d54a1a3e6000eccd34b446b1c45cbf0d002fe5d2937126/nanobind-3.1.0-py3-none-any.whl",
         sha256="96984dbe8154ffb86e653b1b60aaeed6985c710c5e75ad0279eb87943c66292d", bytes=316917, role="build"),
    dict(name="cmake", version="3.31.6", filename="cmake-3.31.6-py3-none-macosx_10_10_universal2.whl",
         url="https://files.pythonhosted.org/packages/7f/09/516b0d709672bc430eb13278f0316acd34869269447744f5d136daeef689/cmake-3.31.6-py3-none-macosx_10_10_universal2.whl",
         sha256="da9d4fd9abd571fd016ddb27da0428b10277010b23bb21e3678f8b9e96e1686e", bytes=47224338, role="build"),
]
KERNELS = ("qwen35_prefill", "decode_fast")

SMOKE = r"""
import ctypes, importlib, importlib.metadata, json, os, sys, traceback
from pathlib import Path
root = Path(sys.argv[1]).resolve()
result = {"python": sys.version, "sys_path": sys.path, "runtime": str(root), "kernels": {}}
try:
    import mlx.core as mx
    result.update(mlx_version=mx.__version__, core_file=mx.__file__,
                  mlx_distribution=importlib.metadata.version("mlx"),
                  metal_distribution=importlib.metadata.version("mlx-metal"))
    assert Path(mx.__file__).resolve().is_relative_to(root)
    for name in ("qwen35_prefill", "decode_fast"):
        fast = importlib.import_module("omlx.custom_kernels." + name + ".fast")
        ext = fast._ext
        row = {"module": fast.__file__, "native": ext is not None,
               "error": str(getattr(fast, "_IMPORT_ERROR", None))}
        result["kernels"][name] = row
        if ext is not None:
            row["extension"] = ext.__file__
            ext.abi_probe(mx.zeros((1,)))
            row["abi_probe"] = "passed"
    lib = ctypes.CDLL(None)
    lib._dyld_image_count.restype = ctypes.c_uint32
    lib._dyld_get_image_name.argtypes = [ctypes.c_uint32]
    lib._dyld_get_image_name.restype = ctypes.c_char_p
    images = [lib._dyld_get_image_name(i).decode() for i in range(lib._dyld_image_count())]
    relevant = [p for p in images if any(x in Path(p).name for x in
                ("libmlx", "libjaccl", "libomlx", "_ext.cpython", "core.cpython"))]
    result["loaded_images"] = relevant
    mlx_images = [p for p in relevant if Path(p).name == "libmlx.dylib"]
    assert mlx_images and all(Path(p).resolve().is_relative_to(root) for p in mlx_images), mlx_images
    assert all(row["native"] for row in result["kernels"].values())
    result["status"] = "passed"
except Exception as exc:
    result.update(status="failed", error=repr(exc), traceback=traceback.format_exc())
print(json.dumps(result, indent=2))
sys.exit(0 if result["status"] == "passed" else 1)
"""

def digest(path):
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()

def inventory(path):
    return {str(p.relative_to(path)): {"bytes": p.stat().st_size, "sha256": digest(p)}
            for p in sorted(path.rglob("*")) if p.is_file()}


def inventory_digest(files):
    encoded = json.dumps(files, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def resolve_repo_path(path, root):
    path = Path(path)
    return (path if path.is_absolute() else root / path).resolve()


def paths_overlap(first, second):
    return first == second or first.is_relative_to(second) or second.is_relative_to(first)


def baseline_identity(baseline, root):
    """Read metadata and pinned bytes only; never import an ML dependency."""
    if not baseline.is_dir():
        raise RuntimeError("Baseline runtime is not a directory: " + str(baseline))
    for path in baseline.rglob("*"):
        if path.is_symlink():
            raise RuntimeError("Baseline runtime contains a symlink: " + str(path))
    identity = {}
    expected_tags = {
        "mlx": "cp311-cp311-macosx_26_0_arm64",
        "mlx-metal": "py3-none-macosx_26_0_arm64",
    }
    for distribution, tag in expected_tags.items():
        normalized = distribution.replace("-", "_")
        matches = list(baseline.glob(normalized + "-*.dist-info"))
        if len(matches) != 1:
            raise RuntimeError("Expected exactly one baseline " + distribution + " distribution")
        metadata = email.parser.Parser().parsestr((matches[0] / "METADATA").read_text())
        name = (metadata.get("Name") or "").replace("-", "_")
        version = metadata.get("Version")
        if name != normalized or version != "0.32.2":
            raise RuntimeError("E01 baseline must use mlx and mlx-metal 0.32.2; found " +
                               distribution + "=" + str(version))
        wheel = email.parser.Parser().parsestr((matches[0] / "WHEEL").read_text())
        tags = wheel.get_all("Tag") or []
        if tags != [tag]:
            raise RuntimeError("E01 baseline wheel platform/tag differs: " + distribution)
        identity[normalized + "_version"] = version
        identity[normalized + "_wheel_tag"] = tag
    marker = b"v21_system_libcpp_abi1"
    forbidden = b"nanobind_system_libcpp_abi1_a1_v22"
    for pattern in ["mlx/core*.so"] + ["omlx/custom_kernels/" + name + "/_ext*.so" for name in KERNELS]:
        matches = list(baseline.glob(pattern))
        if len(matches) != 1:
            raise RuntimeError("Baseline native extension missing or ambiguous: " + pattern)
        data = matches[0].read_bytes()
        if marker not in data or forbidden in data:
            raise RuntimeError("Baseline native ABI is not the frozen 0.32.2 v21 ABI: " + pattern)
    files = inventory(baseline)
    lock = json.loads((root / "Dependencies/index-mlx.lock.json").read_text())
    profile = lock.get("runtime_profiles", {}).get("compatible_base", {})
    pinned = profile.get("frozen_inventory_sha256")
    actual = inventory_digest(files)
    if profile.get("mlx_version") != "0.32.2" or not pinned or actual != pinned:
        raise RuntimeError("Baseline inventory differs from the repository-pinned immutable 0.32.2 input")
    identity.update(nanobind_abi=marker.decode(), inventory_sha256=actual)
    return identity, files


def candidate_preflight(root, candidate_argument, baseline_argument, phase):
    """Fail closed before mkdir, download, copy, cleanup, build, or smoke."""
    root = Path(root).resolve()
    candidate = resolve_repo_path(candidate_argument, root)
    build_root = root / ".build"
    if candidate == build_root or not candidate.is_relative_to(build_root):
        raise RuntimeError("Candidate output must be a dedicated directory below the repository .build")
    protected = [
        root / "Dependencies",
        root / ".build/translation-experiments-2026-12-01/baseline",
        root / ".build/translation-experiments-2026-12-01/candidate",
    ]
    if any(paths_overlap(candidate, path.resolve()) for path in protected):
        raise RuntimeError("Candidate output overlaps production or immutable historical evidence")
    if candidate.exists() and not candidate.is_dir():
        raise RuntimeError("Candidate output is not a directory")
    manifest = None
    if phase in ("all", "prepare"):
        if baseline_argument is None:
            raise RuntimeError("--baseline-runtime is required for a new E01 candidate")
        if candidate.exists() and any(candidate.iterdir()):
            raise RuntimeError("Candidate output is not fresh; existing evidence is never overwritten")
        baseline = resolve_repo_path(baseline_argument, root)
    else:
        manifest_path = candidate / "manifest.json"
        if not manifest_path.is_file():
            raise RuntimeError("build/smoke requires a prepared candidate manifest")
        manifest = json.loads(manifest_path.read_text())
        if not isinstance(manifest, dict) or manifest.get("schema_version") != 2 or not isinstance(manifest.get("baseline"), str):
            raise RuntimeError("Prepared candidate lacks the explicit baseline identity; use a new candidate root")
        baseline = resolve_repo_path(manifest["baseline"], root)
        if baseline_argument is not None and resolve_repo_path(baseline_argument, root) != baseline:
            raise RuntimeError("Explicit baseline does not match the prepared candidate manifest")
        runtime = candidate / "IndexPython"
        if resolve_repo_path(manifest.get("candidate", ""), root) != runtime:
            raise RuntimeError("Prepared candidate runtime path does not match --candidate-root")
        if runtime.is_symlink() or not runtime.is_dir():
            raise RuntimeError("Prepared candidate runtime is missing or is a symlink")
        if any(path.is_symlink() for path in runtime.rglob("*")):
            raise RuntimeError("Prepared candidate runtime contains a symlink")
        for path in candidate.rglob("*"):
            if path.is_symlink() and not path.resolve().is_relative_to(candidate):
                raise RuntimeError("Candidate path escapes its root: " + str(path.relative_to(candidate)))
    if paths_overlap(candidate, baseline):
        raise RuntimeError("Candidate output and baseline source must not equal or contain each other")
    identity, files = baseline_identity(baseline, root)
    if manifest is not None:
        if manifest.get("baseline_identity") != identity:
            raise RuntimeError("Baseline identity does not match the prepared candidate manifest")
        before_path = candidate / "baseline-files.before.json"
        if not before_path.is_file() or json.loads(before_path.read_text()) != files:
            raise RuntimeError("Baseline inventory does not match prepared baseline-files.before.json")
    return candidate, baseline, identity, files


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")

def fetch(row, downloads):
    target = downloads / row["filename"]
    if target.exists() and target.stat().st_size == row["bytes"] and digest(target) == row["sha256"]:
        return target
    temporary = target.with_suffix(target.suffix + ".partial")
    print("Downloading " + row["filename"], flush=True)
    with urllib.request.urlopen(row["url"], timeout=45) as response, temporary.open("wb") as stream:
        shutil.copyfileobj(response, stream)
    if temporary.stat().st_size != row["bytes"] or digest(temporary) != row["sha256"]:
        raise RuntimeError("Downloaded wheel did not match pinned size/SHA: " + row["filename"])
    temporary.replace(target)
    return target

def extract(wheel, target):
    with zipfile.ZipFile(wheel) as archive:
        for entry in archive.infolist():
            relative = Path(entry.filename)
            mode = entry.external_attr >> 16
            if relative.is_absolute() or ".." in relative.parts or stat.S_ISLNK(mode):
                raise RuntimeError("Unsafe wheel member: " + entry.filename)
            output = target / relative
            if entry.is_dir():
                output.mkdir(parents=True, exist_ok=True)
                continue
            output.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(entry) as source, output.open("wb") as dest:
                shutil.copyfileobj(source, dest)
            output.chmod(mode & 0o777 or 0o644)

def preserve_log(path):
    if path.exists():
        serial = 1
        while path.with_name(path.name + ".attempt-" + str(serial)).exists():
            serial += 1
        path.rename(path.with_name(path.name + ".attempt-" + str(serial)))

def run(command, log, env, cwd, check=True):
    print("Running " + " ".join(str(x) for x in command), flush=True)
    preserve_log(log)
    with log.open("w") as stream:
        result = subprocess.run([str(x) for x in command], cwd=cwd, env=env,
                                stdout=stream, stderr=subprocess.STDOUT)
    if check and result.returncode:
        raise RuntimeError("Command failed; see " + str(log))
    return result.returncode

def smoke(runtime, output, env, python):
    result = subprocess.run([str(python), "-S", "-B", "-c", SMOKE, str(runtime)],
                            env=env, text=True, capture_output=True)
    preserve_log(output)
    preserve_log(output.with_suffix(".stderr.log"))
    output.write_text(result.stdout)
    output.with_suffix(".stderr.log").write_text(result.stderr)
    return result.returncode

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", choices=("all", "prepare", "build", "smoke"), default="all")
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--candidate-root", required=True, type=Path,
                        help="Fresh output below .build; historical evidence is protected")
    parser.add_argument("--baseline-runtime", type=Path,
                        help="Explicit immutable 0.32.2 IndexPython; build/smoke may use its prepared manifest")
    parser.add_argument("--check-baseline-only", action="store_true",
                        help="Validate paths/metadata/inventory without any filesystem writes or ML imports")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[3]
    try:
        candidate, baseline, identity, before = candidate_preflight(
            root, args.candidate_root, args.baseline_runtime, args.phase)
    except (RuntimeError, OSError, ValueError, KeyError, TypeError) as exc:
        parser.exit(1, "Candidate preflight failed: " + str(exc) + "\n")
    if args.check_baseline_only:
        print(json.dumps(dict(status="verified", baseline=str(baseline), candidate=str(candidate),
                              baseline_identity=identity, mutations=False, model_loaded=False), indent=2))
        return
    python_root = root / "Dependencies/build/macos15/StandalonePython/python"
    runtime = candidate / "IndexPython"
    build_tools = candidate / "build-tools"
    downloads = candidate / "downloads"
    logs = candidate / "logs"
    for path in (candidate, build_tools, downloads, logs):
        path.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, PYTHONHOME=str(python_root),
               PYTHONPATH=os.pathsep.join((str(runtime), str(build_tools))),
               PYTHONNOUSERSITE="1", PYTHONDONTWRITEBYTECODE="1",
               HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1",
               DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer")
    for key in ("DYLD_LIBRARY_PATH", "DYLD_FALLBACK_LIBRARY_PATH", "DYLD_INSERT_LIBRARIES"):
        env.pop(key, None)
    python = python_root / "bin/python3.11"
    before_path = candidate / "baseline-files.before.json"
    if not before_path.exists():
        write_json(before_path, before)
    manifest_path = candidate / "manifest.json"
    if args.phase in ("all", "prepare"):
        if runtime.exists():
            raise RuntimeError("Fresh candidate runtime appeared after preflight; refusing to replace it")
        subprocess.run(["/bin/cp", "-cR", str(baseline), str(runtime)], check=True)
        for name in ("mlx", "mlx-0.32.2.dist-info", "mlx_metal-0.32.2.dist-info",
                     "mlx-0.32.5.dist-info", "mlx_metal-0.32.5.dist-info"):
            path = runtime / name
            if path.exists():
                shutil.rmtree(path)
        for row in WHEELS:
            wheel = fetch(row, downloads)
            extract(wheel, runtime if row["role"] == "runtime" else build_tools)
        write_json(manifest_path, dict(
            schema_version=2, baseline=str(baseline), candidate=str(runtime),
            baseline_identity=identity,
            source_commit="4d4f5a280bc1739ba2cf39c1cee44fd5cc89cb40",
            production_lock_at_preparation=json.loads((root / "Dependencies/index-mlx.lock.json").read_text()),
            runtime_change="mlx + mlx-metal 0.32.2 to 0.32.5; unchanged platform wheel tag macosx_26_0_arm64",
            abi_change="nanobind v21_system_libcpp_abi1 to nanobind_system_libcpp_abi1_a1_v22",
            build_change="rebuild only pinned qwen35_prefill and decode_fast extensions against new headers and nanobind 3.1.0",
            wheels=WHEELS, python=str(python), developer_dir=env["DEVELOPER_DIR"],
            model_loaded=False, inference_performed=False))
        code = smoke(runtime, logs / "pure-wheel-swap-smoke.json", env, python)
        print("Pure wheel swap smoke exit: " + str(code), flush=True)
        if code == 0:
            print("Pure wheel swap unexpectedly worked; inspect evidence before claiming ABI failure.", flush=True)
    if args.phase in ("all", "build"):
        cmake = build_tools / "cmake/data/bin/cmake"
        build_patches = []
        api_patches = []
        shader_evidence = []
        for kernel in KERNELS:
            package = runtime / "omlx/custom_kernels" / kernel
            original_package = baseline / "omlx/custom_kernels" / kernel
            for original in original_package.glob("*.metallib"):
                current = package / original.name
                if digest(original) != digest(current):
                    raise RuntimeError("Frozen Metal library changed: " + original.name)
                shader_evidence.append(dict(path=str(current.relative_to(runtime)),
                                            bytes=current.stat().st_size, sha256=digest(current)))
            cmake_source = package / "csrc/CMakeLists.txt"
            original_cmake = (original_package / "csrc/CMakeLists.txt").read_text()
            if original_cmake.count("if(MLX_BUILD_METAL)") != 1:
                raise RuntimeError("Unexpected custom kernel CMake source")
            adjusted = original_cmake.replace("if(MLX_BUILD_METAL)",
                "if(MLX_BUILD_METAL AND NOT OMLX_REUSE_FROZEN_METALLIBS)")
            cmake_source.write_text(adjusted)
            build_patches.extend(difflib.unified_diff(original_cmake.splitlines(True),
                adjusted.splitlines(True), fromfile="baseline/" + str(cmake_source.relative_to(runtime)),
                tofile="candidate/" + str(cmake_source.relative_to(runtime))))
            if kernel == "qwen35_prefill":
                original_cpp = (original_package / "csrc/qwen35_prefill.cpp").read_text()
                if original_cpp.count("d.get_max_ops_mb_per_buffer()") != 1:
                    raise RuntimeError("Unexpected command-buffer getter call")
                adjusted_cpp = original_cpp.replace("d.get_max_ops_mb_per_buffer()",
                    "d.get_default_max_ops_mb_per_buffer()")
                (package / "csrc/qwen35_prefill.cpp").write_text(adjusted_cpp)
                api_patches.extend(difflib.unified_diff(original_cpp.splitlines(True),
                    adjusted_cpp.splitlines(True), fromfile="baseline/qwen35_prefill.cpp",
                    tofile="candidate/qwen35_prefill.cpp"))
            build = candidate / "build" / kernel
            command = [cmake, "-S", package / "csrc", "-B", build,
                       "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_OSX_ARCHITECTURES=arm64",
                       "-DCMAKE_OSX_DEPLOYMENT_TARGET=15.0", "-DOMLX_REUSE_FROZEN_METALLIBS=ON",
                       "-DCMAKE_LIBRARY_OUTPUT_DIRECTORY=" + str(package),
                       "-DCMAKE_BUILD_RPATH=" + str(runtime / "mlx/lib"),
                       "-DPython_EXECUTABLE=" + str(python),
                       "-DPython_ROOT_DIR=" + str(python_root),
                       "-DPython_FIND_STRATEGY=LOCATION", "-DPython_FIND_FRAMEWORK=NEVER"]
            run(command, logs / (kernel + "-configure.log"), env, candidate)
            run([cmake, "--build", build, "--parallel", str(args.jobs)],
                logs / (kernel + "-build.log"), env, candidate)
        (candidate / "build-only.patch").write_text("".join(build_patches))
        (candidate / "compatibility.patch").write_text("".join(api_patches))
        write_json(candidate / "preserved-metallibs.json", shader_evidence)
        manifest = json.loads(manifest_path.read_text())
        manifest.update(shader_compilation="Reuse byte-identical frozen metallibs; Metal Toolchain absent",
                        build_only_patch="build-only.patch", compatibility_patch="compatibility.patch",
                        compatibility_change="Rename the unchanged Device command-buffer default getter for MLX 0.32.5; raised caps are gated off on M1",
                        helper_sha256=digest(Path(__file__)))
        write_json(manifest_path, manifest)
    if args.phase in ("all", "build", "smoke"):
        code = smoke(runtime, logs / "rebuilt-smoke.json", env, python)
        if code:
            raise RuntimeError("Rebuilt native ABI smoke failed; see logs/rebuilt-smoke.json")
    after = inventory(baseline)
    write_json(candidate / "baseline-files.after.json", after)
    if before != after:
        raise RuntimeError("Baseline runtime changed during preparation")
    candidate_files = inventory(runtime)
    changes = []
    for name in sorted(set(before) | set(candidate_files)):
        if before.get(name) != candidate_files.get(name):
            changes.append(dict(path=name, baseline=before.get(name), candidate=candidate_files.get(name)))
    write_json(candidate / "candidate-files.json", candidate_files)
    write_json(candidate / "candidate-diff.json", changes)
    source_evidence = []
    for name in sorted(before):
        if name.startswith("omlx/custom_kernels/") and "/csrc/" in name:
            source_evidence.append(dict(path=name, baseline=before[name],
                                       candidate=candidate_files.get(name),
                                       unchanged=before[name] == candidate_files.get(name)))
    write_json(candidate / "kernel-sources.json", source_evidence)
    status = dict(status="prepared" if args.phase == "prepare" else "ready",
                  phase=args.phase, baseline_preserved=True, changed_files=len(changes),
                  completed_unix=time.time(), model_loaded=False, inference_performed=False)
    write_json(candidate / "status.json", status)
    print(json.dumps(status), flush=True)

if __name__ == "__main__":
    main()
