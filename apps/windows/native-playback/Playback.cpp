// Windows SDK 10.0.26100. An explicit, local canonical PCM WAV in memory.
// No URI, system media controls, playback list, persisted file or network.
#include <windows.h>
#include <roapi.h>
#include <shlwapi.h>
#include <shcore.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <atomic>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
using namespace winrt;
using namespace winrt::Windows::Storage::Streams;
using namespace winrt::Windows::Media::Core;
using namespace winrt::Windows::Media::Playback;

static uint32_t u32(uint8_t const* p) noexcept {
    return uint32_t(p[0])|(uint32_t(p[1])<<8)|(uint32_t(p[2])<<16)|(uint32_t(p[3])<<24);
}
static uint16_t u16(uint8_t const* p) noexcept {return uint16_t(p[0])|(uint16_t(p[1])<<8);}
static bool validate(uint8_t const* p,uint32_t n) noexcept {
    if(!p||n<46||n>44u+1800u*16000u*2u||(n-44)%2||memcmp(p,"RIFF",4)||
       u32(p+4)!=n-8||memcmp(p+8,"WAVEfmt ",8)||u32(p+16)!=16||
       u16(p+20)!=1||u16(p+22)!=1||u16(p+32)!=2||u16(p+34)!=16||
       memcmp(p+36,"data",4)||u32(p+40)!=n-44)return false;
    auto rate=u32(p+24);return rate>=8000&&rate<=48000&&u32(p+28)==rate*2&&
        n-44<=rate*(rate==16000u?1800u:120u)*2u;
}
static IRandomAccessStream memory_stream(uint8_t const* p,uint32_t n){
    if(!validate(p,n))throw hresult_error(E_INVALIDARG);
    com_ptr<IStream> raw;raw.attach(SHCreateMemStream(p,n));
    if(!raw)throw hresult_error(E_OUTOFMEMORY);
    IRandomAccessStream stream{nullptr};
    check_hresult(CreateRandomAccessStreamOverStream(raw.get(),BSOS_DEFAULT,guid_of<IRandomAccessStream>(),put_abi(stream)));
    stream.Seek(0);return stream;
}
static constexpr double rates[]{1.0,1.25,1.5,2.0};
struct Events{std::atomic<int> state{0};}; // opening, opened, ended, failed
struct Playback {
    IRandomAccessStream stream{nullptr};
    MediaSource source{nullptr};
    MediaPlayer player{nullptr};
    event_token opened{},ended{},failed{};
    bool onOpened=false,onEnded=false,onFailed=false;
    std::shared_ptr<Events> events=std::make_shared<Events>();
    ~Playback() noexcept {
        if(player){
            try{if(onOpened)player.MediaOpened(opened);}catch(...){}
            try{if(onEnded)player.MediaEnded(ended);}catch(...){}
            try{if(onFailed)player.MediaFailed(failed);}catch(...){}
            try{player.Pause();}catch(...){}
            try{player.Source(nullptr);}catch(...){}
            try{player.Close();}catch(...){}
            player=nullptr;
        }
        try{if(source)source.Close();}catch(...){}
        source=nullptr;
        try{if(stream)stream.Close();}catch(...){}
        stream=nullptr;
    }
};
extern "C" __declspec(dllexport) uint32_t KatPlaybackVersion() noexcept {return 1;}
static HRESULT open_playback(uint8_t const* p,uint32_t n,void** out,bool silent) noexcept {
    if(!out||!validate(p,n))return E_INVALIDARG;
    *out=nullptr;
    auto initialized=RoInitialize(RO_INIT_MULTITHREADED);
    if(FAILED(initialized))return initialized;
    try{
        auto playback=std::make_unique<Playback>();
        playback->stream=memory_stream(p,n);
        playback->source=MediaSource::CreateFromStream(playback->stream,L"audio/wav");
        playback->player=MediaPlayer();
        playback->player.AutoPlay(false);
        if(silent){playback->player.IsMuted(true);if(!playback->player.IsMuted())throw hresult_error(E_FAIL);}
        playback->player.CommandManager().IsEnabled(false);
        playback->player.SystemMediaTransportControls().IsEnabled(false);
        auto events=playback->events;
        playback->opened=playback->player.MediaOpened([events](auto const&,auto const&){
            int opening=0;events->state.compare_exchange_strong(opening,1);
        });playback->onOpened=true;
        playback->ended=playback->player.MediaEnded([events](auto const&,auto const&){
            int opened=1;events->state.compare_exchange_strong(opened,2);
        });playback->onEnded=true;
        playback->failed=playback->player.MediaFailed([events](auto const&,auto const&){events->state.store(3);});playback->onFailed=true;
        playback->player.Source(playback->source);
        *out=playback.release();return S_OK;
    }catch(...){auto result=to_hresult();RoUninitialize();return result;}
}
extern "C" __declspec(dllexport) HRESULT KatPlaybackOpen(uint8_t const* p,uint32_t n,void** out) noexcept {return open_playback(p,n,out,false);}
extern "C" __declspec(dllexport) HRESULT KatPlaybackStatus(void* owner,int* state,uint32_t* caps,int64_t* position) noexcept {
    if(!owner||!state||!caps||!position)return E_INVALIDARG;
    try{
        auto& p=*static_cast<Playback*>(owner);
        *state=p.events->state.load();*caps=0;*position=0;
        if(*state==1){
            auto session=p.player.PlaybackSession();
            for(unsigned i=0;i<4;i++)if(session.IsSupportedPlaybackRateRange(rates[i],rates[i]))*caps|=1u<<i;
            if(session.CanPause())*caps|=16u;
            *position=session.Position().count();
        }
        return S_OK;
    }catch(...){return to_hresult();}
}
extern "C" __declspec(dllexport) HRESULT KatPlaybackPlay(void* owner,int play) noexcept {
    if(!owner)return E_INVALIDARG;
    try{auto& p=*static_cast<Playback*>(owner);
        if(p.events->state.load()!=1)return E_ILLEGAL_METHOD_CALL;
        if(play)p.player.Play();
        else {if(!p.player.PlaybackSession().CanPause())return E_NOTIMPL;p.player.Pause();}
        return S_OK;
    }catch(...){return to_hresult();}
}
extern "C" __declspec(dllexport) HRESULT KatPlaybackRate(void* owner,int index) noexcept {
    if(!owner||index<0||index>=4)return E_INVALIDARG;
    try{auto& p=*static_cast<Playback*>(owner);
        if(p.events->state.load()!=1)return E_ILLEGAL_METHOD_CALL;
        auto session=p.player.PlaybackSession();
        if(!session.IsSupportedPlaybackRateRange(rates[index],rates[index]))return E_NOTIMPL;
        session.PlaybackRate(rates[index]);return std::abs(session.PlaybackRate()-rates[index])<0.001?S_OK:E_FAIL;
    }catch(...){return to_hresult();}
}
extern "C" __declspec(dllexport) void KatPlaybackClose(void* owner) noexcept {
    if(!owner)return;
    delete static_cast<Playback*>(owner);RoUninitialize();
}
#ifdef KAT_PLAYBACK_TEST
// Native probe deliberately does NOT create MediaPlayer or call Play.
#include <fstream>
#include <iostream>
#include <vector>
int wmain(int argc,wchar_t** argv){
    if(argc!=2)return 2;
    try{
        init_apartment(apartment_type::multi_threaded);
        std::ifstream input(argv[1],std::ios::binary);
        std::vector<uint8_t> bytes((std::istreambuf_iterator<char>(input)),{});
        if(!validate(bytes.data(),static_cast<uint32_t>(bytes.size())))return 3;
        auto damage=bytes;damage[24]=0;damage[25]=0;
        if(validate(damage.data(),static_cast<uint32_t>(damage.size()))||validate(bytes.data(),static_cast<uint32_t>(bytes.size()-1)))return 4;
        auto stream=memory_stream(bytes.data(),static_cast<uint32_t>(bytes.size()));
        if(stream.Size()!=bytes.size())return 5;
        DataReader reader(stream.GetInputStreamAt(0));
        if(reader.LoadAsync(static_cast<uint32_t>(bytes.size())).get()!=bytes.size())return 6;
        std::vector<uint8_t> actual(bytes.size());reader.ReadBytes(actual);reader.Close();
        if(actual!=bytes)return 7;
        auto source=MediaSource::CreateFromStream(stream,L"audio/wav");
        if(!source)return 8;
        source.Close();stream.Close();
        std::cout<<"PLAYBACK_MEMORY_SOURCE_PASS exact native WinRT WAV stream and MediaSource creation; no MediaPlayer, no output endpoint.\n";
        return 0;
    }catch(...){return 9;}
}
#endif

#ifdef KAT_PLAYBACK_TIMED_TEST
// Actual native player clock, isolated player mute AND digital silence. No
// system volume changes, no microphone, no audible waveform.
#include <chrono>
#include <iostream>
#include <thread>
#include <vector>
int wmain(){
    constexpr uint32_t rate=16000,seconds=8,bytes=rate*seconds*2;
    std::vector<uint8_t> wave(44+bytes,0);
    auto put=[&](size_t o,uint32_t x){for(int i=0;i<4;i++)wave[o+i]=uint8_t(x>>(8*i));};
    memcpy(wave.data(),"RIFF",4);put(4,uint32_t(wave.size()-8));memcpy(wave.data()+8,"WAVEfmt ",8);put(16,16);
    wave[20]=1;wave[22]=1;put(24,rate);put(28,rate*2);wave[32]=2;wave[34]=16;memcpy(wave.data()+36,"data",4);put(40,bytes);
    auto run=[&](int speed)->double{
        void* owner=nullptr;if(FAILED(open_playback(wave.data(),uint32_t(wave.size()),&owner,true))||!owner)return -1;
        std::unique_ptr<void,decltype(&KatPlaybackClose)> guard(owner,KatPlaybackClose);
        using clock=std::chrono::steady_clock;auto opened=clock::now();
        int state=0;uint32_t caps=0;int64_t pos=0;
        while(state==0&&clock::now()-opened<std::chrono::seconds(15)){
            if(FAILED(KatPlaybackStatus(owner,&state,&caps,&pos)))return -2;
            std::this_thread::sleep_for(std::chrono::milliseconds(15));
        }
        if(state!=1||(caps&(1u<<speed))==0||FAILED(KatPlaybackRate(owner,speed)))return -3;
        auto& p=*static_cast<Playback*>(owner);if(!p.player.IsMuted())return -4;
        auto start=clock::now();if(FAILED(KatPlaybackPlay(owner,1)))return -5;
        int64_t maxPosition=0;
        do{
            if(FAILED(KatPlaybackStatus(owner,&state,&caps,&pos)))return -6;
            maxPosition=(std::max)(maxPosition,pos);
            if(state==3||clock::now()-start>std::chrono::seconds(20))return -7;
            std::this_thread::sleep_for(std::chrono::milliseconds(15));
        }while(state!=2);
        if(maxPosition<60000000)return -8; // actual clock traversed >=6 seconds
        return std::chrono::duration<double>(clock::now()-start).count();
    };
    double normal=run(0),twice=run(3);
    std::cout<<"PLAYBACK_TIMED_SILENT_NATIVE normal_s="<<normal<<" double_s="<<twice<<" ratio="<<(normal/twice)<<std::endl;
    if(normal<7||normal>11||twice<3.2||twice>6||normal/twice<1.6||normal/twice>2.4)return 10;
    std::cout<<"PLAYBACK_TIMED_SILENT_NATIVE_PASS exact 8s local zero PCM, individually muted players, actual 1x and 2x clock."<<std::endl;return 0;
}
#endif
