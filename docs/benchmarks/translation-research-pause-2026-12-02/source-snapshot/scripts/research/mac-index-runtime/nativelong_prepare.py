#!/usr/bin/env python3
"""Prepare a separate NativeLong MTP0/greedy document bridge; never compile or load it."""
import argparse, hashlib, json, os, platform, shutil, subprocess
from pathlib import Path
import nativelong_profile as profile
ROOT=Path(__file__).resolve().parents[3]
PIN="d81235049384534c167caea52b85a694f6103d14"
DEFAULT_FROZEN=ROOT/".build/translation-continuation-2026-12-01/frozen-llama-d812-inputs"
EXTRA_HEADER=r"""
// Isolated NativeLong research ABI. No production/source/iOS ABI modifications.
// probe: [ctx,prompt cap,output cap,MTP depth,vocab size,train ctx,threads,GPU layers,FA]
// diag: [last sampled,stop token,sampled count,decoded count,prompt tokens,output budget,limit reason,stop profile]
// stop profile: 1=official EOS248044/248046 (default), 0=native GGUF EOG (control).
int ot_mt_nativelong_probe(void *, int *, size_t);
int ot_mt_nativelong_diagnostics(void *, int *, size_t);
int ot_mt_nativelong_stop_profile(void *, int);
int ot_mt_nativelong_eog_tokens(void *, int *, size_t);
int ot_mt_nativelong_token_text(void *, int, char *, size_t);
int ot_mt_nativelong_chat_template(void *, char *, size_t);
"""
FIELDS=r"""
    std::mutex nl_run_mutex;
    int nl_stop_profile = 1;
    int nl_threads = 0, nl_gpu_layers = 0, nl_flash = 0;
    int nl_diag[8] = {-1,-1,0,0,0,0,0,1};
"""
EXTRA_CPP=r"""
extern "C" int ot_mt_nativelong_probe(void *handle, int *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        const auto *vocab = llama_model_get_vocab(e->model);
        const int values[] = {static_cast<int>(llama_n_ctx_seq(e->ctx)),4096,4096,0,
            llama_vocab_n_tokens(vocab),llama_model_n_ctx_train(e->model),
            e->nl_threads,e->nl_gpu_layers,e->nl_flash};
        if (out && capacity >= 9) std::copy(values,values+9,out);
        return 9;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_nativelong_diagnostics(void *handle, int *out, size_t capacity) {
    if (!handle) return -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> lock(e->nl_run_mutex,std::try_to_lock);
        if (!lock.owns_lock()) return -2;
        if (out && capacity >= 8) std::copy(e->nl_diag,e->nl_diag+8,out);
        return 8;
    } catch (...) { return -1; }
}
extern "C" int ot_mt_nativelong_stop_profile(void *handle,int value) {
    if (!handle || (value != 0 && value != 1)) return -1;
    auto *e = static_cast<Engine *>(handle);
    std::unique_lock<std::mutex> lock(e->nl_run_mutex,std::try_to_lock);
    if (!lock.owns_lock()) return 3;
    e->nl_stop_profile=value;
    return 0;
}
extern "C" int ot_mt_nativelong_eog_tokens(void *handle,int *out,size_t capacity) {
    if (!handle) return -1;
    try {
        const auto *v=llama_model_get_vocab(static_cast<Engine *>(handle)->model);
        std::vector<int> ids;
        for (int i=0;i<llama_vocab_n_tokens(v);++i) if(llama_vocab_is_eog(v,i)) ids.push_back(i);
        if(out && capacity>=ids.size()) std::copy(ids.begin(),ids.end(),out);
        return static_cast<int>(ids.size());
    } catch (...) { return -1; }
}
extern "C" int ot_mt_nativelong_token_text(void *handle,int id,char *out,size_t capacity) {
    if (!handle) return -1;
    const auto *v=llama_model_get_vocab(static_cast<Engine *>(handle)->model);
    if (id<0 || id>=llama_vocab_n_tokens(v)) return -1;
    const char *text=llama_vocab_get_text(v,id);
    if(!text) return -1;
    const size_t n=std::strlen(text);
    if(out && capacity>n) std::memcpy(out,text,n+1);
    return static_cast<int>(n);
}
extern "C" int ot_mt_nativelong_chat_template(void *handle,char *out,size_t capacity) {
    if(!handle) return -1;
    const char *text=llama_model_chat_template(static_cast<Engine *>(handle)->model,nullptr);
    if(!text) return -1;
    const size_t n=std::strlen(text);
    if(out && capacity>n) std::memcpy(out,text,n+1);
    return static_cast<int>(n);
}
"""
BUILD=r'''#!/usr/bin/env python3
"""Explicit future build only; root reserves the heavy-work window."""
import hashlib,json,os,platform,subprocess
from pathlib import Path
def sha(p):
    h=hashlib.sha256()
    with Path(p).open("rb") as f:
        while b:=f.read(1024*1024):h.update(b)
    return h.hexdigest()
out=Path(__file__).resolve().parent
m=json.loads((out/"manifest.json").read_text())
assert platform.system()=="Darwin" and platform.machine()=="arm64"
assert subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()=="Apple M1 Max"
for row in m["inputs"]+m["generated"]:
    p=Path(row["path"])
    assert p.stat().st_size==row["bytes"] and sha(p)==row["sha256"],str(p)
lib=Path(m["library"]);assert not lib.exists(),"Do not overwrite a retained native bridge"
env=dict(os.environ);env["DEVELOPER_DIR"]=m["developer_dir"]
answer=subprocess.run(m["compile_argv"],env=env,cwd=m["root"])
assert answer.returncode==0,answer.returncode
with (out/"build-receipt.json").open("x") as f:
    json.dump({"status":"compiled","library":str(lib),"sha256":sha(lib),
        "bytes":lib.stat().st_size,"manifest_sha256":sha(out/"manifest.json"),
        "argv":m["compile_argv"]},f,indent=2);f.write("\n")
'''
def require(ok,message):profile.require(ok,message)
def once(text,old,new):
    require(text.count(old)==1,"Frozen native source anchor missing/ambiguous: "+old[:100])
    return text.replace(old,new,1)
def source(text):
    text='#ifdef KAT_IOS_MTP\n#error NativeLong research bridge requires MTP0\n#endif\n'+text
    text=once(text,"struct Engine {\n","struct Engine {\n"+FIELDS)
    text=once(text,"auto mp = llama_model_default_params(); mp.n_gpu_layers = gpu_layers;",
        "auto mp = llama_model_default_params(); mp.n_gpu_layers = gpu_layers; mp.load_mtp = false;\n"
        "        e->nl_threads=threads; e->nl_gpu_layers=gpu_layers; e->nl_flash=flash_attention;")
    text=once(text,"cp.n_ctx = 2048;","cp.n_ctx = 8192;")
    old="""    out[0] = 0; *first = -1;
    if (abort_run(flag)) return 2;
    try {
#ifdef __ANDROID__
        KatProfile profile;
#endif
        auto *e = static_cast<Engine *>(handle); const auto *vocab = llama_model_get_vocab(e->model);
"""
    new="""    out[0] = 0; *first = -1;
    try {
        auto *e = static_cast<Engine *>(handle);
        std::unique_lock<std::mutex> research_lock(e->nl_run_mutex,std::try_to_lock);
        if (!research_lock.owns_lock()) return 3;
        const int reset[] = {-1,-1,0,0,0,0,0,e->nl_stop_profile};
        std::copy(reset,reset+8,e->nl_diag); e->publish({});
        if (abort_run(flag)) return 2;
#ifdef __ANDROID__
        KatProfile profile;
#endif
        const auto *vocab = llama_model_get_vocab(e->model);
"""
    text=once(text,old,new)
    text=once(text,"auto tokens = prompt(e, prefix, text, suffix); if (tokens.empty() || tokens.size() > 1536) return 1;",
        "auto tokens = prompt(e, prefix, text, suffix); e->nl_diag[4]=static_cast<int>(tokens.size());\n"
        "        if (tokens.empty() || tokens.size() > 4096) { e->nl_diag[6]=1; return 1; }")
    text=once(text,"if (tokens.size() >= context_capacity) return 1;",
        "if (tokens.size() >= context_capacity) { e->nl_diag[6]=2; return 1; }")
    text=once(text,"const size_t output_budget = context_capacity - tokens.size();",
        "const size_t output_budget = std::min<size_t>(4096,context_capacity - tokens.size());\n"
        "        e->nl_diag[5]=static_cast<int>(output_budget);")
    text=once(text,"            llama_token token = llama_sampler_sample(sampler, e->ctx, -1);\n",
        "            llama_token token = llama_sampler_sample(sampler, e->ctx, -1);\n"
        "            e->nl_diag[0]=token; ++e->nl_diag[2];\n")
    text=once(text,"            if (llama_vocab_is_eog(vocab, token)) {",
        "            if (e->nl_stop_profile == 1 ? (token == 248044 || token == 248046) : llama_vocab_is_eog(vocab, token)) {\n"
        "                e->nl_diag[1]=token;")
    text=once(text,"if (i == output_budget) return 1;",
        "if (i == output_budget) { e->nl_diag[6]=3; return 1; }")
    text=once(text,"if (result.size() + 1 > capacity) return 1;",
        "if (result.size() + 1 > capacity) { e->nl_diag[6]=4; return 1; }")
    text=once(text,"            KAT_MARK(\"decode_submit\");","            ++e->nl_diag[3];\n            KAT_MARK(\"decode_submit\");")
    return text+"\n"+EXTRA_CPP
def prepare(a):
    require(platform.system()=="Darwin" and platform.machine()=="arm64","M1 Max only")
    brand=subprocess.check_output(["sysctl","-n","machdep.cpu.brand_string"],text=True).strip()
    require(brand=="Apple M1 Max","Wrong host "+brand)
    out=a.output.resolve();require(out.is_relative_to(ROOT/".build") and not out.exists(),"Fresh .build directory required")
    frozen=a.frozen.resolve();fm=json.loads((frozen/"manifest.json").read_text())
    require(fm["status"]=="completed" and fm["llama_revision"]==PIN,"Wrong frozen llama identity")
    records=[]
    for row in fm["records"]:
        p=frozen/row["frozen"];require(p.stat().st_size==row["bytes"] and profile.sha(p)==row["sha256"],"Frozen input changed "+str(p))
        records.append(profile.artifact(p))
    vendor=frozen/"tree/Dependencies/vendor/llama.cpp";native=frozen/"tree/shared/native/TranslationRuntime"
    prepared=source((native/"TranslationRuntime.cpp").read_text())
    header=once((native/"TranslationRuntime.h").read_text(),'#ifdef __cplusplus\n}\n#endif\n#endif',
        EXTRA_HEADER+'\n#ifdef __cplusplus\n}\n#endif\n#endif')
    names=["ot_mt_nativelong_probe","ot_mt_nativelong_diagnostics","ot_mt_nativelong_stop_profile",
        "ot_mt_nativelong_eog_tokens","ot_mt_nativelong_token_text","ot_mt_nativelong_chat_template"]
    exports=(native/"exports.txt").read_text().rstrip()+"\n"+"".join("_"+x+"\n" for x in names)
    if "_ot_mt_tokens\n" not in exports:exports+="_ot_mt_tokens\n"
    sdk=a.sdk.resolve();require(sdk.is_dir(),"Pass an existing macOS SDK; preparation does not invoke Xcode")
    build=frozen/"tree/Dependencies/build/macos/llama"
    libs=[build/x for x in ["src/libllama.a","ggml/src/libggml.a","ggml/src/libggml-base.a",
        "ggml/src/libggml-cpu.a","ggml/src/ggml-blas/libggml-blas.a","ggml/src/ggml-metal/libggml-metal.a","vendor/hash/libvendor-hash.a"]]
    require(all(x.is_file() for x in libs),"Missing frozen native archive")
    cache=(build/"CMakeCache.txt").read_text()
    require(all(x in cache for x in ["CMAKE_OSX_ARCHITECTURES:STRING=arm64","GGML_METAL:BOOL=ON","GGML_METAL_EMBED_LIBRARY:BOOL=ON"]),"Frozen backend settings differ")
    lib=out/"libNativeLongDocument.dylib"
    argv=["xcrun","clang++","-target","arm64-apple-macos15.0","-isysroot",str(sdk),
        "-std=c++17","-O2","-dynamiclib",str(out/"TranslationRuntime.cpp"),
        "-I"+str(vendor/"include"),"-I"+str(vendor/"ggml/include"),"-Wl,-all_load",*map(str,libs),
        "-framework","Foundation","-framework","Metal","-framework","MetalKit","-framework","Accelerate",
        "-Wl,-exported_symbols_list,"+str(out/"exports.txt"),"-install_name","@rpath/"+lib.name,"-o",str(lib)]
    out.mkdir(parents=True)
    generated={"TranslationRuntime.cpp":prepared,"TranslationRuntime.h":header,"exports.txt":exports,"build.py":BUILD}
    for name,value in generated.items():
        with (out/name).open("x") as f:f.write(value)
    manifest={"schema":"kat.nativelong.bridge.v1","status":"prepared_not_compiled","root":str(ROOT),
        "llama_revision":PIN,"frozen_input_manifest":profile.artifact(frozen/"manifest.json"),
        "budget":profile.BUDGET,"default_stop_ids":profile.EOS_IDS,"profile":"official document greedy, no thinking",
        "developer_dir":str(a.developer_dir.resolve()),"sdk":str(sdk),"library":str(lib),"compile_argv":argv,
        "inputs":records+[profile.artifact(Path(__file__)),profile.artifact(Path(profile.__file__))],
        "generated":[profile.artifact(out/name) for name in generated],
        "limitations":["No native build/inference performed","MTP0 only; explicit source compile guard",
          "Load cancellation and concurrent free unsupported","Official EOS is default; native EOG is independent stop-only control",
          "8192 cap is a separate document screen, not full262144 support or unchanged product profile",
          "Python wrapper must verify actual GGUF and EOS/template/token IDs before inference"]}
    with (out/"manifest.json").open("x") as f:json.dump(manifest,f,indent=2);f.write("\n")
    print(json.dumps({"manifest":str(out/"manifest.json"),"status":manifest["status"]}))
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("--output",type=Path,required=True)
    p.add_argument("--frozen",type=Path,default=DEFAULT_FROZEN);p.add_argument("--sdk",type=Path,required=True)
    p.add_argument("--developer-dir",type=Path,default=Path("/Applications/Xcode.app/Contents/Developer"))
    prepare(p.parse_args())
if __name__=="__main__":main()
