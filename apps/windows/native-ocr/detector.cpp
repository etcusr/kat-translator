#include "windows_ocr.h"
#include <windows.h>
#include <onnxruntime_cxx_api.h>
#include <array>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <vector>

extern "C" int ot_prepare_inference_privacy(void) {
    // Managed process environment is set before loading this DLL; also set
    // Win32 and this module's CRT environment before first ORT Env.
    static std::once_flag once;
    static bool ready=false;
    try {
        std::call_once(once,[] {
            ready=SetEnvironmentVariableW(L"ORT_DISABLE_TELEMETRY",L"1")!=0 &&
                _putenv_s("ORT_DISABLE_TELEMETRY","1")==0;
        });
    } catch (...) { return 0; }
    return ready ? 1 : 0;
}
extern "C" int kat_ocr_abi() { return 2; }
extern "C" const char *kat_ocr_version() { return OrtGetApiBase()->GetVersionString(); }

// Same shape/normalization contract as Kat Android mobile detector.
// No log containing model metadata, paths, pixels or OCR result.
extern "C" int kat_detect(const unsigned char *model,size_t size,const float *input,
    int width,int height,float *probability) noexcept {
    if (!model || size==0 || size>16*1024*1024 || !input || !probability ||
        width<32 || height<32 || width>960 || height>960 || width%32 || height%32 ||
        !ot_prepare_inference_privacy()) return 0;
    try {
        Ort::Env env(ORT_LOGGING_LEVEL_FATAL,"kat-ocr");
        env.DisableTelemetryEvents();
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(2);
        options.DisableCpuMemArena();
        Ort::Session session(env,model,size,options);
        Ort::AllocatorWithDefaultOptions allocator;
        auto iname=session.GetInputNameAllocated(0,allocator);
        auto oname=session.GetOutputNameAllocated(0,allocator);
        auto memory=Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,OrtMemTypeDefault);
        std::array<int64_t,4> dims{1,3,height,width};
        auto tensor=Ort::Value::CreateTensor<float>(memory,const_cast<float *>(input),
            size_t(3)*width*height,dims.data(),dims.size());
        const char *inputs[]{iname.get()},*outputs[]{oname.get()};
        auto result=session.Run(Ort::RunOptions{nullptr},inputs,&tensor,1,outputs,1);
        auto info=result[0].GetTensorTypeAndShapeInfo();
        if (info.GetElementType()!=ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
            info.GetShape()!=std::vector<int64_t>{1,1,height,width}) return 0;
        const float *data=result[0].GetTensorData<float>();
        for(int i=0;i<width*height;++i) {
            if (!std::isfinite(data[i])) return 0;
            probability[i]=data[i];
        }
        return 1;
    } catch (...) { return 0; }
}
