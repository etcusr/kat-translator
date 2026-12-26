#include "sherpa-c-api.h"
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <algorithm>
#include <cmath>
#include <string>
#include <vector>
#include <memory>

static std::string utf8(const wchar_t* text){
    int n=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,-1,nullptr,0,nullptr,nullptr);
    if(n<=1)return {};
    std::string s(size_t(n),'\0');
    if(WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,text,-1,s.data(),n,nullptr,nullptr)!=n)return {};
    s.pop_back();return s;
}
static constexpr uint32_t Ready=0x4b4e4d31,Request=0x4b4e4d32,Result=0x4b4e4d33;
static bool read_bytes(void* data,size_t n){return std::fread(data,1,n,stdin)==n;}
static bool write_bytes(const void* data,size_t n){return std::fwrite(data,1,n,stdout)==n;}
static bool send(uint32_t final,uint32_t overlap,const char* text){
    const size_t n=text?strnlen(text,400001):0;
    if(n>400000)return false;
    const uint32_t h[]={Result,final,overlap,uint32_t(n)};
    return write_bytes(h,sizeof(h))&&(!n||write_bytes(text,n))&&std::fflush(stdout)==0;
}
struct Slice{size_t start,end;bool overlap;};
static std::vector<Slice> partition(const std::vector<float>&pcm,const char* vad_path){
    constexpr size_t rate=16000,window=512,maximum=30*rate;
    if(pcm.size()<=maximum)return {{0,pcm.size(),false}};
    SherpaOnnxVadModelConfig v{};
    v.silero_vad.model=vad_path;v.silero_vad.threshold=.5f;v.silero_vad.min_silence_duration=.032f;
    v.silero_vad.min_speech_duration=.064f;v.silero_vad.window_size=512;v.silero_vad.max_speech_duration=300;
    v.sample_rate=16000;v.num_threads=1;v.provider="cpu";
    std::unique_ptr<const SherpaOnnxVoiceActivityDetector,decltype(&SherpaOnnxDestroyVoiceActivityDetector)> vad(SherpaOnnxCreateVoiceActivityDetector(&v,31),SherpaOnnxDestroyVoiceActivityDetector);
    if(!vad)return {};
    std::vector<size_t> pauses;size_t quiet=SIZE_MAX;
    const size_t count=(pcm.size()+window-1)/window;
    for(size_t i=0;i<=count;i++){
        bool speech=false;
        if(i<count){
            size_t start=i*window;
            SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad.get(),pcm.data()+start,int32_t(std::min(window,pcm.size()-start)));
            speech=SherpaOnnxVoiceActivityDetectorDetected(vad.get())||!SherpaOnnxVoiceActivityDetectorEmpty(vad.get());
            while(!SherpaOnnxVoiceActivityDetectorEmpty(vad.get()))SherpaOnnxVoiceActivityDetectorPop(vad.get());
        }
        if(!speech&&quiet==SIZE_MAX)quiet=i;
        if(speech&&quiet!=SIZE_MAX){if(quiet>0&&i-quiet>=11)pauses.push_back(std::min((quiet+i)*window/2,pcm.size()));quiet=SIZE_MAX;}
    }
    std::vector<Slice> slices;size_t start=0;bool overlap=false;
    while(start<pcm.size()){
        size_t end=std::min(pcm.size(),start+maximum);bool found=false;
        for(size_t p:pauses)if(p>=start+15*rate&&p<=end&&p<pcm.size()-3*rate){end=p;found=true;break;}
        slices.push_back({start,end,overlap});if(end==pcm.size())break;
        overlap=!found;start=overlap?end-rate/2:end;
    }
    return slices;
}
// Dedicated opt-in recording VAD, not an ASR session. Only fixed 512-sample
// frames on private stdio; no file/recording/path protocol or network.
static int recording_vad(const wchar_t* model){
    std::string path=utf8(model);if(path.empty()||_setmode(_fileno(stdin),_O_BINARY)<0||_setmode(_fileno(stdout),_O_BINARY)<0)return 5;
    SherpaOnnxVadModelConfig v{};
    v.silero_vad.model=path.c_str();v.silero_vad.threshold=.5f;v.silero_vad.min_silence_duration=.032f;
    v.silero_vad.min_speech_duration=.064f;v.silero_vad.window_size=512;v.silero_vad.max_speech_duration=300;
    v.sample_rate=16000;v.num_threads=1;v.provider="cpu";
    std::unique_ptr<const SherpaOnnxVoiceActivityDetector,decltype(&SherpaOnnxDestroyVoiceActivityDetector)> vad(SherpaOnnxCreateVoiceActivityDetector(&v,31),SherpaOnnxDestroyVoiceActivityDetector);
    if(!vad)return 6;
    uint32_t ready=0x4b564431;if(!write_bytes(&ready,4)||std::fflush(stdout)!=0)return 7;
    while(true){
        float pcm[512];if(!read_bytes(pcm,sizeof(pcm)))return std::feof(stdin)?0:8;
        if(!std::all_of(pcm,pcm+512,[](float x){return std::isfinite(x)&&x>=-1.f&&x<=1.f;}))return 8;
        SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad.get(),pcm,512);
        uint32_t speech=SherpaOnnxVoiceActivityDetectorDetected(vad.get())!=0?1u:0u;
        while(!SherpaOnnxVoiceActivityDetectorEmpty(vad.get()))SherpaOnnxVoiceActivityDetectorPop(vad.get());
        if(!write_bytes(&speech,4)||std::fflush(stdout)!=0)return 9;
    }
}
int wmain(int argc,wchar_t**argv){
    wchar_t privacy[8]{};
    if(GetEnvironmentVariableW(L"ORT_DISABLE_TELEMETRY",privacy,8)!=1||privacy[0]!=L'1')return 2;
    if(std::strcmp(SherpaOnnxGetVersionStr(),"1.13.8")!=0)return 3;
    if(argc==3&&std::wcscmp(argv[1],L"--recording-vad")==0)return recording_vad(argv[2]);
    if(argc==2&&std::wcscmp(argv[1],L"--probe")==0){std::puts(SherpaOnnxGetVersionStr());return 0;}
    if(argc!=4)return 4;
    std::string dir=utf8(argv[1]),family=utf8(argv[2]),vad_path=utf8(argv[3]);
    if(dir.empty()||vad_path.empty()||(family!="gigaam"&&family!="parakeet"))return 4;
    if(_setmode(_fileno(stdin),_O_BINARY)<0||_setmode(_fileno(stdout),_O_BINARY)<0)return 5;
    bool p=family=="parakeet";
    std::string enc=dir+"\\encoder.int8.onnx",dec=dir+(p?"\\decoder.int8.onnx":"\\decoder.onnx"),join=dir+(p?"\\joiner.int8.onnx":"\\joiner.onnx"),tokens=dir+"\\tokens.txt";
    SherpaOnnxOfflineRecognizerConfig config{};
    config.feat_config.sample_rate=16000;config.feat_config.feature_dim=80;
    config.model_config.transducer.encoder=enc.c_str();config.model_config.transducer.decoder=dec.c_str();config.model_config.transducer.joiner=join.c_str();
    config.model_config.tokens=tokens.c_str();config.model_config.num_threads=2;config.model_config.provider="cpu";config.model_config.model_type="nemo_transducer";config.decoding_method="greedy_search";
    std::unique_ptr<const SherpaOnnxOfflineRecognizer,decltype(&SherpaOnnxDestroyOfflineRecognizer)> engine(SherpaOnnxCreateOfflineRecognizer(&config),SherpaOnnxDestroyOfflineRecognizer);
    if(!engine)return 6;
    if(!write_bytes(&Ready,sizeof(Ready))||std::fflush(stdout)!=0)return 7;
    while(true){
        uint32_t h[2]{};if(!read_bytes(h,sizeof(h)))return std::feof(stdin)?0:8;
        if(h[0]!=Request||h[1]==0||h[1]>120*16000)return 8;
        std::vector<float> pcm(h[1]);if(!read_bytes(pcm.data(),pcm.size()*sizeof(float))||!std::all_of(pcm.begin(),pcm.end(),[](float f){return std::isfinite(f)&&f>=-1.f&&f<=1.f;}))return 8;
        auto slices=partition(pcm,vad_path.c_str());if(slices.empty()||slices.size()>9)return 9;
        for(const auto&slice:slices){
            std::unique_ptr<const SherpaOnnxOfflineStream,decltype(&SherpaOnnxDestroyOfflineStream)> stream(SherpaOnnxCreateOfflineStream(engine.get()),SherpaOnnxDestroyOfflineStream);
            if(!stream)return 9;
            SherpaOnnxAcceptWaveformOffline(stream.get(),16000,pcm.data()+slice.start,int32_t(slice.end-slice.start));
            SherpaOnnxDecodeOfflineStream(engine.get(),stream.get());
            std::unique_ptr<const SherpaOnnxOfflineRecognizerResult,decltype(&SherpaOnnxDestroyOfflineRecognizerResult)> result(SherpaOnnxGetOfflineStreamResult(stream.get()),SherpaOnnxDestroyOfflineRecognizerResult);
            if(!result||!send(0,slice.overlap?1:0,result->text))return 9;
        }
        if(!send(1,0,nullptr))return 9;
    }
}
