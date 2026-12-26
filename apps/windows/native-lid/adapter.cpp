#include "LanguageIdentificationRuntime.h"
#include "fasttext.h"
#include <cstring>
#include <memory>
#include <mutex>
#include <sstream>
#include <cstddef>

// Windows loads the exact managed, SHA-verified binary buffer (not an ANSI path).
class VerifiedModel final : public fasttext::FastText {
public:
    bool loadBuffer(const void* bytes, size_t count) {
        std::istringstream input(std::string(static_cast<const char*>(bytes), count), std::ios::binary);
        if (!checkModel(input)) return false;
        loadModel(input); return true;
    }
};
extern "C" int kat_language_detect_bytes(const void* bytes, size_t count, const char* text, KatLanguagePrediction* out) {
    if (!bytes || count != 938013 || !text || !out) return 0;
    *out = {};
    static std::mutex mutex;
    static std::unique_ptr<VerifiedModel> model;
    std::lock_guard<std::mutex> guard(mutex);
    try {
        if (!model) {
            auto candidate=std::make_unique<VerifiedModel>();
            if(!candidate->loadBuffer(bytes,count)) return 0;
            model=std::move(candidate);
        }
        std::istringstream input(text);
        std::vector<std::pair<fasttext::real,std::string>> prediction;
        if(!model->predictLine(input,prediction,2,0)||prediction.empty())return 0;
        auto copy=[](const std::string& value,char* destination) {
            const std::string prefix="__label__";
            if(value.compare(0,prefix.size(),prefix)!=0)return;
            const auto code=value.substr(prefix.size());
            if(code.size()<24)std::memcpy(destination,code.c_str(),code.size()+1);
        };
        copy(prediction[0].second,out->language);out->confidence=prediction[0].first;
        if(prediction.size()>1){copy(prediction[1].second,out->alternative);out->alternativeConfidence=prediction[1].first;}
        return out->language[0]!=0;
    } catch(...) {return 0;}
}
