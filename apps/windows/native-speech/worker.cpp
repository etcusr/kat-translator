#include "sherpa-c-api.h"
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <iterator>
#include <string>
#include <array>
#include <algorithm>
#include <cmath>

static std::string utf8(const wchar_t* text) {
    int length=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,-1,nullptr,0,nullptr,nullptr);
    if(length<=1)return {};
    std::string result(static_cast<size_t>(length),'\0');
    if(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,-1,result.data(),length,nullptr,nullptr)!=length)return {};
    result.pop_back();return result;
}
static constexpr uint32_t Ready=0x4b535031,Request=0x4b535232,Response=0x4b535231;
static bool read_bytes(void* data,size_t n){return std::fread(data,1,n,stdin)==n;}
static bool write_bytes(const void* data,size_t n){return std::fwrite(data,1,n,stdout)==n;}
static bool write_header(uint32_t count,uint32_t rate){uint32_t h[]={Response,count,rate};return write_bytes(h,sizeof(h));}
static bool known_language(const std::string& code){
    constexpr const char* values[]={"en","ko","ja","ar","bg","cs","da","de","el","es","et","fi","fr","hi","hr","hu","id","it","lt","lv","nl","pl","pt","ro","ru","sk","sl","sv","tr","uk","vi"};
    return std::any_of(std::begin(values),std::end(values),[&](const char* i){return code==i;});
}
int wmain(int argc,wchar_t**argv){
    // Parent sets the process environment before DLL loading. The worker
    // refuses inference if this privacy setting was not propagated.
    wchar_t privacy[8]{};
    if(GetEnvironmentVariableW(L"ORT_DISABLE_TELEMETRY",privacy,8)!=1||privacy[0]!=L'1')return 2;
    if(std::strcmp(SherpaOnnxGetVersionStr(),"1.13.8")!=0)return 3;
    if(argc==2&&std::wcscmp(argv[1],L"--probe")==0){std::puts(SherpaOnnxGetVersionStr());return 0;}
    if(argc!=2)return 4;
    std::string dir=utf8(argv[1]);if(dir.empty())return 4;
    // Private child-process protocol. No network listener, no text arguments,
    // no user text or generated audio files or logs.
    if(_setmode(_fileno(stdin),_O_BINARY)<0||_setmode(_fileno(stdout),_O_BINARY)<0)return 5;
    const char* files[]={"duration_predictor.int8.onnx","text_encoder.int8.onnx","vector_estimator.int8.onnx","vocoder.int8.onnx","tts.json","unicode_indexer.bin","voice.bin"};
    std::array<std::string,7> paths;
    for(size_t i=0;i<paths.size();i++)paths[i]=dir+"\\"+files[i];
    SherpaOnnxOfflineTtsConfig cfg={};
    cfg.model.supertonic.duration_predictor=paths[0].c_str();
    cfg.model.supertonic.text_encoder=paths[1].c_str();
    cfg.model.supertonic.vector_estimator=paths[2].c_str();
    cfg.model.supertonic.vocoder=paths[3].c_str();
    cfg.model.supertonic.tts_json=paths[4].c_str();
    cfg.model.supertonic.unicode_indexer=paths[5].c_str();
    cfg.model.supertonic.voice_style=paths[6].c_str();
    cfg.model.num_threads=2;cfg.model.provider="cpu";
    const auto* tts=SherpaOnnxCreateOfflineTts(&cfg);if(!tts)return 6;
    struct Free{const SherpaOnnxOfflineTts* t;~Free(){SherpaOnnxDestroyOfflineTts(t);}} cleanup{tts};
    if(!write_bytes(&Ready,sizeof(Ready))||std::fflush(stdout)!=0)return 7;
    while(true){
        uint32_t h[4]{};
        if(!read_bytes(h,sizeof(h)))return std::feof(stdin)?0:8;
        if(h[0]!=Request||h[1]==0||h[1]>8192||h[2]==0||h[2]>8||h[3]<750||h[3]>1500)return 8;
        std::string text(h[1],'\0'),language(h[2],'\0');
        if(!read_bytes(text.data(),text.size())||!read_bytes(language.data(),language.size())||text.find('\0')!=std::string::npos||!known_language(language))return 8;
        if(MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text.data(),static_cast<int>(text.size()),nullptr,0)<=0)return 8;
        std::string extra="{\"lang\":\""+language+"\"}";
        SherpaOnnxGenerationConfig generation={};
        generation.sid=0;generation.speed=h[3]/1000.0f;generation.num_steps=8;generation.extra=extra.c_str();
        // User explicitly requested the existing local speech feature. The app
        // accepts complete model output only; cancellation kills its own child.
        const auto* audio=SherpaOnnxOfflineTtsGenerateWithConfig(tts,text.c_str(),&generation,nullptr,nullptr);
        struct Audio{const SherpaOnnxGeneratedAudio* a;~Audio(){if(a)SherpaOnnxDestroyOfflineTtsGeneratedAudio(a);}} guard{audio};
        if(!audio||!audio->samples||audio->sample_rate<8000||audio->sample_rate>48000||audio->n<=0||audio->n>audio->sample_rate*120||
           !std::all_of(audio->samples,audio->samples+audio->n,[](float f){return std::isfinite(f)&&f>=-1.0f&&f<=1.0f;})){
            if(!write_header(0,0)||std::fflush(stdout)!=0)return 9;
            continue;
        }
        if(!write_header(static_cast<uint32_t>(audio->n),static_cast<uint32_t>(audio->sample_rate))||
           !write_bytes(audio->samples,static_cast<size_t>(audio->n)*sizeof(float))||std::fflush(stdout)!=0)return 9;
    }
}
