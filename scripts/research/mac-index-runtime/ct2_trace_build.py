#!/usr/bin/env python3
"""Build a narrow diagnostic wrapper against an already-built, unmodified CT2 archive.
The RAII trace covers exactly replica->translate. The existing per-step
kat_opus_check_cancel hook counts steps and sets the same atomic cancellation flag
at step N. An unpatched decoder has zero calls and fails the lifecycle test.
Main performance libraries and all existing build outputs remain unchanged.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import time

ROOT=Path(__file__).resolve().parents[3]
def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):h.update(chunk)
    return h.hexdigest()
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir",type=Path,required=True)
    parser.add_argument("--output-dir",type=Path,required=True)
    args=parser.parse_args()
    build=args.build_dir.resolve();out=args.output_dir.resolve()
    if not out.is_relative_to(ROOT/".build"):raise ValueError("Isolated .build output required")
    out.mkdir(parents=True,exist_ok=False)
    source=ROOT/"shared/native/OpusRuntime/OpusRuntime.cpp"
    if sha(source)!="eac4fd80974d89f5be9cb62ad0e83a5538f2a9da86ba1ea483bbae307925ec9e":
        raise RuntimeError("Pinned production source changed")
    body=source.read_text()
    old="struct Cancelled {};"
    new="""struct Cancelled {};
thread_local bool trace_in_decode=false;
thread_local int trace_steps=0;
thread_local int trace_cancel_after=0;
struct DecodeTraceScope {
    bool previous;
    DecodeTraceScope():previous(trace_in_decode) { trace_in_decode=true; }
    ~DecodeTraceScope() { trace_in_decode=previous; }
};"""
    if body.count(old)!=1:raise RuntimeError("Trace scope anchor changed")
    body=body.replace(old,new)
    old="void kat_opus_check_cancel() {"
    new="""void kat_opus_check_cancel() {
    if (trace_in_decode) {
        ++trace_steps;
        if (trace_cancel_after>0 && trace_steps==trace_cancel_after && active_flag) {
            const_cast<std::atomic_bool *>(active_flag)->store(true,std::memory_order_relaxed);
            trace_cancel_after=0;
        }
    }"""
    if body.count(old)!=1:raise RuntimeError("Cancellation hook anchor changed")
    body=body.replace(old,new)
    old="const auto results = context.replica->translate({input}, {}, options);"
    new="""const auto results = [&] {
            DecodeTraceScope scope;
            return context.replica->translate({input}, {}, options);
        }();"""
    if body.count(old)!=1:raise RuntimeError("Replica call anchor changed")
    body=body.replace(old,new)
    body+="""
extern "C" {
OT_OPUS_API void ot_opus_trace_arm(int step) {
    trace_steps=0;
    trace_cancel_after=step>0?step:0;
}
OT_OPUS_API int ot_opus_trace_steps() { return trace_steps; }
OT_OPUS_API int ot_opus_trace_inside() { return trace_in_decode?1:0; }
}
"""
    cpp=out/"OpusTrace.cpp";cpp.write_text(body)
    (out/"OpusRuntime.h").write_bytes((source.parent/"OpusRuntime.h").read_bytes())
    exports=out/"exports.txt"
    exports.write_text((source.parent/"exports.txt").read_text()+"\n_ot_opus_trace_arm\n_ot_opus_trace_steps\n_ot_opus_trace_inside\n")
    linkfile=build/"CMakeFiles/OpusRuntime.dir/link.txt"
    flagsfile=build/"CMakeFiles/OpusRuntime.dir/flags.make"
    link=shlex.split(linkfile.read_text())
    flags={}
    for line in flagsfile.read_text().splitlines():
        m=re.fullmatch(r"(CXX_DEFINES|CXX_INCLUDES|CXX_FLAGS) = (.*)",line)
        if m:flags[m.group(1)]=shlex.split(m.group(2))
    if set(flags)!={"CXX_DEFINES","CXX_INCLUDES","CXX_FLAGS"}:raise RuntimeError("Missing compile flags")
    obj=out/"OpusTrace.o";lib=out/"libOpusTrace.dylib"
    compile_command=[link[0],*flags["CXX_DEFINES"],*flags["CXX_INCLUDES"],*flags["CXX_FLAGS"],"-c",str(cpp),"-o",str(obj)]
    original_library=build/"OpusRuntime.framework/Versions/A/OpusRuntime"
    original_sha=sha(original_library)
    replacements=0
    for i,token in enumerate(link):
        if token.startswith("-Wl,-exported_symbols_list,"):link[i]="-Wl,-exported_symbols_list,"+str(exports);replacements+=1
        elif token=="CMakeFiles/OpusRuntime.dir/OpusRuntime.cpp.o":link[i]=str(obj);replacements+=1
    if replacements!=2:raise RuntimeError("Unexpected original link recipe")
    link[link.index("-o")+1]=str(lib)
    link[link.index("-install_name")+1]="@rpath/libOpusTrace.dylib"
    archives=[build/token for token in link if token.endswith(".a")]
    state=dict(status="building",started=time.time(),main_library_before=dict(path=str(original_library),sha256=original_sha),
               source_sha256=sha(cpp),commands=[],archives=[dict(path=str(p),sha256=sha(p)) for p in archives])
    def save():
        (out/"receipt.json").write_text(json.dumps(state,indent=2)+"\n")
    save()
    try:
        for n,command in enumerate((compile_command,link)):
            entry=dict(argv=command,started=time.time());state["commands"].append(entry);save()
            with (out/("build-%d.log"%n)).open("x") as log:
                result=subprocess.run(command,cwd=build,stdout=log,stderr=subprocess.STDOUT,timeout=120)
            entry.update(exit_code=result.returncode,finished=time.time());save()
            if result.returncode:raise RuntimeError("Trace build step failed")
        if sha(original_library)!=original_sha:raise RuntimeError("Performance binary was modified")
        state.update(status="completed",artifact=dict(path=str(lib),bytes=lib.stat().st_size,sha256=sha(lib)),
                     main_library_preserved=True)
    except BaseException as e:
        state.update(status="failed",error=str(e),error_type=type(e).__name__);raise
    finally:
        state["finished"]=time.time();save()
if __name__=="__main__":
    main()
