#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#include "TranslationRuntime.h"
#include "llama.h"
#ifdef KAT_IOS_MTP
#include "IndexMTP.h"
#endif
#include <atomic>
#include <cstdio>
#include <chrono>
#include <cstring>
#include <mutex>
#include <new>
#include <stdexcept>
#include <memory>
#include <string>
#include <vector>
#include <algorithm>
#include <cmath>
#include <cstdint>
#ifdef __ANDROID__
#include <android/log.h>
#include <cstdlib>
#include <map>
// Opt-in instrumentation only; normal translations do not collect per-stage data.
struct KatProfile {
    bool enabled = std::getenv("KAT_INDEX_PROFILE") != nullptr;
    std::chrono::steady_clock::time_point last = std::chrono::steady_clock::now();
    std::map<std::string, std::pair<double, int>> stages;
    KatProfile() { if (enabled) std::fprintf(stderr, "KAT_PROFILE_BEGIN\n"); }
    void mark(const char *name) {
        if (!enabled) return;
        const auto now = std::chrono::steady_clock::now();
        auto &row = stages[name]; row.first += std::chrono::duration<double, std::milli>(now-last).count(); ++row.second; last=now;
    }
    ~KatProfile() {
        if (!enabled) return;
        mark("finish");
        for (const auto &row : stages) std::fprintf(stderr,"KAT_STAGE %s %.3f ms %d calls\n",row.first.c_str(),row.second.first,row.second.second);
        std::fprintf(stderr,"KAT_PROFILE_END\n");
    }
};
#define KAT_MARK(name) profile.mark(name)
#else
#define KAT_MARK(name) ((void)0)
#endif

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

struct Engine {

    ResearchSamplerConfig research_config;
    std::mutex research_run_mutex;
    // Protected by research_run_mutex; diagnostics describe this request only.
    int32_t research_last_token = -1;
    int32_t research_stop_token = -1;
    int32_t research_sampled_count = 0;
    int32_t research_decoded_count = 0;
    llama_model *model = nullptr;
    llama_context *ctx = nullptr;
#ifdef KAT_IOS_MTP
    std::unique_ptr<IndexMTP> mtp;
#endif
    // Text generated so far by the running request; read from another thread while decoding.
    std::mutex partial_mutex;
    std::string partial;
    void publish(const std::string &text) { std::lock_guard<std::mutex> lock(partial_mutex); partial = text; }
    ~Engine() {
#ifdef KAT_IOS_MTP
        if (mtp) { mtp.reset(); ctx = nullptr; }
#endif
        if (ctx) llama_free(ctx);
        if (model) llama_model_free(model);
    }
};
using Flag = std::atomic_bool;
static bool abort_run(void *flag) { return static_cast<Flag *>(flag)->load(std::memory_order_relaxed); }
static std::once_flag init_once;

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
void *ot_mt_load(const char *path) {
#if defined(__APPLE__) && TARGET_OS_SIMULATOR
    // MTLSimDevice rejects the mapped-buffer path used by ggml. Physical devices
    // keep their existing GPU/MTP configuration; Simulator is for UI checks.
    return ot_mt_load_config(path, 4, 0, 0);
#else
    return ot_mt_load_config(path, 4, 99, 1);
#endif
}
void *ot_mt_load_config(const char *path, int threads, int gpu_layers, int flash_attention) {
    if (!path || !*path || threads < 1 || threads > 32 || gpu_layers < 0 || (flash_attention != 0 && flash_attention != 1)) return nullptr;
    try {
        std::call_once(init_once, [] { llama_log_set([](ggml_log_level level, const char *message, void *) {
#ifdef __ANDROID__
            if (level >= GGML_LOG_LEVEL_INFO) __android_log_write(level == GGML_LOG_LEVEL_ERROR ? ANDROID_LOG_ERROR : ANDROID_LOG_INFO, "KatIndex", message);
#else
            if (level == GGML_LOG_LEVEL_ERROR) std::fputs(message, stderr);
#endif
        }, nullptr); llama_backend_init(); });
#ifdef KAT_IOS_MTP
        // A failed speculative allocation falls back to a fresh ordinary model/context.
        for (bool useMTP : {gpu_layers > 0, false}) {
#endif
        auto e = std::make_unique<Engine>();
        auto mp = llama_model_default_params(); mp.n_gpu_layers = gpu_layers;
#ifdef __ANDROID__
        // Respect the Vulkan device's mmap_support capability (false on Mali iGPUs).
        mp.load_mode = LLAMA_LOAD_MODE_AUTO;
#else
        mp.load_mode = LLAMA_LOAD_MODE_MMAP;
#endif
#ifdef KAT_IOS_MTP
        mp.load_mtp = useMTP;
#endif
        ggml_backend_dev_t cpu_only_devices[] = {nullptr};
        if (gpu_layers == 0) mp.devices = cpu_only_devices;
        e->model = llama_model_load_from_file(path, mp);
        if (!e->model) {
#ifdef KAT_IOS_MTP
            if (useMTP) continue;
#endif
            return nullptr;
        }
        auto cp = llama_context_default_params(); cp.n_ctx = 8192; cp.n_batch = 512; cp.n_ubatch = 128;
        if (gpu_layers == 0) { cp.offload_kqv = false; cp.op_offload = false; }
        cp.n_threads = threads; cp.n_threads_batch = threads; cp.flash_attn_type = flash_attention ? LLAMA_FLASH_ATTN_TYPE_ENABLED : LLAMA_FLASH_ATTN_TYPE_DISABLED;
#ifdef KAT_IOS_MTP
        if (useMTP) {
            try { e->mtp = IndexMTP::create(e->model, cp); } catch (...) {}
            if (!e->mtp) continue;
            e->ctx = e->mtp->target();
            std::fputs("Kat Index: MTP enabled, 2 draft tokens\n", stderr);
        } else
#endif
        e->ctx = llama_init_from_model(e->model, cp);
        if (!e->ctx) return nullptr;
        return e.release();
#ifdef KAT_IOS_MTP
        }
        return nullptr;
#endif
    } catch (...) { return nullptr; }
}
void ot_mt_free(void *handle) { delete static_cast<Engine *>(handle); }
void *ot_mt_flag_create(void) { return new (std::nothrow) Flag(false); }
void ot_mt_flag_cancel(void *flag) { if (flag) static_cast<Flag *>(flag)->store(true, std::memory_order_relaxed); }
void ot_mt_flag_free(void *flag) { delete static_cast<Flag *>(flag); }
int ot_mt_partial(void *handle, char *out, size_t capacity) {
    if (!handle || !out || capacity < 1) return -1;
    auto *e = static_cast<Engine *>(handle);
    std::lock_guard<std::mutex> lock(e->partial_mutex);
    if (e->partial.size() + 1 > capacity) return (int) e->partial.size();
    std::memcpy(out, e->partial.c_str(), e->partial.size() + 1);
    return (int) e->partial.size();
}
static std::vector<llama_token> tokenize(const llama_vocab *vocab, const char *text, bool controls) {
    int n = llama_tokenize(vocab, text, (int) strlen(text), nullptr, 0, false, controls);
    std::vector<llama_token> tokens(n < 0 ? -n : n);
    if (!tokens.empty()) {
        n = llama_tokenize(vocab, text, (int) strlen(text), tokens.data(), (int) tokens.size(), false, controls);
        if (n < 0) throw std::runtime_error("tokenize"); tokens.resize(n);
    } return tokens;
}
static std::vector<llama_token> prompt(Engine *e, const char *prefix, const char *text, const char *suffix) {
    const auto *vocab = llama_model_get_vocab(e->model);
    auto result = tokenize(vocab, prefix, true);
    auto content = tokenize(vocab, text, false); result.insert(result.end(), content.begin(), content.end());
    auto end = tokenize(vocab, suffix, true); result.insert(result.end(), end.begin(), end.end()); return result;
}
int ot_mt_count(void *handle, const char *prefix, const char *text, const char *suffix) {
    if (!handle || !prefix || !text || !suffix) return -1;
    try { return (int) prompt(static_cast<Engine *>(handle), prefix, text, suffix).size(); } catch (...) { return -1; }
}
int ot_mt_tokens(void *handle, const char *prefix, const char *text, const char *suffix, int *out, size_t capacity) {
    if (!handle || !prefix || !text || !suffix) return -1;
    try {
        auto values = prompt(static_cast<Engine *>(handle), prefix, text, suffix);
        if (out && capacity >= values.size()) std::copy(values.begin(), values.end(), out);
        return (int) values.size();
    } catch (...) { return -1; }
}
int ot_mt_run(void *handle, const char *prefix, const char *text, const char *suffix, void *flag, char *out, size_t capacity, double *first) {
    if (!handle || !prefix || !text || !suffix || !flag || !out || !first || capacity < 1) return -1;
    out[0] = 0; *first = -1;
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
        if (!e->ctx) return -1;
        auto tokens = prompt(e, prefix, text, suffix); if (tokens.empty() || tokens.size() > 4096) return 1;
        const size_t context_capacity = llama_n_ctx_seq(e->ctx);
        if (tokens.size() >= context_capacity) return 1;
        const size_t output_budget = std::min<size_t>(4096, context_capacity - tokens.size());
#ifdef KAT_IOS_MTP
        e->publish({});
        if (e->mtp) return e->mtp->run(tokens, static_cast<Flag *>(flag), out, capacity, first, [e](const std::string &text) { e->publish(text); });
#endif
        KAT_MARK("tokenize");
        e->publish({});
        if (abort_run(flag)) return 2;
        llama_synchronize(e->ctx);
        KAT_MARK("wait_previous");
        llama_memory_clear(llama_get_memory(e->ctx), true);
        KAT_MARK("clear_memory");
        llama_set_abort_callback(e->ctx, abort_run, flag);
        struct ClearCallback { llama_context *ctx; ~ClearCallback() { llama_set_abort_callback(ctx, nullptr, nullptr); } } clear{e->ctx};
        const auto started = std::chrono::steady_clock::now();
        KAT_MARK("setup");
#ifdef __ANDROID__
        __android_log_print(ANDROID_LOG_INFO, "KatIndex", "prefill begin: %zu tokens", tokens.size());
#endif
        for (size_t offset = 0; offset < tokens.size(); offset += 512) {
            if (abort_run(flag)) return 2;
            int n = (int) std::min<size_t>(512, tokens.size() - offset);
            auto batch = llama_batch_get_one(tokens.data() + offset, n);
            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;
        }
        llama_sampler *sampler = research_make_sampler(e->research_config, vocab, context_capacity, tokens);
        KAT_MARK("prefill_submit");
#ifdef __ANDROID__
        __android_log_print(ANDROID_LOG_INFO, "KatIndex", "prefill complete: %.3f s", std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count());
#endif
        struct FreeSampler { llama_sampler *p; ~FreeSampler() { llama_sampler_free(p); } } cleanup{sampler};
        std::string result;
        // Use free positions in the existing context, without growing its allocation.
        // After the last available position is decoded, allow an EOG check only.
        for (size_t i = 0; i <= output_budget; ++i) {
#ifdef __ANDROID__
            if (i && i % 32 == 0) __android_log_print(ANDROID_LOG_INFO, "KatIndex", "generated %zu tokens", i);
#endif
            if (abort_run(flag)) return 2;
#ifdef __ANDROID__
            const float *logits = llama_get_logits_ith(e->ctx, -1);
            if (!logits || std::any_of(logits, logits + llama_vocab_n_tokens(vocab), [](float value) { return std::isnan(value); })) {
                __android_log_print(ANDROID_LOG_ERROR, "KatIndex", "Invalid logits at generated token %zu", i);
                return -2;
            }
            KAT_MARK(i == 0 ? "prefill_wait_and_validate" : "decode_wait_and_validate");
#endif
            llama_token token = llama_sampler_sample(sampler, e->ctx, -1);
            e->research_last_token = token;
            ++e->research_sampled_count;
            KAT_MARK("sample");
            if (research_is_eog(vocab, token, e->research_config.stop_profile)) {
                e->research_stop_token = token;
                if (result.empty() || result.size() + 1 > capacity) return -1;
                memcpy(out, result.c_str(), result.size() + 1); return 0;
            }
            if (i == output_budget) return 1;
            if (*first < 0) *first = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
            char piece[256]; int n = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
            if (n < 0) { std::vector<char> large(-n); n = llama_token_to_piece(vocab, token, large.data(), (int) large.size(), 0, false); if (n < 0) return -1; result.append(large.data(), n); }
            else result.append(piece, n);
            if (result.size() + 1 > capacity) return 1;
            e->publish(result);
            KAT_MARK("detokenize");
            auto batch = llama_batch_get_one(&token, 1);
            if (llama_decode(e->ctx, batch)) return abort_run(flag) ? 2 : -1;
            ++e->research_decoded_count;
            KAT_MARK("decode_submit");
        }
        return 1;
    } catch (...) { return -1; }
}


extern "C" int ot_mt_research_limits(void *handle, int *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->research_run_mutex, std::try_to_lock);
        if (!lock.owns_lock()) return -2;
        if (!e->ctx) return -1;
        if (out && capacity >= 3) {
            out[0] = static_cast<int>(llama_n_ctx_seq(e->ctx));
            out[1] = 4096; // generated profile prompt cap
            out[2] = 4096; // generated profile explicit output cap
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
