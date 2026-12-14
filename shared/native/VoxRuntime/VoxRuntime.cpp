// Keep the fork's llama/ggml symbols private. Swift owns the copied result (free).
#include "voxnexus-mt.h"
#include <cstdlib>
#include <cstring>

extern "C" voxnexus_mt_context *kat_vox_load(const char *path, int metal) {
    auto params = voxnexus_mt_default_params();
    params.n_gpu_layers = metal ? -1 : 0;
    voxnexus_mt_context *ctx = nullptr;
    return voxnexus_mt_init(path, &params, &ctx) == VOXNEXUS_MT_OK ? ctx : nullptr;
}

extern "C" void kat_vox_free(voxnexus_mt_context *ctx) { voxnexus_mt_free(ctx); }
extern "C" void kat_vox_cancel(voxnexus_mt_context *ctx) { voxnexus_mt_cancel(ctx); }

extern "C" int kat_vox_translate(voxnexus_mt_context *ctx, const char *text, const char *from,
                                 const char *to, char **copy, double *first) {
    *copy = nullptr;
    voxnexus_mt_result result{};
    auto rc = voxnexus_mt_translate(ctx, text, from, to, &result);
    if (rc == VOXNEXUS_MT_OK) {
        if (result.truncated) {
            rc = VOXNEXUS_MT_ERROR_INPUT_TOO_LONG;
        } else if (result.text && result.text[0] && (*copy = strdup(result.text))) {
            *first = result.t_first_token_ms / 1000.0;
        } else {
            rc = VOXNEXUS_MT_ERROR_INFERENCE;
        }
    }
    voxnexus_mt_result_free(&result);
    return static_cast<int>(rc);
}
