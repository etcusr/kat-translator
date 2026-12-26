#include "whisper.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <cmath>

extern "C" const char *kat_whisper_version() { return whisper_version(); }
extern "C" whisper_context *kat_whisper_open(const wchar_t *path) noexcept {
    try {
        std::unique_ptr<FILE, decltype(&fclose)> file(_wfopen(path, L"rb"), fclose);
        if (!file) return nullptr;
        whisper_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
        auto params = whisper_context_default_params();
        params.use_gpu = false;
        whisper_model_loader loader {
            file.get(),
            [](void *f, void *out, size_t n) { return fread(out, 1, n, static_cast<FILE *>(f)); },
            [](void *f) { return feof(static_cast<FILE *>(f)) != 0; },
            [](void *) {}
        };
        return whisper_init_with_params(&loader, params);
    } catch (...) { return nullptr; }
}
extern "C" void kat_whisper_close(whisper_context *context) { if (context) whisper_free(context); }
extern "C" void kat_whisper_release(char *text) { free(text); }
static int run_whisper(whisper_context *context, const float *pcm, int count,
                               const char *language, int threads, ggml_abort_callback abort,
                               void *user, char **output,bool spelled,const char **detected=nullptr) noexcept {
    if (!output) return 1;
    *output = nullptr;
    if (detected) *detected = nullptr;
    if (!context || !pcm || count <= 0 || count > 120 * 16000 || !language ||
        (detected ? strcmp(language,"auto")!=0 : whisper_lang_id(language)<0) || !abort || threads < 1 || threads > 8) return 1;
    try {
        if (abort(user)) return 2;
        bool nonzero = false;
        for (int i=0; i<count; ++i) {
            if (!std::isfinite(pcm[i]) || pcm[i] < -1 || pcm[i] > 1) return 1;
            nonzero |= pcm[i] != 0;
        }
        // Digital silence is known empty; do not hallucinate text or apply an
        // amplitude cutoff to quiet speech.
        if (!nonzero) return 3;
        auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
        params.translate = false; params.no_context = true; params.detect_language = false;
        params.language = language; params.n_threads = threads;
        params.print_realtime = false; params.print_progress = false;
        params.print_timestamps = false; params.print_special = false;
        params.temperature = 0; params.temperature_inc = 0;
        params.abort_callback = abort; params.abort_callback_user_data = user;
        if(spelled){params.no_timestamps=true;params.max_tokens=256;params.suppress_regex=".*[0-9].*";}
        int rc = whisper_full(context, params, pcm, count);
        if (abort(user)) return 2;
        if (rc) return 1;
        std::string text;
        for (int i=0; i<whisper_full_n_segments(context); ++i) {
            const char *segment = whisper_full_get_segment_text(context, i);
            if (!segment) return 1;
            text += segment;
            if (text.size() > 400000) return 1;
        }
        if (text.empty()) return 3;
        // The pinned full() already reuses the language-detection encoder
        // result for its first transcription window. Do not run LID twice.
        const char *code = detected ? whisper_lang_str(whisper_full_lang_id(context)) : nullptr;
        if (detected && (!code || !*code)) return 1;
        *output = static_cast<char *>(malloc(text.size()+1));
        if (!*output) return 1;
        memcpy(*output, text.c_str(), text.size()+1);
        if (detected) *detected = code;
        return 0;
    } catch (...) { return 1; }
}

extern "C" int kat_whisper_run(whisper_context *context,const float *pcm,int count,const char *language,int threads,ggml_abort_callback abort,void *user,char **output) noexcept {
    return run_whisper(context,pcm,count,language,threads,abort,user,output,false);
}
extern "C" int kat_whisper_run_spelled(whisper_context *context,const float *pcm,int count,const char *language,int threads,ggml_abort_callback abort,void *user,char **output) noexcept {
    if(count>30*16000||!language||strcmp(language,"ru")!=0)return 1;return run_whisper(context,pcm,count,language,threads,abort,user,output,true);
}

extern "C" int kat_whisper_run_auto(whisper_context *context,const float *pcm,int count,int threads,ggml_abort_callback abort,void *user,char **output,const char **detected) noexcept {
    if(!detected)return 1;
    return run_whisper(context,pcm,count,"auto",threads,abort,user,output,false,detected);
}
