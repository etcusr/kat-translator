#!/usr/bin/env python3
"""Prepare (never compile) an isolated, pinned Hy-30B-A3B sampler research bridge.

The emitted build.py is a separate explicit build step. Production source, static
libraries, model files and runtime inputs remain read-only. Default native greedy
and native GGUF EOG policy are preserved; sampled and HF-stop modes are opt-in.
"""
import argparse
import hashlib
import json
import os
import platform
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PIN = "d81235049384534c167caea52b85a694f6103d14"

CONFIG = r"""
// Research-only per-engine settings. No model/global/production configuration.
struct ResearchSamplerConfig {
    int mode = 0;                    // 0 = original greedy; 1 = explicit sampled chain
    uint32_t seed = 2301;
    float temperature = 0.7f;
    int top_k = -1;
    float top_p = 1.0f;
    float repetition = 1.0f;
    int stop_profile = 0;            // 0 = native GGUF; 1 = pinned HF Hy-30B-A3B IDs
};
"""

FIELDS = r"""
    ResearchSamplerConfig research_config;
    std::mutex research_run_mutex;
    // Protected by research_run_mutex; diagnostics describe this request only.
    int32_t research_last_token = -1;
    int32_t research_stop_token = -1;
    int32_t research_sampled_count = 0;
    int32_t research_decoded_count = 0;
"""

HELPERS = r"""
static bool research_hy30_vocab(const llama_vocab *vocab) {
    if (!vocab || llama_vocab_n_tokens(vocab) <= 120044) return false;
    const struct { llama_token id; const char *text; } required[] = {
        {120000, "<｜hy_begin▁of▁sentence｜>"}, {120006, "<｜hy_User｜>"},
        {120007, "<｜hy_Assistant｜>"}, {120025, "<eos:6124c78e>"},
        {120029, "<think>"}, {120030, "</think>"}, {120044, "<｜reasoning_mode｜>"}
    };
    for (const auto &item : required) {
        const char *text = llama_vocab_get_text(vocab, item.id);
        if (!text || std::strcmp(text, item.text) != 0) return false;
    }
    return true;
}
static bool research_is_eog(const llama_vocab *vocab, llama_token token, int profile) {
    // Deliberately independent of sampler mode, permitting a stop-only control.
    return profile == 1 ? token == 120025
                        : llama_vocab_is_eog(vocab, token);
}
static llama_sampler *research_make_sampler(
        const ResearchSamplerConfig &config, const llama_vocab *vocab,
        size_t context_capacity, const std::vector<llama_token> &prompt_tokens) {
    if (config.mode == 0) return llama_sampler_init_greedy();
    if (context_capacity > INT32_MAX) throw std::runtime_error("research context capacity");
    auto params = llama_sampler_chain_default_params();
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> chain(
        llama_sampler_chain_init(params), llama_sampler_free);
    if (!chain) throw std::runtime_error("research sampler allocation");
    const auto add = [&](llama_sampler *step) {
        std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> owned(step, llama_sampler_free);
        if (!owned) throw std::runtime_error("research sampler step allocation");
        llama_sampler_chain_add(chain.get(), owned.get());
        owned.release(); // ownership transfers only after successful chain addition
    };
    // Full prompt + generated-token history: the unchanged context limit bounds it.
    // Repetition penalty acts once per distinct ID, matching the HF sign rule.
    add(llama_sampler_init_penalties(llama_vocab_n_tokens(vocab),
        static_cast<int32_t>(context_capacity), config.repetition, 0.0f, 0.0f));
    add(llama_sampler_init_temp(config.temperature));
    if (config.top_k > 0) add(llama_sampler_init_top_k(config.top_k)); // -1 disables top-k
    add(llama_sampler_init_top_p(config.top_p, 1));
    add(llama_sampler_init_dist(config.seed));
    for (llama_token token : prompt_tokens) llama_sampler_accept(chain.get(), token);
    // llama_sampler_sample applies the chain AND accepts each generated token.
    return chain.release();
}
"""

API_HEADER = r"""
// Isolated research API; NOT part of the production ABI.
// Configure/get: 0 success, 3 engine busy, -1 invalid. No changes on rejection.
// mode=0 greedy or 1 sampled; stop_profile=0 GGUF or 1 exact HF Hy-30B-A3B IDs.
// Sampled/HF-stop require the pinned Hy-30B-A3B control-token IDs. UINT32_MAX is
// rejected because llama treats it as an unseeded/randomized run.
// Caller must keep the handle alive throughout every call.
int ot_mt_research_configure(void *handle, int mode, unsigned int seed,
    float temperature, int top_k, float top_p, float repetition, int stop_profile);
int ot_mt_research_get_config(void *handle, int *mode, unsigned int *seed,
    float *temperature, int *top_k, float *top_p, float *repetition, int *stop_profile);
// Query EOG for either policy independently: 0/1, -1 invalid/model mismatch.
int ot_mt_research_is_eog(void *handle, int token, int stop_profile);
// Diagnostics (post-run): [last_sampled_token, stop_token, sampled_count,
// successful_generated_decodes]. Required length 4; writes only if capacity>=4.
// Last/stop=-1 when none. -2 means busy, -1 invalid; pre-cancel resets diagnostics.
int ot_mt_research_diagnostics(void *handle, int *out, size_t capacity);
// Immutable model vocabulary size, or -1 on invalid handle.
int ot_mt_research_vocab_size(void *handle);
// Token text byte count excluding NUL; writes only if capacity > count.
int ot_mt_research_token_text(void *handle, int token, char *out, size_t capacity);
// [actual context, prompt cap, explicit generation cap (0 = remaining context)].
int ot_mt_research_limits(void *handle, int *out, size_t capacity);
"""

API_SOURCE = r"""
extern "C" int ot_mt_research_limits(void *handle, int *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return -2;
        if (!e->ctx) return -1;
        if (out && capacity >= 3) {
            out[0] = static_cast<int>(llama_n_ctx_seq(e->ctx));
            out[1] = 1536; // generated profile prompt cap
            out[2] = 0; // generated profile explicit output cap
        }
        return 3;
    } catch (...) { return -1; }
}

extern "C" int ot_mt_research_configure(void *handle, int mode, unsigned int seed,
        float temperature, int top_k, float top_p, float repetition, int stop_profile) {
    if (!handle || (mode != 0 && mode != 1) || (stop_profile != 0 && stop_profile != 1) ||
        seed == UINT32_MAX || !std::isfinite(temperature) || temperature <= 0 ||
        (top_k != -1 && top_k < 1) || !std::isfinite(top_p) || top_p <= 0 || top_p > 1 ||
        !std::isfinite(repetition) || repetition <= 0) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return 3;
        const auto *vocab = llama_model_get_vocab(e->model);
        if (top_k > llama_vocab_n_tokens(vocab) ||
            ((mode == 1 || stop_profile == 1) && !research_hy30_vocab(vocab))) return -1;
        ResearchSamplerConfig next;
        next.mode = mode; next.seed = seed; next.temperature = temperature;
        next.top_k = top_k; next.top_p = top_p; next.repetition = repetition;
        next.stop_profile = stop_profile;
        e->research_config = next;
        return 0;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_research_get_config(void *handle, int *mode, unsigned int *seed,
        float *temperature, int *top_k, float *top_p, float *repetition, int *stop_profile) {
    if (!handle || !mode || !seed || !temperature || !top_k || !top_p ||
        !repetition || !stop_profile) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return 3;
        const auto &v = e->research_config;
        *mode=v.mode; *seed=v.seed; *temperature=v.temperature; *top_k=v.top_k;
        *top_p=v.top_p; *repetition=v.repetition; *stop_profile=v.stop_profile;
        return 0;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_research_is_eog(void *handle, int token, int stop_profile) {
    if (!handle || (stop_profile != 0 && stop_profile != 1)) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        const auto *vocab = llama_model_get_vocab(e->model);
        if (token < 0 || token >= llama_vocab_n_tokens(vocab) ||
            (stop_profile == 1 && !research_hy30_vocab(vocab))) return -1;
        return research_is_eog(vocab, token, stop_profile) ? 1 : 0;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_research_diagnostics(void *handle, int *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return -2;
        if (out && capacity >= 4) {
            out[0]=e->research_last_token; out[1]=e->research_stop_token;
            out[2]=e->research_sampled_count; out[3]=e->research_decoded_count;
        }
        return 4;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_research_vocab_size(void *handle) {
    if (!handle) return -1;
    try { return llama_vocab_n_tokens(llama_model_get_vocab(static_cast<Engine *>(handle)->model)); }
    catch (...) { return -1; }
}
extern "C" int ot_mt_research_token_text(void *handle, int token, char *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        const auto *vocab = llama_model_get_vocab(e->model);
        if (token < 0 || token >= llama_vocab_n_tokens(vocab)) return -1;
        const char *text = llama_vocab_get_text(vocab, token);
        if (!text) return -1;
        const size_t size = std::strlen(text);
        if (size > INT32_MAX) return -1;
        if (out && capacity > size) std::memcpy(out, text, size + 1);
        return static_cast<int>(size);
    } catch (...) { return -1; }
}
"""

RUN_HEAD_OLD = """    out[0] = 0; *first = -1;
    if (abort_run(flag)) return 2;
    try {
#ifdef __ANDROID__
        KatProfile profile;
#endif
        auto *e = static_cast<Engine *>(handle); const auto *vocab = llama_model_get_vocab(e->model);
"""
RUN_HEAD_NEW = """    out[0] = 0; *first = -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> research_lock(e->research_run_mutex, std::try_to_lock);
        if (!research_lock.owns_lock()) return 3; // isolated research extension
        e->research_last_token = e->research_stop_token = -1;
        e->research_sampled_count = e->research_decoded_count = 0;
        if (abort_run(flag)) return 2;
#ifdef __ANDROID__
        KatProfile profile;
#endif
        const auto *vocab = llama_model_get_vocab(e->model);
"""

BUILD_DRIVER = r'''#!/usr/bin/env python3
"""Explicit compilation step; input hashes are verified before invoking clang++."""
import hashlib
import json
import os
import platform
import subprocess
from pathlib import Path

def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

out = Path(__file__).resolve().parent
manifest = json.loads((out / "manifest.json").read_text())
root = Path(manifest["root"])
if platform.system() != "Darwin" or platform.machine() != "arm64":
    raise SystemExit("This recipe is restricted to the verified M1 Max.")
brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
if brand != "Apple M1 Max":
    raise SystemExit("Refusing non-M1-Max build: " + brand)
for row in manifest["inputs"] + manifest["generated"]:
    p = Path(row["path"])
    digest = sha(p)
    if digest != row["sha256"] or p.stat().st_size != row["bytes"]:
        raise SystemExit("Changed build input: " + str(p))
library = Path(manifest["library"])
if library.exists():
    raise SystemExit("Refusing to overwrite an existing research library.")
env = os.environ.copy()
env["DEVELOPER_DIR"] = manifest["developer_dir"]
result = subprocess.run(manifest["compile_argv"], cwd=root, env=env)
if result.returncode:
    raise SystemExit(result.returncode)
digest = sha(library)
receipt = {"library": str(library), "sha256": digest, "bytes": library.stat().st_size,
           "compile_returncode": result.returncode}
with (out / "build-receipt.json").open("x") as h:
    json.dump(receipt, h, indent=2)
    h.write("\n")
print(json.dumps(receipt))
'''

README = """# Hy-30B-A3B isolated research sampler

Preparation only. No weights, compilation, inference, or application integration.
Generated from retained production TranslationRuntime.cpp and clean pinned llama
d81235049384534c167caea52b85a694f6103d14. E03 generated artifacts remain untouched.
build.py verifies every source/static-library/generated SHA and Apple M1 Max
before an explicit compilation; it refuses library overwrite.

## Independent factors

- Default: existing native greedy plus native GGUF EOG. Compare byte-for-byte to
  the production library on this same model and exact prompt before attribution.
- Stop-only: greedy plus explicit official EOS120025; native EOG set must first be
  inventoried from the actual GGUF, not inferred from the HF config.
- README sampled: temp0.7, top_k=-1 (disabled), top_p1.0, repetition1.0;
  fixed seeds2301/2302/2303, a fresh sampler on each request. Evaluate all seeds.
- Chain: full-history repetition (neutral1.0), temperature, optional top-k,
  top-p, distribution. Numerical/RNG identity with HF is not claimed.
- product2048: context2048, prompt1536, output remaining context; default.
- readme4096: context8192, prompt4096, output capped4096. This is a separate
  experiment requiring an explicit gate and a fresh output directory. It must
  never replace the product comparison silently. ot_mt_research_limits exposes
  the actual context and generated limits for wrapper readback.

## Template and ABI

Use hy30_profile.py only: single user, no tools/custom system, explicit no_think.
BOS120000 + ordinary reasoning-mode text + User120006 + ordinary instruction/source
+ Assistant120007 + ordinary <think></think> (120029/120030). EOS120025 is not in
the prompt. Source remains the controls=False segment. A real GGUF token/EOG
check remains mandatory, especially for literal control strings in source.

Per-engine configuration, mutex-protected configure/run, default greedy behavior,
cancellation and memory reset follow the E03 bridge design. Caller retains handle;
concurrent free and load cancellation remain unsupported. No iOS MTP claim.

## Required native checks after admission/build

Token IDs, stop inventory, limits, default parity with production; native/HF
stop-only parity; repeated seeded outputs; two-engine config independence;
pre-cancel/during-cancel and reuse; oversized input/tiny output behavior; reload.
No native check has run merely by preparing this directory.
"""



def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def receipt(path):
    return {"path": str(path), "sha256": sha(path), "bytes": path.stat().st_size}


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Source anchor missing or ambiguous: " + old[:100])
    return text.replace(old, new, 1)


def generate_source(source):
    source = replace_once(source, '#include <cmath>\n',
        '#include <cmath>\n#include <cstdint>\n')
    source = replace_once(source, "struct Engine {\n", CONFIG + "\nstruct Engine {\n" + FIELDS)
    source = replace_once(source, "static std::once_flag init_once;\n",
        "static std::once_flag init_once;\n" + HELPERS)
    source = replace_once(source, RUN_HEAD_OLD, RUN_HEAD_NEW)
    source = replace_once(source, "        llama_sampler *sampler = llama_sampler_init_greedy();",
        "        llama_sampler *sampler = research_make_sampler(e->research_config, vocab, context_capacity, tokens);")
    source = replace_once(source, """            llama_token token = llama_sampler_sample(sampler, e->ctx, -1);
            KAT_MARK("sample");
            if (llama_vocab_is_eog(vocab, token)) {""",
        """            llama_token token = llama_sampler_sample(sampler, e->ctx, -1);
            e->research_last_token = token;
            ++e->research_sampled_count;
            KAT_MARK("sample");
            if (research_is_eog(vocab, token, e->research_config.stop_profile)) {
                e->research_stop_token = token;""")
    source = replace_once(source, """            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;
            KAT_MARK("decode_submit");""",
        """            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;
            ++e->research_decoded_count;
            KAT_MARK("decode_submit");""")
    return source + "\n" + API_SOURCE


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="Fresh output directory below .build")
    parser.add_argument("--frozen-inputs", type=Path, default=ROOT / ".build/translation-continuation-2026-12-01/frozen-llama-d812-inputs")
    parser.add_argument("--static-build", type=Path, help="Optional same pinned static archives; defaults to retained snapshot")
    parser.add_argument("--native-control-library", type=Path, default=ROOT / "Dependencies/build/macos/libTranslationRuntime.dylib")
    parser.add_argument("--developer-dir", type=Path,
                        default=Path("/Applications/Xcode.app/Contents/Developer"))
    parser.add_argument("--sdk", type=Path, help="Known local macOS SDK path; avoids even an SDK lookup during concurrent measurements")
    parser.add_argument("--budget-profile", choices=["product2048", "readme4096"],
                        default="product2048",
                        help="readme4096 is a separate context/output-budget experiment, not the product comparison")
    args = parser.parse_args()
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("Preparation is restricted to M1 Max.")
    brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    if brand != "Apple M1 Max":
        parser.error("Refusing host: " + brand)
    out = args.out.resolve()
    out.relative_to((ROOT / ".build").resolve())
    if out.exists():
        parser.error("Output must be fresh; existing experiments are immutable.")
    frozen = args.frozen_inputs.resolve()
    frozen_manifest = json.loads((frozen / "manifest.json").read_text())
    if frozen_manifest.get("status") != "completed" or frozen_manifest.get("llama_revision") != PIN:
        parser.error("Invalid retained source identity")
    for row in frozen_manifest["records"]:
        path = frozen / row["frozen"]
        if not path.is_file() or path.stat().st_size != row["bytes"] or sha(path) != row["sha256"]:
            parser.error("Retained source input changed: " + str(path))
    commit = frozen_manifest["llama_revision"]
    vendor = frozen / "tree/Dependencies/vendor/llama.cpp"
    original = frozen / "tree/shared/native/TranslationRuntime"
    src = original / "TranslationRuntime.cpp"
    header = original / "TranslationRuntime.h"
    exports = original / "exports.txt"
    prepared_source = generate_source(src.read_text())
    budget = {"name": args.budget_profile, "context": 2048, "prompt_cap": 1536,
              "max_generated": 0, "meaning": "remaining context; unchanged Kat product limit"}
    if args.budget_profile == "readme4096":
        prepared_source = replace_once(prepared_source, "cp.n_ctx = 2048;", "cp.n_ctx = 8192;")
        prepared_source = replace_once(prepared_source, "tokens.size() > 1536", "tokens.size() > 4096")
        prepared_source = replace_once(prepared_source,
            "const size_t output_budget = context_capacity - tokens.size();",
            "const size_t output_budget = std::min<size_t>(4096, context_capacity - tokens.size());")
        prepared_source = replace_once(prepared_source, "out[1] = 1536; // generated profile prompt cap",
            "out[1] = 4096; // generated profile prompt cap")
        prepared_source = replace_once(prepared_source, "out[2] = 0; // generated profile explicit output cap",
            "out[2] = 4096; // generated profile explicit output cap")
        budget = {"name": args.budget_profile, "context": 8192, "prompt_cap": 4096,
                  "max_generated": 4096, "meaning": "separate README budget experiment; requires its own gate"}

    prepared_header = replace_once(header.read_text(), '#ifdef __cplusplus\n}\n#endif\n#endif',
        API_HEADER + '\n#ifdef __cplusplus\n}\n#endif\n#endif')
    build = args.static_build.resolve() if args.static_build else frozen / "tree/Dependencies/build/macos/llama"
    relative_libs = [
        "src/libllama.a", "ggml/src/libggml.a", "ggml/src/libggml-base.a",
        "ggml/src/libggml-cpu.a", "ggml/src/ggml-blas/libggml-blas.a",
        "ggml/src/ggml-metal/libggml-metal.a", "vendor/hash/libvendor-hash.a"
    ]
    libs = [build / name for name in relative_libs]
    retained_build = frozen / "tree/Dependencies/build/macos/llama"
    for name, path in zip(relative_libs, libs):
        if not path.is_file() or sha(path) != sha(retained_build / name):
            parser.error("Static library differs from retained d812 input: " + str(path))
    if sha(args.native_control_library) != "33ffc844a5c26371835c808825d93c9672e15985faa91b313d175c3a75832abe":
        parser.error("Production control differs from pinned existing native runtime; pass its retained copy")
    required = [src, header, exports, vendor / "include/llama.h",
                vendor / "src/llama-sampler.cpp", build / "CMakeCache.txt", frozen / "manifest.json",
                *sorted((vendor / "ggml/include").glob("*.h")), *libs]
    for path in required:
        if not path.is_file():
            parser.error("Missing input: " + str(path))
    cache = (build / "CMakeCache.txt").read_text()
    for flag in ["CMAKE_OSX_ARCHITECTURES:STRING=arm64",
                 "GGML_METAL:BOOL=ON", "GGML_METAL_EMBED_LIBRARY:BOOL=ON"]:
        if flag not in cache:
            parser.error("Static build flag mismatch: " + flag)
    env = os.environ.copy()
    env["DEVELOPER_DIR"] = str(args.developer_dir.resolve())
    sdk = str(args.sdk.resolve()) if args.sdk else subprocess.check_output(
        ["xcrun", "--sdk", "macosx", "--show-sdk-path"], env=env, text=True).strip()
    if not Path(sdk).is_dir():
        parser.error("Invalid SDK path.")
    extra_exports = ["ot_mt_research_configure", "ot_mt_research_get_config",
        "ot_mt_research_is_eog", "ot_mt_research_diagnostics", "ot_mt_research_token_text",
        "ot_mt_research_limits", "ot_mt_research_vocab_size"]
    prepared_exports = exports.read_text().rstrip() + "\n" + "".join("_" + x + "\n" for x in extra_exports)
    if "_ot_mt_tokens\n" not in prepared_exports:
        prepared_exports += "_ot_mt_tokens\n"
    library = out / "libTranslationRuntime-hy30-sampler.dylib"
    command = ["xcrun", "clang++", "-target", "arm64-apple-macos15.0",
               "-isysroot", sdk, "-std=c++17", "-O2", "-dynamiclib",
               str(out / "TranslationRuntime.cpp"), "-I" + str(vendor / "include"),
               "-I" + str(vendor / "ggml/include"), "-Wl,-all_load", *map(str, libs),
               "-framework", "Foundation", "-framework", "Metal", "-framework", "MetalKit",
               "-framework", "Accelerate", "-Wl,-exported_symbols_list," + str(out / "exports.txt"),
               "-install_name", "@rpath/" + library.name, "-o", str(library)]
    # No output is created until every input and source anchor has passed preflight.
    inputs = [receipt(p) for p in required]
    out.mkdir(parents=True, exist_ok=False)
    generated = {
        "TranslationRuntime.cpp": prepared_source,
        "TranslationRuntime.h": prepared_header,
        "exports.txt": prepared_exports,
        "build.py": BUILD_DRIVER,
        "README.md": README,
    }
    for name, text in generated.items():
        with (out / name).open("x") as stream:
            stream.write(text)
    manifest = {
        "schema_version": 1, "state": "prepared_not_compiled", "root": str(ROOT),
        "host_class": brand, "llama_commit": commit, "budget": budget,
        "developer_dir": str(args.developer_dir.resolve()), "sdk": sdk,
        "library": str(library), "compile_argv": command, "inputs": inputs,
        "generated": [receipt(out / name) for name in generated],
        "generator": receipt(Path(__file__).resolve()),
        "native_control_library": receipt(args.native_control_library.resolve()),
        "frozen_input_manifest": receipt(frozen / "manifest.json"),
        "profiles": {
            "default": {"mode": 0, "stop_profile": 0, "sampler": "native greedy"},
            "stop_only": {"mode": 0, "stop_profile": 1, "eos_ids": [120025]},
            "readme": {"mode": 1, "temperature": 0.7, "top_k": -1, "top_p": 1.0,
                       "repetition_penalty": 1.0, "seeds": [2301, 2302, 2303],
                       "history": "full prompt and generated tokens",
                       "stop_profile": "explicit independent choice; not implied by sampler"},
            "generation_config": {"status": "No standalone generation_config.json in pinned HF API; explicit README profile"}
        },
        "new_exports": extra_exports, "compiled": False, "inference_run": False,
        "limitations": ["HF RNG/numerical/top-k/top-p bit equivalence not claimed",
                        "Budget profile is explicit and validated through ot_mt_research_limits",
                        "Load cancellation not implemented",
                        "Concurrent free of handle remains unsupported"]
    }
    with (out / "manifest.json").open("x") as stream:
        json.dump(manifest, stream, indent=2)
        stream.write("\n")
    print(json.dumps({"state": manifest["state"], "out": str(out),
                      "source_sha256": sha(out / "TranslationRuntime.cpp"),
                      "next_explicit_command": ["python3", str(out / "build.py")]}))


if __name__ == "__main__":
    main()
