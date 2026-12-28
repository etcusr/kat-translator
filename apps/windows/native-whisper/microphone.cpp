#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <wrl/client.h>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <chrono>
#include <memory>
#include <algorithm>

using Microsoft::WRL::ComPtr;
namespace {
using Control = int (*)(void *); // 0 continue, 1 stop/keep, 2 discard
using Started = void (*)(void *);
using Frames = void (*)(void *, const float *, int);
struct ComScope {
    HRESULT status=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    ~ComScope() { if (SUCCEEDED(status)) CoUninitialize(); }
};
struct EndCapture {
    IAudioClient *client;
    ~EndCapture() { if(client) client->Stop(); }
};
int error(HRESULT code) {
    return code == E_ACCESSDENIED ? 4 : 5;
}
void close_event(void *h) { if (h) CloseHandle(h); }
}

// Actual WASAPI microphone; not loopback, not a monitor of the default render
// endpoint. Only called following explicit Record action. All COM references
// and capture buffers are released on this same worker thread.
static int capture_default(Control control, Started started, Frames frame, void *user,
    int seconds,float **output, int *count) noexcept {
    if (!control || !started || !output || !count || seconds<30 || seconds>1800) return 5;
    const int maximum=seconds*16000;
    *output=nullptr; *count=0;
    int initial=control(user);
    if (initial != 0) return initial == 2 ? 2 : 3; // no device access
    try {
        ComScope com;
        if (FAILED(com.status)) return error(com.status);
        ComPtr<IMMDeviceEnumerator> enumerator;
        HRESULT hr=CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,
            IID_PPV_ARGS(enumerator.GetAddressOf()));
        if (FAILED(hr)) return error(hr);
        ComPtr<IMMDevice> device;
        hr=enumerator->GetDefaultAudioEndpoint(eCapture,eCommunications,device.GetAddressOf());
        if (FAILED(hr)) return error(hr);
        if (control(user)!=0) return control(user)==2 ? 2 : 3;
        ComPtr<IAudioClient> client;
        hr=device->Activate(__uuidof(IAudioClient),CLSCTX_INPROC_SERVER,nullptr,
            reinterpret_cast<void **>(client.GetAddressOf()));
        if (FAILED(hr)) return error(hr);
        WAVEFORMATEX format{};
        format.wFormatTag=WAVE_FORMAT_PCM; format.nChannels=1;
        format.nSamplesPerSec=16000; format.wBitsPerSample=16;
        format.nBlockAlign=2; format.nAvgBytesPerSec=32000;
        hr=client->Initialize(AUDCLNT_SHAREMODE_SHARED,
            AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
            0,0,&format,nullptr);
        if (FAILED(hr)) return error(hr);
        std::unique_ptr<void,decltype(&close_event)> event(CreateEventW(nullptr,FALSE,FALSE,nullptr),close_event);
        if (!event) return 5;
        hr=client->SetEventHandle(event.get());
        if (FAILED(hr)) return error(hr);
        ComPtr<IAudioCaptureClient> capture;
        hr=client->GetService(IID_PPV_ARGS(capture.GetAddressOf()));
        if (FAILED(hr)) return error(hr);
        if (control(user)!=0) return control(user)==2 ? 2 : 3;
        hr=client->Start();
        if (FAILED(hr)) return error(hr);
        EndCapture stop{client.Get()}; // Stop even on cancellation/errors
        started(user);
        std::vector<float> pcm;
        bool limit=false, finish=false;
        auto began=std::chrono::steady_clock::now();
        auto lastPacket=began;
        while (!finish) {
            const int action=control(user);
            if (action==2) return 2;
            if (action==1) break;
            auto now=std::chrono::steady_clock::now();
            if (now-began>=std::chrono::seconds(seconds)) { limit=true; break; }
            if (now-lastPacket>=std::chrono::seconds(5)) return 5;
            if (WaitForSingleObject(event.get(),50)==WAIT_FAILED) return 5;
            UINT32 packet=0;
            hr=capture->GetNextPacketSize(&packet);
            if (FAILED(hr)) return error(hr);
            while (packet) {
                if (control(user)==2) return 2;
                BYTE *bytes=nullptr;
                UINT32 frames=0; DWORD flags=0;
                hr=capture->GetBuffer(&bytes,&frames,&flags,nullptr,nullptr);
                if (FAILED(hr)) return error(hr);
                // Discontinuity or device error means no trustworthy recording;
                // do not silently fill missing audio. First-packet flag may be
                // normal stream-start marker (no prior frames).
                if ((flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY) && !pcm.empty()) {
                    capture->ReleaseBuffer(frames); return 5;
                }
                const bool silent=(flags & AUDCLNT_BUFFERFLAGS_SILENT)!=0;
                if (!silent && !bytes) { capture->ReleaseBuffer(frames); return 5; }
                unsigned take=static_cast<unsigned>((std::min)(size_t(frames),size_t(maximum)-pcm.size()));
                const auto previous=pcm.size();
                try {
                    pcm.resize(previous+take);
                    if (!silent)
                        for (unsigned i=0;i<take;++i) {
                            int16_t v=0; memcpy(&v,bytes+2*i,2); pcm[previous+i]=v/32768.f;
                        }
                } catch (...) { capture->ReleaseBuffer(frames); return 5; }
                hr=capture->ReleaseBuffer(frames);
                if (FAILED(hr)) return error(hr);
                if(frame&&take)frame(user,pcm.data()+previous,int(take));
                lastPacket=std::chrono::steady_clock::now();
                if (pcm.size()>=maximum) { limit=true; finish=true; break; }
                if (control(user)==1) { finish=true; break; }
                if (control(user)==2) return 2;
                hr=capture->GetNextPacketSize(&packet);
                if (FAILED(hr)) return error(hr);
            }
        }
        // Close before handing the final recording back to the caller.
        hr=client->Stop();
        if (FAILED(hr)) return error(hr);
        stop.client=nullptr;
        if (control(user)==2) return 2;
        if (pcm.empty()) return 3;
        float *result=static_cast<float *>(malloc(pcm.size()*sizeof(float)));
        if (!result) return 5;
        memcpy(result,pcm.data(),pcm.size()*sizeof(float));
        *count=static_cast<int>(pcm.size()); *output=result;
        return limit ? 6 : 0;
    } catch (...) { return 5; }
}

// Legacy ABI remains capped at two minutes. New application-owned entry point
// provides a bounded local frame observer for exact Silero recording silence.
extern "C" int kat_capture_default(Control control,Started started,void *user,float **output,int *count) noexcept {
    return capture_default(control,started,nullptr,user,120,output,count);
}
extern "C" int kat_capture_default_ex(Control control,Started started,Frames frame,void *user,int seconds,float **output,int *count) noexcept {
    if(!frame)return 5;return capture_default(control,started,frame,user,seconds,output,count);
}
