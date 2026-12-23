// Local opt-in QVAC ABI. All model/route verification belongs to the caller.
#include <parakeet/engine.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>

struct KatPsy2 {
    std::mutex run;
    std::unique_ptr<parakeet::Engine> engine;
    std::atomic<bool> cancelled{false};
    bool armed=false;
    int profile;
};

extern "C" int kat_psy2_abi_version() noexcept { return 2; }
extern "C" void* kat_psy2_load(const char* path, int profile) noexcept {
    try {
        if (!path || (profile != 0 && profile != 1)) return nullptr;
        parakeet::EngineOptions o;
        o.model_gguf_path=path; o.n_threads=4; o.prewarm=false;
        o.backend=profile==0?"metal":"cpu";
        o.coreml.use=profile==0?parakeet::CoremlOptions::Use::off:parakeet::CoremlOptions::Use::require;
        o.coreml.generate=parakeet::CoremlOptions::Generate::never;
        o.coreml.wait=parakeet::CoremlOptions::Wait::construct;
        o.coreml.compute_units="cpu_and_ane";
        auto h=std::make_unique<KatPsy2>(); h->profile=profile;
        h->engine=std::make_unique<parakeet::Engine>(o);
        if (profile==1 && (!h->engine->encoder_on_coreml() || h->engine->encoder_backend()!="coreml-ane-split4")) return nullptr;
        if (profile==0 && h->engine->backend_name().find("Metal")==std::string::npos && h->engine->backend_name().find("MTL")!=0) return nullptr;
        return h.release();
    } catch (...) { return nullptr; }
}
// Caller holds its lifetime lock while arming and publishing the request.
// Cancel may occur at any later instant, including before run enters Engine.
extern "C" int kat_psy2_begin(void* ptr) noexcept {
    if (!ptr) return -1;
    auto& h=*static_cast<KatPsy2*>(ptr);
    std::unique_lock<std::mutex> guard(h.run,std::try_to_lock);
    if (!guard.owns_lock() || h.armed) return -2;
    h.cancelled.store(false);
    h.engine->reset_cancel();
    h.armed=true;
    return 0;
}
extern "C" int kat_psy2_run(void* ptr,const float* pcm,int count,char* out,size_t cap) noexcept {
    if (out && cap) out[0]=0;
    if (!ptr || !out || cap==0) return -1;
    auto& h=*static_cast<KatPsy2*>(ptr);
    std::unique_lock<std::mutex> guard(h.run,std::try_to_lock);
    if (!guard.owns_lock()) return -2;
    if (!h.armed) return -2;
    h.armed=false;
    try {
        if (h.cancelled.load()) return 2;
        if (!pcm || count<=0 || count>16000*180 ||
            !std::all_of(pcm,pcm+count,[](float x){return std::isfinite(x);})) return -1;
        if (h.cancelled.load()) return 2;
        auto r=h.engine->transcribe_samples_prepared(pcm,count,16000);
        if (h.cancelled.load()) return 2;
        if (h.profile==1 && (!r.encoder_used_coreml || r.encoder_backend!="coreml-ane-split4" || r.decoder_used_coreml)) return -1;
        if (h.profile==0 && (r.encoder_used_coreml || r.encoder_backend!="ggml" || r.decoder_used_coreml)) return -1;
        if (r.text.empty()) return -1;
        if (r.text.size()>=cap) return 1;
        std::memcpy(out,r.text.c_str(),r.text.size()+1);
        if(h.cancelled.load()){out[0]=0;return 2;}
        return 0;
    } catch (...) { out[0]=0; return h.cancelled.load()?2:-1; }
}
extern "C" void kat_psy2_cancel(void* ptr) noexcept {
    if(!ptr)return;
    auto& h=*static_cast<KatPsy2*>(ptr);
    h.cancelled.store(true);
    h.engine->cancel();
}
extern "C" void kat_psy2_free(void* ptr) noexcept {
    // All callers must be joined before destroying the handle.
    delete static_cast<KatPsy2*>(ptr);
}
