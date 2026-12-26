#include "tinyasr.h"
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <cmath>
#include <algorithm>
#include <vector>
#include <string>
#include <memory>

static constexpr uint32_t Hello=0x4b544931,Ready=0x4b544f31,Request=0x4b545232,Result=0x4b545231;
static constexpr uint32_t MaxModel=50*1024*1024,MaxVad=3*1024*1024,MaxSamples=120*16000+9600,MaxBlock=1024*1024,MaxResult=4*1024*1024;
static bool read_bytes(void* data,size_t n){return std::fread(data,1,n,stdin)==n;}
static bool write_bytes(const void* data,size_t n){return std::fwrite(data,1,n,stdout)==n;}
static bool reply(uint32_t size){uint32_t h[]={Result,size};return write_bytes(h,sizeof(h));}
int wmain(int argc,wchar_t**argv){
    if(tinyasr_version()!=10)return 2;
    if(argc==2&&std::wcscmp(argv[1],L"--probe")==0){std::puts("TinyASR ABI 10");return 0;}
    if(argc!=1||_setmode(_fileno(stdin),_O_BINARY)<0||_setmode(_fileno(stdout),_O_BINARY)<0)return 3;
    // Private parent-child pipe. Exact compressed model and VAD SHA are checked
    // by the parent before bounded decompression and transfer. No disk audio,
    // paths, speech text logs, account data or network listener.
    uint32_t h[3]{};if(!read_bytes(h,sizeof(h))||h[0]!=Hello||!h[1]||h[1]>MaxModel||!h[2]||h[2]>MaxVad)return 4;
    std::vector<uint8_t> asr(h[1]),vad(h[2]);
    if(!read_bytes(asr.data(),asr.size())||!read_bytes(vad.data(),vad.size()))return 4;
    char error[512]{};auto *raw=tinyasr_load(asr.data(),asr.size(),vad.data(),vad.size(),error,sizeof(error));
    if(!raw)return 5;std::unique_ptr<tinyasr_models,decltype(&tinyasr_free)> model(raw,tinyasr_free);
    std::vector<uint8_t>().swap(asr);std::vector<uint8_t>().swap(vad);
    tinyasr_set_threads(model.get(),2);
    if(!write_bytes(&Ready,sizeof(Ready))||std::fflush(stdout)!=0)return 6;
    while(true){
        uint32_t request[4]{};
        if(!read_bytes(request,sizeof(request)))return std::feof(stdin)?0:7;
        if(request[0]!=Request||!request[1]||request[1]>32||!request[2]||request[2]>MaxSamples||(request[3]!=3&&request[3]!=4))return 7;
        std::string lang(request[1],'\0');std::vector<float> pcm(request[2]);
        if(!read_bytes(lang.data(),lang.size())||!read_bytes(pcm.data(),pcm.size()*sizeof(float)))return 7;
        if(lang.find('\0')!=std::string::npos||!std::all_of(pcm.begin(),pcm.end(),[](float f){return std::isfinite(f)&&f>=-1.0f&&f<=1.0f;}))return 7;
        auto *fileRaw=tinyasr_file_new(model.get(),lang.c_str(),request[3],error,sizeof(error));if(!fileRaw)return 8;
        std::unique_ptr<tinyasr_file,decltype(&tinyasr_file_free)> file(fileRaw,tinyasr_file_free);
        // Keep v10 accepted whole-file → finish → drain; incremental onset
        // segmentation was rejected elsewhere. No guess or language fallback.
        tinyasr_file_push(file.get(),pcm.data(),pcm.size());tinyasr_file_finish(file.get());
        const char* actual=tinyasr_file_lang(file.get());if(!actual||std::strcmp(actual,lang.c_str())!=0)return 8;
        size_t total=0;
        while(const char* block=tinyasr_file_next(file.get())){
            size_t n=strnlen(block,MaxBlock+1);if(!n||n>MaxBlock||(total+=n)>MaxResult)return 9;
            if(!reply(static_cast<uint32_t>(n))||!write_bytes(block,n)||std::fflush(stdout)!=0)return 9;
        }
        if(!reply(0)||std::fflush(stdout)!=0)return 9;
    }
}
