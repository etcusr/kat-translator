#!/usr/bin/env python3
"""Generate a fresh research-only CT2 bridge from the hash-pinned production source.
Requires explicit isolated output; does not compile, download or change production.
"""
from pathlib import Path
import argparse,hashlib,json,shutil
ROOT=Path(__file__).resolve().parents[3]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output-dir",type=Path,required=True)
args=parser.parse_args()
DEST=args.output_dir.resolve()
if not DEST.is_relative_to(ROOT/".build"):
    raise ValueError("Research source must be isolated under .build")
BASE=DEST.parent
if DEST.exists():raise FileExistsError("Fresh source directory required")
DEST.mkdir()
SRC=ROOT/"shared/native/OpusRuntime"
s=(SRC/"OpusRuntime.cpp").read_text()
if hashlib.sha256(s.encode()).hexdigest()!="eac4fd80974d89f5be9cb62ad0e83a5538f2a9da86ba1ea483bbae307925ec9e":
    raise ValueError("Production bridge source changed")
def replace(old,new):
    global s
    if s.count(old)!=1:raise ValueError("Source anchor missing or duplicated: "+old)
    s=s.replace(old,new)
replace('#include <vector>','#include <vector>\n#include <sstream>\n#include <ctranslate2/devices.h>\n#include <ctranslate2/types.h>')
replace('Direction *loaded = nullptr;','Direction *loaded = nullptr;\n    ctranslate2::Device device = ctranslate2::Device::CPU;\n    ctranslate2::ComputeType compute = ctranslate2::ComputeType::INT8_FLOAT32;\n    size_t load_count = 0;')
replace('ctranslate2::models::Model::load(selected.path, ctranslate2::Device::CPU, 0,\n                                                          ctranslate2::ComputeType::INT8_FLOAT32);','ctranslate2::models::Model::load(selected.path, context.device, 0, context.compute);')
replace('context.loaded = &selected;','context.loaded = &selected;\n            ++context.load_count;')
s+="""
// Research-only ABI. Explicit backend/precision, real load counters, batch entry.
// The original single-request ABI and default CPU/INT8 settings are retained.
extern "C" {
OT_OPUS_API void *ot_opus_research_load(const char *package, const char *device, const char *compute) {
    auto *raw=static_cast<Context *>(ot_opus_load(package));
    if (!raw) return nullptr;
    try {
        if (!device || !compute) throw std::invalid_argument("Missing device/compute type");
        if (std::string(device)=="cpu") raw->device=ctranslate2::Device::CPU;
#ifdef CT2_WITH_MPS
        else if (std::string(device)=="mps") raw->device=ctranslate2::Device::MPS;
#endif
        else throw std::invalid_argument("Unsupported or uncompiled explicit device");
        raw->compute=ctranslate2::str_to_compute_type(compute);
        return raw;
    } catch (const std::exception& e) { last_error=e.what(); delete raw; return nullptr; }
    catch (...) { last_error="Research load failure"; delete raw; return nullptr; }
}
OT_OPUS_API const char *ot_opus_research_info(void *raw) {
    static thread_local std::string info;
    if (!raw) {info="{}";return info.c_str();}
    auto& context=*static_cast<Context *>(raw);
    std::ostringstream stream;
    stream << "{\\"load_count\\":" << context.load_count
           << ",\\"loaded\\":" << (context.model?"true":"false")
           << ",\\"device\\":\\"" << ctranslate2::device_to_str(context.device)
           << "\\",\\"requested_compute_type\\":\\"" << ctranslate2::compute_type_to_str(context.compute)
           << "\\",\\"saved_compute_type\\":\\"" << (context.model?ctranslate2::compute_type_to_str(context.model->saved_compute_type()):"unloaded")
           << "\\",\\"effective_compute_type\\":\\"" << (context.model?ctranslate2::compute_type_to_str(context.model->effective_compute_type()):"unloaded")
           << "\\"}";
    info=stream.str();return info.c_str();
}
OT_OPUS_API int ot_opus_research_unload(void *raw) {
    if (!raw) return -1;
    auto& context=*static_cast<Context *>(raw);
    context.replica.reset();context.model.reset();context.loaded=nullptr;
    return 0;
}
OT_OPUS_API int ot_opus_research_batch(void *raw, const char *const *texts, int count,
                          const char *name, const char *marker, void *flag,
                          char **outputs, const size_t *capacities, int *codes,
                          int beam, int token_budget) {
    if (!raw||!texts||count<1||count>32||!name||!marker||!outputs||!capacities||!codes||
        (beam!=1&&beam!=3&&beam!=5)||token_budget<1||token_budget>4096) return -1;
    for(int i=0;i<count;++i) {
        codes[i]=-1;
        if(!texts[i]||!outputs[i]||capacities[i]<1)return -1;
        outputs[i][0]='\\0';
    }
    try {
        ScopedFlag cancellation(static_cast<std::atomic_bool *>(flag));
        kat_opus_check_cancel();
        auto& context=*static_cast<Context *>(raw);
        auto& selected=named(context,name);
        std::vector<std::vector<std::string>> inputs;
        size_t total=0;
        for(int i=0;i<count;++i) {
            inputs.push_back(encode(selected,texts[i],marker));
            total+=inputs.back().size();
            if(inputs.back().size()>480) {for(int j=0;j<count;++j)codes[j]=1;return 1;}
        }
        if(total>static_cast<size_t>(token_budget)) {for(int j=0;j<count;++j)codes[j]=1;return 1;}
        const int prepared=ot_opus_prepare_direction(raw,name,flag);
        if(prepared!=0)return prepared;
        ctranslate2::TranslationOptions options;
        options.beam_size=beam;options.max_input_length=0;
        options.max_decoding_length=512;options.return_end_token=true;
        const auto results=context.replica->translate(inputs,{},options);
        ctranslate2::synchronize_device(context.device,0);
        kat_opus_check_cancel();
        if(results.size()!=static_cast<size_t>(count))return -1;
        for(int i=0;i<count;++i) {
            if(results[i].hypotheses.empty())continue;
            auto tokens=results[i].hypotheses[0];
            if(tokens.empty()||tokens.back()!="</s>") {codes[i]=1;continue;}
            tokens.pop_back();
            std::string output;
            const auto status=selected.target.Decode(tokens,&output);
            if(!status.ok()||output.empty())continue;
            if(output.size()+1>capacities[i]) {codes[i]=1;continue;}
            std::memcpy(outputs[i],output.c_str(),output.size()+1);codes[i]=0;
        }
        return 0;
    } catch (const Cancelled&) {for(int i=0;i<count;++i)codes[i]=2;return 2;}
    catch (const std::exception& e) {last_error=e.what();return -1;}
    catch (...) {last_error="Research batch failure";return -1;}
}
}
"""
(DEST/"OpusRuntime.cpp").write_text(s)
for name in ["OpusRuntime.h","CMakeLists.txt"]:shutil.copy2(SRC/name,DEST/name)
with (DEST/"exports.txt").open("w") as f:
    f.write((SRC/"exports.txt").read_text())
    for name in ["load","info","unload","batch"]:f.write("\n_ot_opus_research_"+name+"\n")
manifest=dict(base_source_sha256=hashlib.sha256((SRC/"OpusRuntime.cpp").read_bytes()).hexdigest(),
              generated={p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in DEST.iterdir()})
(BASE/(DEST.name+"-source.json")).write_text(json.dumps(manifest,indent=2)+"\n")
print(json.dumps(manifest))
