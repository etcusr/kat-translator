#ifndef OT_TRANSLATION_RUNTIME_H
#define OT_TRANSLATION_RUNTIME_H
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
void *ot_mt_load(const char *path);
// Apple legacy defaults remain 4 threads, 99 GPU layers, flash attention enabled.
// Android selects its GPU profile explicitly; CPU remains available for control tests.
void *ot_mt_load_config(const char *path, int threads, int gpu_layers, int flash_attention);
// Returns required token count; writes only when capacity is sufficient.
int ot_mt_tokens(void *handle, const char *prefix, const char *text, const char *suffix, int *out, size_t capacity);
void ot_mt_free(void *handle);
void *ot_mt_flag_create(void);
void ot_mt_flag_cancel(void *flag);
void ot_mt_flag_free(void *flag);
int ot_mt_count(void *handle, const char *prefix, const char *text, const char *suffix);
// 0 success, 1 output/input limit, 2 cancelled, -1 invalid/backend error, -2 invalid logits.
// Copies the text generated so far by the running request (UTF-8, may end mid-sentence).
// Returns its byte length; writes only when capacity is sufficient, -1 for invalid arguments.
int ot_mt_partial(void *handle, char *out, size_t capacity);
int ot_mt_run(void *handle, const char *prefix, const char *text, const char *suffix, void *flag, char *out, size_t capacity, double *first_token_seconds);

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

#ifdef __cplusplus
}
#endif
#endif
