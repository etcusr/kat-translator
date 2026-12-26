// Windows SDK 10.0.26100 Desktop IDataTransferManagerInterop. No external
// service, clipboard reads or automatic sharing. The OS chooser owns targets.
#include <windows.h>
#include <shobjidl_core.h>
#include <roapi.h>
#include <shlwapi.h>
#include <shcore.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.System.Threading.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <appmodel.h>
#include <winrt/Windows.ApplicationModel.h>
#include <winrt/Windows.ApplicationModel.Activation.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.ShareTarget.h>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>
#include <chrono>
#include <cstdint>
#include <cstring>
using namespace winrt;
using namespace winrt::Windows::ApplicationModel::DataTransfer;
using namespace winrt::Windows::Storage::Streams;
using namespace winrt::Windows::Storage;
using namespace winrt::Windows::Foundation;
using namespace winrt::Windows::System::Threading;
// A virtual StorageFile has only a fixed display name. No app-created temp
// file, disk path, URL, text, or generated/resampled audio is exposed.
static uint32_t audio_u32(uint8_t const* p) noexcept {
    return uint32_t(p[0])|(uint32_t(p[1])<<8)|(uint32_t(p[2])<<16)|(uint32_t(p[3])<<24);
}
static uint16_t audio_u16(uint8_t const* p) noexcept{return uint16_t(p[0])|(uint16_t(p[1])<<8);}
static bool checked_audio(uint8_t const* p,uint32_t n,bool translated) noexcept {
    if(!p||n<46||n>44u+120u*48000u*2u||(n-44)%2||memcmp(p,"RIFF",4)||
       audio_u32(p+4)!=n-8||memcmp(p+8,"WAVEfmt ",8)||audio_u32(p+16)!=16||
       audio_u16(p+20)!=1||audio_u16(p+22)!=1||audio_u16(p+32)!=2||audio_u16(p+34)!=16||
       memcmp(p+36,"data",4)||audio_u32(p+40)!=n-44)return false;
    auto rate=audio_u32(p+24);return (translated?rate>=8000&&rate<=48000:rate==16000)&&audio_u32(p+28)==rate*2&&n-44<=rate*120u*2u;
}
struct AudioPayload {
    std::mutex lock;
    std::vector<uint8_t> bytes;
    const std::chrono::steady_clock::time_point deadline;
    const std::chrono::milliseconds ttl;
    ThreadPoolTimer expiry{nullptr};
    explicit AudioPayload(uint8_t const* p,uint32_t n,std::chrono::milliseconds duration=std::chrono::minutes(2)):
        bytes(p,p+n),deadline(std::chrono::steady_clock::now()+duration),ttl(duration){}
    ~AudioPayload(){try{if(expiry)expiry.Cancel();}catch(...){}clear();}
    void arm(std::shared_ptr<AudioPayload> const& self){
        std::weak_ptr<AudioPayload> weak=self;
        expiry=ThreadPoolTimer::CreateTimer([weak](auto const&){if(auto owner=weak.lock())owner->clear();},ttl);
    }
    void wipe_unlocked(){if(!bytes.empty())SecureZeroMemory(bytes.data(),bytes.size());std::vector<uint8_t>().swap(bytes);}
    void clear(){std::lock_guard guard(lock);wipe_unlocked();}
    bool cleared(){std::lock_guard guard(lock);return bytes.empty();}
    std::vector<uint8_t> take(){
        std::lock_guard guard(lock);std::vector<uint8_t> out;
        if(std::chrono::steady_clock::now()<=deadline)out.swap(bytes);
        else wipe_unlocked();
        return out;
    }
};
static fire_and_forget fill_audio(StreamedFileDataRequest request,std::shared_ptr<AudioPayload> payload){
    try{
        auto bytes=payload->take();
        if(bytes.empty()){request.FailAndClose(StreamedFileFailureMode::Incomplete);co_return;}
        struct Wipe{std::vector<uint8_t>& value;~Wipe(){SecureZeroMemory(value.data(),value.size());}} wipe{bytes};
        DataWriter writer(request);
        writer.WriteBytes(bytes);
        if(co_await writer.StoreAsync()!=bytes.size())throw hresult_error(E_FAIL);
        if(!(co_await writer.FlushAsync()))throw hresult_error(E_FAIL);
        writer.DetachStream();
        request.Close();
    }catch(...){try{request.FailAndClose(StreamedFileFailureMode::Incomplete);}catch(...){}}
}
static StorageFile audio_file(std::shared_ptr<AudioPayload> const& payload,bool translated){
    payload->arm(payload);
    auto operation=StorageFile::CreateStreamedFileAsync(translated?L"kat-translated-audio.wav":L"kat-original-recording.wav",
        [payload](StreamedFileDataRequest const& request){fill_audio(request,payload);},nullptr);
    if(operation.wait_for(std::chrono::seconds(5))!=AsyncStatus::Completed){operation.Cancel();throw hresult_error(E_FAIL);}
    return operation.GetResults();
}
struct PreparedAudio {
    agile_ref<StorageFile> file;
    std::shared_ptr<AudioPayload> payload;
    bool transferred=false;
    PreparedAudio(StorageFile const& f,std::shared_ptr<AudioPayload> p):file(f),payload(std::move(p)){}
    ~PreparedAudio(){if(!transferred)payload->clear();}
};
struct Pending {
    std::mutex lock;
    std::wstring text;
    RandomAccessStreamReference bitmap{nullptr};
    StorageFile audio{nullptr};
    std::shared_ptr<AudioPayload> audioPayload;
    explicit Pending(std::wstring v):text(std::move(v)){}
    explicit Pending(RandomAccessStreamReference v):bitmap(std::move(v)){}
    Pending(StorageFile const& v,std::shared_ptr<AudioPayload> p):audio(v),audioPayload(std::move(p)){}
    ~Pending(){clear();}
    void clear(){std::lock_guard guard(lock);text.clear();bitmap=nullptr;if(audioPayload)audioPayload->clear();audio=nullptr;audioPayload.reset();}
    std::wstring take(){std::lock_guard guard(lock);std::wstring value;value.swap(text);return value;}
    RandomAccessStreamReference takeBitmap(){std::lock_guard guard(lock);auto value=bitmap;bitmap=nullptr;return value;}
    std::pair<StorageFile,std::shared_ptr<AudioPayload>> takeAudio(){
        std::lock_guard guard(lock);auto value=audio;audio=nullptr;return{value,std::move(audioPayload)};
    }
};
static void prepare_text(DataPackage const& data,std::wstring const& value) {
    data.Properties().Title(L"Kat translator");
    data.SetText(hstring(value));
    data.RequestedOperation(DataPackageOperation::Copy);
}
// PNG stays entirely in memory. The documented IStream bridge avoids an
// asynchronous DataRequested timeout, temporary files, or a disk path leak.
static RandomAccessStreamReference bitmap_reference(uint8_t const* png,unsigned bytes) {
    constexpr uint8_t signature[]{137,80,78,71,13,10,26,10};
    if(!png||bytes<sizeof(signature)||bytes>32u*1024u*1024u||memcmp(png,signature,sizeof(signature))!=0)throw hresult_error(E_INVALIDARG);
    com_ptr<IStream> memory;memory.attach(SHCreateMemStream(png,bytes));
    if(!memory)throw hresult_error(E_OUTOFMEMORY);
    IRandomAccessStream stream{nullptr};
    check_hresult(CreateRandomAccessStreamOverStream(memory.get(),BSOS_DEFAULT,guid_of<IRandomAccessStream>(),put_abi(stream)));
    stream.Seek(0);
    return RandomAccessStreamReference::CreateFromStream(stream);
}
static void prepare_bitmap(DataPackage const& data,RandomAccessStreamReference const& value) {
    data.Properties().Title(L"Kat translation image");
    data.SetBitmap(value);
    data.RequestedOperation(DataPackageOperation::Copy);
}
static void prepare_audio(DataPackage const& data,StorageFile const& value){
    data.Properties().Title(L"Kat retained audio");
    data.SetStorageItems(single_threaded_vector<IStorageItem>(std::vector<IStorageItem>{value.as<IStorageItem>()}),true);
    data.RequestedOperation(DataPackageOperation::Copy);
}
struct Registration {
    DataTransferManager manager{nullptr};
    event_token token{};
    std::shared_ptr<Pending> pending;
};
static thread_local std::map<HWND,Registration> registrations;
static void revoke(HWND hwnd) noexcept {
    auto it=registrations.find(hwnd);
    if(it==registrations.end())return;
    it->second.pending->clear();
    try{it->second.manager.DataRequested(it->second.token);}catch(...){}
    registrations.erase(it);
}
extern "C" __declspec(dllexport) unsigned KatShareVersion() noexcept { return 3; }
extern "C" __declspec(dllexport) void KatShareClear(HWND hwnd) noexcept { revoke(hwnd); }
template<class Factory> static HRESULT share(HWND hwnd,Factory make_pending) noexcept {
    if(!IsWindow(hwnd)||GetWindowThreadProcessId(hwnd,nullptr)!=GetCurrentThreadId())return E_INVALIDARG;
    const HRESULT initialized=RoInitialize(RO_INIT_SINGLETHREADED);
    if(FAILED(initialized))return initialized;
    struct Init{~Init(){RoUninitialize();}} init;
    try{
        revoke(hwnd);
        auto factory=get_activation_factory<DataTransferManager,IDataTransferManagerInterop>();
        DataTransferManager manager{nullptr};
        check_hresult(factory->GetForWindow(hwnd,guid_of<DataTransferManager>(),put_abi(manager)));
        auto pending=make_pending();
        auto token=manager.DataRequested([pending](DataTransferManager const&,DataRequestedEventArgs const& args){
            try{
                auto [audio,payload]=pending->takeAudio();
                if(audio){try{prepare_audio(args.Request().Data(),audio);}catch(...){if(payload)payload->clear();throw;}return;}
                if(auto bitmap=pending->takeBitmap()){prepare_bitmap(args.Request().Data(),bitmap);return;}
                auto value=pending->take();
                if(value.empty()){args.Request().FailWithDisplayText(L"No current translation to share.");return;}
                prepare_text(args.Request().Data(),value);
            }catch(...){try{args.Request().FailWithDisplayText(L"Could not prepare translation.");}catch(...){}}
        });
        registrations.emplace(hwnd,Registration{manager,token,pending});
        check_hresult(factory->ShowShareUIForWindow(hwnd));
        return S_OK;
    }catch(...){auto result=to_hresult();revoke(hwnd);return result;}
}
extern "C" __declspec(dllexport) HRESULT KatShareText(HWND hwnd,wchar_t const* text,unsigned units) noexcept {
    if(!text||!units||units>200000)return E_INVALIDARG;
    return share(hwnd,[&]{return std::make_shared<Pending>(std::wstring(text,units));});
}
extern "C" __declspec(dllexport) HRESULT KatShareBitmap(HWND hwnd,uint8_t const* png,unsigned bytes) noexcept {
    return share(hwnd,[&]{return std::make_shared<Pending>(bitmap_reference(png,bytes));});
}
extern "C" __declspec(dllexport) HRESULT KatShareAudioPrepare(uint8_t const* wav,uint32_t bytes,int translated,void** out) noexcept {
    if(!out||(translated!=0&&translated!=1)||!checked_audio(wav,bytes,translated!=0))return E_INVALIDARG;
    *out=nullptr;auto initialized=RoInitialize(RO_INIT_MULTITHREADED);if(FAILED(initialized))return initialized;
    struct Init{~Init(){RoUninitialize();}} init;
    try{
        auto payload=std::make_shared<AudioPayload>(wav,bytes);
        try{
            auto file=audio_file(payload,translated!=0);
            *out=new PreparedAudio(file,payload);return S_OK;
        }catch(...){payload->clear();throw;}
    }catch(...){return to_hresult();}
}
extern "C" __declspec(dllexport) HRESULT KatShareAudio(HWND hwnd,void* prepared) noexcept {
    if(!prepared)return E_INVALIDARG;
    auto& p=*static_cast<PreparedAudio*>(prepared);
    if(p.transferred)return E_INVALIDARG;
    return share(hwnd,[&]{auto pending=std::make_shared<Pending>(p.file.get(),p.payload);p.transferred=true;return pending;});
}
extern "C" __declspec(dllexport) void KatShareAudioRelease(void* prepared) noexcept {delete static_cast<PreparedAudio*>(prepared);}

// Candidate only invoked by the distinct isolated package build. Read the
// platform activation once, early, with installed package identity. Never
// inspect ambient clipboard/screen/files/HTML, and no background registration.
using namespace winrt::Windows::ApplicationModel;
using namespace winrt::Windows::ApplicationModel::Activation;
using namespace winrt::Windows::ApplicationModel::DataTransfer::ShareTarget;
struct IncomingShare {
    agile_ref<ShareOperation> operation;
    bool read=false,finished=false;
    explicit IncomingShare(ShareOperation const& value):operation(value){}
};
extern "C" __declspec(dllexport) HRESULT KatShareTargetBegin(void** out) noexcept {
    if(!out)return E_INVALIDARG;
    *out=nullptr;UINT32 packageLength=0;
    auto packageState=GetCurrentPackageFullName(&packageLength,nullptr);
    if(packageState==APPMODEL_ERROR_NO_PACKAGE)return S_FALSE;
    if(packageState!=ERROR_INSUFFICIENT_BUFFER||packageLength==0||packageLength>4096)return E_FAIL;
    auto initialized=RoInitialize(RO_INIT_SINGLETHREADED);if(FAILED(initialized))return initialized;
    struct Init{~Init(){RoUninitialize();}} init;
    ShareOperation op{nullptr};
    try{
        auto args=AppInstance::GetActivatedEventArgs();
        if(!args||args.Kind()!=ActivationKind::ShareTarget)return S_FALSE;
        auto activated=args.try_as<IShareTargetActivatedEventArgs>();
        if(!activated)return E_INVALIDARG;
        op=activated.ShareOperation();if(!op)return E_INVALIDARG;
        op.ReportStarted();
        if(!op.Data().Contains(StandardDataFormats::Text())){op.ReportError(L"Kat accepts plain text only.");return E_INVALIDARG;}
        *out=new IncomingShare(op);return S_OK;
    }catch(...){if(op)try{op.ReportError(L"Could not receive shared text in Kat.");}catch(...){}return to_hresult();}
}
extern "C" __declspec(dllexport) HRESULT KatShareTargetRead(void* handle,wchar_t* text,uint32_t capacity,uint32_t* units) noexcept {
    if(!handle||!text||!units||capacity!=100000)return E_INVALIDARG;
    *units=0;auto& state=*static_cast<IncomingShare*>(handle);if(state.read||state.finished)return E_INVALIDARG;
    state.read=true;
    auto initialized=RoInitialize(RO_INIT_MULTITHREADED);if(FAILED(initialized))return initialized;
    struct Init{~Init(){RoUninitialize();}} init;
    try{
        auto op=state.operation.get();auto request=op.Data().GetTextAsync();
        if(request.wait_for(std::chrono::seconds(10))!=AsyncStatus::Completed){request.Cancel();return HRESULT_FROM_WIN32(ERROR_TIMEOUT);}
        auto value=request.GetResults();
        if(value.empty()||value.size()>capacity||std::wstring_view(value.c_str(),value.size()).find(L'\0')!=std::wstring_view::npos)return E_INVALIDARG;
        memcpy(text,value.c_str(),value.size()*sizeof(wchar_t));*units=value.size();op.ReportDataRetrieved();
        return S_OK;
    }catch(...){return to_hresult();}
}
extern "C" __declspec(dllexport) HRESULT KatShareTargetFinish(void* handle,int accepted) noexcept {
    if(!handle||(accepted!=0&&accepted!=1))return E_INVALIDARG;
    std::unique_ptr<IncomingShare> state(static_cast<IncomingShare*>(handle));
    auto initialized=RoInitialize(RO_INIT_SINGLETHREADED);if(FAILED(initialized))return initialized;
    struct Init{~Init(){RoUninitialize();}} init;
    try{
        if(state->finished)return E_INVALIDARG;
        state->finished=true;auto op=state->operation.get();
        if(accepted==1&&state->read)op.ReportCompleted();
        else op.ReportError(L"Kat could not open this shared text for review.");
        return S_OK;
    }catch(...){return to_hresult();}
}



#ifdef KAT_SHARE_TEST
// Runs only in the separate SDK test executable, never built into the app DLL.
// Actual WinRT DataPackage text representation, no external receiver or share UI.
#include <fstream>
#include <iostream>
#include <iterator>
int wmain(int argc,wchar_t** argv) {
    if(argc<2||argc>4)return 2;
    try {
        init_apartment(apartment_type::multi_threaded);
        std::ifstream input(argv[1],std::ios::binary);
        std::string bytes((std::istreambuf_iterator<char>(input)),{});
        if(bytes.size()<80||bytes.size()>200000)return 3;
        auto article=to_hstring(bytes);
        auto exact=[](hstring const& text){
            Pending snapshot(std::wstring(text.c_str(),text.size()));
            auto value=snapshot.take();
            if(value.empty()||!snapshot.take().empty())throw hresult_error(E_FAIL);
            DataPackage data;
            prepare_text(data,value);
            auto view=data.GetView();
            if(!view.Contains(StandardDataFormats::Text())||
               view.GetTextAsync().get()!=text||
               data.RequestedOperation()!=DataPackageOperation::Copy||
               data.Properties().Title()!=L"Kat translator")throw hresult_error(E_FAIL);
        };
        exact(article);
        exact(L"New result: \u0422\u0435\u043a\u0441\u0442\r\n\r\n\U0001F30D");
        Pending dismissed(L"previous");
        dismissed.clear();
        if(!dismissed.take().empty())return 4;
        std::cout<<"SHARE_DATAPACKAGE_PASS real article exact UTF-16, Unicode replacement, single-use/cancel; local WinRT roundtrip only.\n";
        if(argc>=3){
            std::ifstream inputImage(argv[2],std::ios::binary);
            std::vector<uint8_t> png((std::istreambuf_iterator<char>(inputImage)),{});
            auto bitmap=bitmap_reference(png.data(),static_cast<unsigned>(png.size()));
            Pending image(bitmap);auto selected=image.takeBitmap();
            if(!selected||image.takeBitmap())return 6;
            DataPackage data;prepare_bitmap(data,selected);
            auto view=data.GetView();if(!view.Contains(StandardDataFormats::Bitmap())||view.Contains(StandardDataFormats::Text()))return 7;
            auto opened=view.GetBitmapAsync().get().OpenReadAsync().get();
            if(opened.Size()!=png.size())return 8;
            DataReader reader(opened);if(reader.LoadAsync(static_cast<uint32_t>(png.size())).get()!=png.size())return 9;
            std::vector<uint8_t> read(png.size());reader.ReadBytes(read);if(read!=png)return 10;
            Pending cleared(bitmap);cleared.clear();if(cleared.takeBitmap())return 11;
            std::cout<<"SHARE_BITMAP_DATAPACKAGE_PASS exact existing PNG bytes, no text, in-memory snapshot/cancel.\n";
        }
        if(argc==4){
            std::ifstream inputWav(argv[3],std::ios::binary);
            std::vector<uint8_t> wav((std::istreambuf_iterator<char>(inputWav)),{});
            if(!checked_audio(wav.data(),static_cast<uint32_t>(wav.size()),true))return 12;
            auto bad=wav;bad[24]=0;bad[25]=0;
            if(checked_audio(bad.data(),static_cast<uint32_t>(bad.size()),true)||checked_audio(wav.data(),static_cast<uint32_t>(wav.size()-1),true))return 13;
            for(bool translated:{false,true}){
                if(!checked_audio(wav.data(),static_cast<uint32_t>(wav.size()),translated)){if(!translated)continue;return 14;}
                auto payload=std::make_shared<AudioPayload>(wav.data(),static_cast<uint32_t>(wav.size()));
                auto file=audio_file(payload,translated);
                Pending pending(file,payload);auto [selected,owner]=pending.takeAudio();
                if(!selected||!owner||pending.takeAudio().first)return 15;
                DataPackage data;prepare_audio(data,selected);auto view=data.GetView();
                if(!view.Contains(StandardDataFormats::StorageItems())||view.Contains(StandardDataFormats::Text())||view.Contains(StandardDataFormats::Bitmap())||data.RequestedOperation()!=DataPackageOperation::Copy)return 16;
                auto items=view.GetStorageItemsAsync().get();if(items.Size()!=1)return 17;
                auto item=items.GetAt(0).as<StorageFile>();
                if(item.Name()!=(translated?L"kat-translated-audio.wav":L"kat-original-recording.wav"))return 18;
                auto stream=item.OpenReadAsync().get();if(stream.Size()!=wav.size())return 19;
                DataReader reader(stream);if(reader.LoadAsync(static_cast<uint32_t>(wav.size())).get()!=wav.size())return 20;
                std::vector<uint8_t> read(wav.size());reader.ReadBytes(read);reader.Close();if(read!=wav||!payload->take().empty())return 21;
            }
            auto discarded=std::make_shared<AudioPayload>(wav.data(),static_cast<uint32_t>(wav.size()));
            Pending canceled(audio_file(discarded,true),discarded);canceled.clear();
            if(canceled.takeAudio().first||!discarded->take().empty())return 22;
            auto expired=std::make_shared<AudioPayload>(wav.data(),static_cast<uint32_t>(wav.size()),std::chrono::milliseconds(30));
            expired->arm(expired);Sleep(150);if(!expired->cleared())return 23;
            std::cout<<"SHARE_AUDIO_DATAPACKAGE_PASS exact virtual WAV storage item, fixed filename, copy/read-only, no text/bitmap, bounds and dismissal; local receiver only.\n";
        }
        return 0;
    } catch(...) {return 5;}
}
#endif
