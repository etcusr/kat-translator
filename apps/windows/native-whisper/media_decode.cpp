#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <shlwapi.h>
#include <wrl/client.h>
#include <vector>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <cmath>

using Microsoft::WRL::ComPtr;
using Abort = bool (*)(void *);
namespace {
constexpr int max_input = 64 * 1024 * 1024;
constexpr int max_samples = 120 * 16000;
struct ComScope {
    HRESULT status = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~ComScope() { if (SUCCEEDED(status)) CoUninitialize(); }
};
struct MfScope {
    HRESULT status = MFStartup(MF_VERSION, MFSTARTUP_LITE);
    ~MfScope() { if (SUCCEEDED(status)) MFShutdown(); }
};
bool exact_pcm(IMFMediaType *type) {
    GUID major{}, subtype{};
    UINT32 rate=0, channels=0, bits=0, align=0;
    return SUCCEEDED(type->GetGUID(MF_MT_MAJOR_TYPE,&major)) && major == MFMediaType_Audio &&
        SUCCEEDED(type->GetGUID(MF_MT_SUBTYPE,&subtype)) && subtype == MFAudioFormat_PCM &&
        SUCCEEDED(type->GetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND,&rate)) && rate == 16000 &&
        SUCCEEDED(type->GetUINT32(MF_MT_AUDIO_NUM_CHANNELS,&channels)) && channels == 1 &&
        SUCCEEDED(type->GetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE,&bits)) && bits == 16 &&
        SUCCEEDED(type->GetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT,&align)) && align == 2;
}
}

// The decoder accepts only a bounded memory buffer, never a path/URL, and
// outputs verified mono 16 kHz PCM. No capture device, temporary file or network.
extern "C" int kat_media_decode(const unsigned char *data, int length, int format,
    Abort abort, void *user, float **output, int *count) noexcept {
    if (!output || !count) return 1;
    *output = nullptr; *count = 0;
    if (!data || length <= 0 || length > max_input || !abort || format < 1 || format > 3) return 1;
    if (abort(user)) return 2;
    try {
        ComScope com;
        if (FAILED(com.status)) return 1;
        MfScope mf;
        if (FAILED(mf.status)) return 1;
        ComPtr<IStream> memory;
        memory.Attach(SHCreateMemStream(data, static_cast<UINT>(length)));
        if (!memory) return 1;
        ComPtr<IMFByteStream> bytes;
        if (FAILED(MFCreateMFByteStreamOnStream(memory.Get(), bytes.GetAddressOf()))) return 1;
        ComPtr<IMFAttributes> attrs;
        if (FAILED(bytes.As(&attrs))) return 1;
        const wchar_t *mime = format == 1 ? L"audio/wav" : format == 2 ? L"audio/mpeg" : L"audio/mp4";
        if (FAILED(attrs->SetString(MF_BYTESTREAM_CONTENT_TYPE,mime))) return 1;
        ComPtr<IMFSourceReader> reader;
        if (FAILED(MFCreateSourceReaderFromByteStream(bytes.Get(),nullptr,reader.GetAddressOf())) ||
            FAILED(reader->SetStreamSelection(MF_SOURCE_READER_ALL_STREAMS,FALSE)) ||
            FAILED(reader->SetStreamSelection(MF_SOURCE_READER_FIRST_AUDIO_STREAM,TRUE))) return 1;
        ComPtr<IMFMediaType> out;
        if (FAILED(MFCreateMediaType(out.GetAddressOf())) ||
            FAILED(out->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Audio)) ||
            FAILED(out->SetGUID(MF_MT_SUBTYPE,MFAudioFormat_PCM)) ||
            FAILED(out->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS,1)) ||
            FAILED(out->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND,16000)) ||
            FAILED(out->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE,16)) ||
            FAILED(out->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT,2)) ||
            FAILED(out->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND,32000)) ||
            FAILED(reader->SetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM,nullptr,out.Get()))) return 1;
        ComPtr<IMFMediaType> current;
        if (FAILED(reader->GetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM,current.GetAddressOf())) ||
            !exact_pcm(current.Get())) return 1;
        // A declared duration can reject overlong inputs early, but output size
        // is independently bounded (metadata may be missing or false).
        PROPVARIANT duration{};
        if (SUCCEEDED(reader->GetPresentationAttribute(MF_SOURCE_READER_MEDIASOURCE,MF_PD_DURATION,&duration))) {
            const bool over = duration.vt == VT_UI8 && duration.uhVal.QuadPart > 120ULL * 10000000;
            PropVariantClear(&duration);
            if (over) return 3;
        }
        std::vector<float> pcm;
        for (int iterations = 0; iterations < 100000; ++iterations) {
            if (abort(user)) return 2;
            DWORD flags=0;
            LONGLONG timestamp=0;
            ComPtr<IMFSample> sample;
            if (FAILED(reader->ReadSample(MF_SOURCE_READER_FIRST_AUDIO_STREAM,0,nullptr,&flags,&timestamp,sample.GetAddressOf())) ||
                (flags & MF_SOURCE_READERF_ERROR)) return 1;
            if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
                current.Reset();
                if (FAILED(reader->GetCurrentMediaType(MF_SOURCE_READER_FIRST_AUDIO_STREAM,current.GetAddressOf())) ||
                    !exact_pcm(current.Get())) return 1;
            }
            // Stream gaps are unsupported at this milestone: do not invent
            // silence or collapse gaps; reject instead.
            if (flags & MF_SOURCE_READERF_STREAMTICK) return 1;
            if (sample) {
                ComPtr<IMFMediaBuffer> buffer;
                if (FAILED(sample->ConvertToContiguousBuffer(buffer.GetAddressOf()))) return 1;
                BYTE *p=nullptr; DWORD n=0;
                if (FAILED(buffer->Lock(&p,nullptr,&n))) return 1;
                if (n % 2 || n/2 > max_samples - pcm.size()) { buffer->Unlock(); return 3; }
                try {
                    const auto previous = pcm.size();
                    pcm.resize(previous + n/2);
                    for (DWORD i=0;i<n/2;++i) {
                        int16_t v=0;
                        memcpy(&v,p+i*2,2);
                        pcm[previous+i] = v/32768.f;
                    }
                } catch (...) { buffer->Unlock(); return 1; }
                if (FAILED(buffer->Unlock())) return 1;
            }
            if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
                if (abort(user)) return 2;
                if (pcm.empty()) return 1;
                auto *result=static_cast<float *>(malloc(pcm.size()*sizeof(float)));
                if (!result) return 1;
                memcpy(result,pcm.data(),pcm.size()*sizeof(float));
                *count=static_cast<int>(pcm.size()); *output=result;
                return 0;
            }
        }
        return 3;
    } catch (...) { return 1; }
}
extern "C" void kat_media_release(float *pcm) { free(pcm); }
