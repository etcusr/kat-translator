#!/usr/bin/env python3
"""Prepare (never compile) an isolated, pinned Hy-7B sampler research bridge.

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
    int top_k = 20;
    float top_p = 0.6f;
    float repetition = 1.05f;
    int stop_profile = 0;            // 0 = native GGUF; 1 = pinned HF Hy-7B IDs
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
static bool research_hy7_vocab(const llama_vocab *vocab) {
    if (!vocab || llama_vocab_n_tokens(vocab) <= 127967) return false;
    const struct { llama_token id; const char *text; } required[] = {
        {127958, "<|startoftext|>"}, {127962, "<|extra_0|>"},
        {127960, "<|eos|>"}, {127967, "<|extra_5|>"}
    };
    for (const auto &item : required) {
        const char *text = llama_vocab_get_text(vocab, item.id);
        if (!text || std::strcmp(text, item.text) != 0) return false;
    }
    return true;
}
static bool research_is_eog(const llama_vocab *vocab, llama_token token, int profile) {
    // Deliberately independent of sampler mode, permitting a stop-only control.
    return profile == 1 ? token == 127960 || token == 127967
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
    add(llama_sampler_init_top_k(config.top_k));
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
// mode=0 greedy or 1 sampled; stop_profile=0 GGUF or 1 exact HF Hy-7B IDs.
// Sampled/HF-stop require the pinned Hy-7B control-token IDs. UINT32_MAX is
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
// Token text byte count excluding NUL; writes only if capacity > count.
int ot_mt_research_token_text(void *handle, int token, char *out, size_t capacity);
"""

API_SOURCE = r"""
extern "C" int ot_mt_research_configure(void *handle, int mode, unsigned int seed,
        float temperature, int top_k, float top_p, float repetition, int stop_profile) {
    if (!handle || (mode != 0 && mode != 1) || (stop_profile != 0 && stop_profile != 1) ||
        seed == UINT32_MAX || !std::isfinite(temperature) || temperature <= 0 ||
        top_k < 1 || !std::isfinite(top_p) || top_p <= 0 || top_p > 1 ||
        !std::isfinite(repetition) || repetition <= 0) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return 3;
        const auto *vocab = llama_model_get_vocab(e->model);
        if (top_k > llama_vocab_n_tokens(vocab) ||
            ((mode == 1 || stop_profile == 1) && !research_hy7_vocab(vocab))) return -1;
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
            (stop_profile == 1 && !research_hy7_vocab(vocab))) return -1;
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

README = """# Hy-7B isolated sampler preparation

This directory contains a generated copy of the current production no-MTP bridge,
an additive research header/API and an explicit build recipe. Preparation is not
compilation, inference, application acceptance or product integration.

manifest.json pins the generated source, original source, headers, static libs,
compiler command, API and sampler profiles. build.py verifies all recorded input
hashes and the M1 Max hardware before compilation; it refuses library overwrite.
There are no downloads or changes to production dependencies.

## Profiles and attribution

- Default: existing native greedy and native GGUF EOG, unchanged decode budgets.
- Stop-only control: greedy with explicit HF-7B EOS IDs 127960 and 127967.
- Sampled: repetition -> temperature -> top-k -> top-p -> distribution; README
  values 1.05 / 0.7 / 20 / 0.6, explicit seeds 2301, 2302, 2303.
- Stop policy is independent of sampler mode. HF-stop is deliberately opt-in.
  Native-7B normally recognizes 127957/127960; verify with the actual GGUF.
- HF generation_config top_p 0.8 is a different profile and is not the README
  profile. Model-declared max_tokens 4096 is not silently applied: existing native
  context 2048 / prompt<=1536 / remaining-context output budget remain unchanged.

Repetition uses the HF sign rule for every distinct token present in the complete
prompt plus generated sequence. The sampler accepts all prompt tokens once;
llama_sampler_sample accepts generated tokens once. penalty_last_n=context
covers all relevant history within this bridge's unmodified context budget.
Frequency/presence penalties are zero. The chain is recreated per request with
the configured seed, so request order does not carry RNG/history across calls.

This is an explicit llama implementation of the README settings, NOT bitwise
Hugging Face sampling: numerical kernels, RNG, top-k ties and top-p cutoff details
may differ. First compare the generated library's default greedy output with the
production library on identical prompts, then hold runtime/stop policy fixed for
sampler comparisons. Do not select the best seed after viewing outputs.

## API and concurrency

See TranslationRuntime.h. Configuration belongs to each Engine; there is no
mutable global sampler setting. Configure/get reject concurrent inference with
code 3. ot_mt_run additionally returns 3 for a concurrent run on the same handle.
Diagnostics expose last/stop IDs and sample/decode counts. Token-text and EOG
queries validate token bounds; sampled/HF-stop config checks Hy-7B control-token
IDs. The caller must retain the handle; freeing during any call is unsupported.

Sampler chains are scoped to one request and destroyed on success, error or
cancellation. Existing native cancellation flags, memory resets and limits remain.
Load cancellation is not added by this adapter.

## Required validation after explicit build

1. Native token IDs and EOG sets; defaults/get-config; invalid config leaves state.
2. Same-library default greedy byte equality against production (same weights).
3. Repeated sampled seed produces the same output; different requests/seeds are
   independent; never accept outputs by best-of-seed selection.
4. Greedy native vs greedy HF-stop isolates the stop-policy difference.
5. Pre/during generation cancel, next request equality, limits, reload.
6. Two Engine configs remain independent; config during a run returns busy.
7. Full repeated-history penalty and generated-token acceptance checked against
   a synthetic logit/history case or source-equivalent diagnostic.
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
    parser.add_argument("--static-build", type=Path,
                        default=ROOT / "Dependencies/build/macos/llama")
    parser.add_argument("--developer-dir", type=Path,
                        default=Path("/Applications/Xcode.app/Contents/Developer"))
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
    vendor = ROOT / "Dependencies/vendor/llama.cpp"
    commit = subprocess.check_output(["git", "-C", str(vendor), "rev-parse", "HEAD"], text=True).strip()
    status = subprocess.check_output(["git", "-C", str(vendor), "status", "--porcelain"], text=True)
    if commit != PIN or status:
        parser.error("Pinned llama checkout is not clean at " + PIN)
    original = ROOT / "shared/native/TranslationRuntime"
    src = original / "TranslationRuntime.cpp"
    header = original / "TranslationRuntime.h"
    exports = original / "exports.txt"
    prepared_source = generate_source(src.read_text())
    prepared_header = replace_once(header.read_text(), '#ifdef __cplusplus\n}\n#endif\n#endif',
        API_HEADER + '\n#ifdef __cplusplus\n}\n#endif\n#endif')
    build = args.static_build.resolve()
    relative_libs = [
        "src/libllama.a", "ggml/src/libggml.a", "ggml/src/libggml-base.a",
        "ggml/src/libggml-cpu.a", "ggml/src/ggml-blas/libggml-blas.a",
        "ggml/src/ggml-metal/libggml-metal.a", "vendor/hash/libvendor-hash.a"
    ]
    libs = [build / name for name in relative_libs]
    required = [src, header, exports, vendor / "include/llama.h",
                vendor / "src/llama-sampler.cpp", build / "CMakeCache.txt", *libs]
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
    sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"],
                                  env=env, text=True).strip()
    if not Path(sdk).is_dir():
        parser.error("Invalid SDK path.")
    extra_exports = ["ot_mt_research_configure", "ot_mt_research_get_config",
        "ot_mt_research_is_eog", "ot_mt_research_diagnostics", "ot_mt_research_token_text"]
    prepared_exports = exports.read_text().rstrip() + "\n" + "".join("_" + x + "\n" for x in extra_exports)
    if "_ot_mt_tokens\n" not in prepared_exports:
        prepared_exports += "_ot_mt_tokens\n"
    library = out / "libTranslationRuntime-hy-sampler.dylib"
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
        "host_class": brand, "llama_commit": commit,
        "developer_dir": str(args.developer_dir.resolve()), "sdk": sdk,
        "library": str(library), "compile_argv": command, "inputs": inputs,
        "generated": [receipt(out / name) for name in generated],
        "generator": receipt(Path(__file__).resolve()),
        "native_control_library": receipt(ROOT / "Dependencies/build/macos/libTranslationRuntime.dylib"),
        "profiles": {
            "default": {"mode": 0, "stop_profile": 0, "sampler": "native greedy"},
            "stop_only": {"mode": 0, "stop_profile": 1, "eos_ids": [127960, 127967]},
            "readme": {"mode": 1, "temperature": 0.7, "top_k": 20, "top_p": 0.6,
                       "repetition_penalty": 1.05, "seeds": [2301, 2302, 2303],
                       "history": "full prompt and generated tokens",
                       "stop_profile": "explicit independent choice; not implied by sampler"},
            "generation_config": {"top_p": 0.8, "status": "not the README profile"}
        },
        "new_exports": extra_exports, "compiled": False, "inference_run": False,
        "limitations": ["HF RNG/numerical/top-k/top-p bit equivalence not claimed",
                        "Native context/prompt/output budgets unchanged",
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
