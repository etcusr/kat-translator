#!/usr/bin/env python3
"""Build a separate exact-decode trace wrapper from the pinned MPS research bridge.
Uses unchanged, already built CT2 archives; never overwrites the timed library.
--prepare-only emits source and recipes without compiling or loading a runtime.
"""
import argparse
import json
from pathlib import Path
import re
import shlex
import time
from ct2_series import *
from ct2_e04b import pinned_mps_library
from ct2_e04b_shipping import source_guards

DEFAULT_BUILD=PREP/"build-mps-research-4.9.1"


def instrument(body):
    replacements=[
        ("struct Cancelled {};", """struct Cancelled {};
thread_local bool trace_in_decode=false;
thread_local int trace_steps=0;
thread_local int trace_cancel_after=0;
struct DecodeTraceScope {
    bool previous;
    DecodeTraceScope():previous(trace_in_decode) { trace_in_decode=true; }
    ~DecodeTraceScope() { trace_in_decode=previous; }
};"""),
        ("void kat_opus_check_cancel() {", """void kat_opus_check_cancel() {
    if (trace_in_decode) {
        ++trace_steps;
        if (trace_cancel_after>0 && trace_steps==trace_cancel_after && active_flag) {
            const_cast<std::atomic_bool *>(active_flag)->store(true,std::memory_order_relaxed);
            trace_cancel_after=0;
        }
    }"""),
        ("const auto results = context.replica->translate({input}, {}, options);",
         """const auto results = [&] {
            DecodeTraceScope scope;
            return context.replica->translate({input}, {}, options);
        }();"""),
        ("const auto results=context.replica->translate(inputs,{},options);",
         """const auto results=[&] {
            DecodeTraceScope scope;
            return context.replica->translate(inputs,{},options);
        }();"""),
    ]
    for old,new in replacements:
        if body.count(old)!=1:raise RuntimeError("Pinned trace anchor changed: "+old)
        body=body.replace(old,new,1)
    return body+"""
extern "C" {
OT_OPUS_API void ot_opus_trace_arm(int step) {
    trace_steps=0;
    trace_cancel_after=step>0?step:0;
}
OT_OPUS_API int ot_opus_trace_steps() { return trace_steps; }
OT_OPUS_API int ot_opus_trace_inside() { return trace_in_decode?1:0; }
}
"""


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-dir",type=Path,default=DEFAULT_BUILD)
    parser.add_argument("--output-root",type=Path,required=True)
    parser.add_argument("--prepare-only",action="store_true")
    args=parser.parse_args()
    out=args.output_root.resolve()
    if not out.is_relative_to(ROOT/".build"):parser.error("Isolated .build output required")
    stage=Stage(out,"E04b-MPS-decode-trace-build")
    try:
        build=args.build_dir.resolve()
        original=build/"OpusRuntime.framework/Versions/A/OpusRuntime"
        pins=pinned_mps_library(original);sources=source_guards(include_cpu=False)
        source=PREP/"research-bridge/OpusRuntime.cpp"
        cpp=out/"OpusMPSTrace.cpp";cpp.write_text(instrument(source.read_text()))
        (out/"OpusRuntime.h").write_bytes((source.parent/"OpusRuntime.h").read_bytes())
        exports=out/"exports.txt"
        exports.write_text((source.parent/"exports.txt").read_text()+
                          "\n_ot_opus_trace_arm\n_ot_opus_trace_steps\n_ot_opus_trace_inside\n")
        linkfile=build/"CMakeFiles/OpusRuntime.dir/link.txt"
        flagsfile=build/"CMakeFiles/OpusRuntime.dir/flags.make"
        link=shlex.split(linkfile.read_text())
        flags={}
        for line in flagsfile.read_text().splitlines():
            match=re.fullmatch(r"(CXX_DEFINES|CXX_INCLUDES|CXX_FLAGS) = (.*)",line)
            if match:flags[match.group(1)]=shlex.split(match.group(2))
        if set(flags)!={"CXX_DEFINES","CXX_INCLUDES","CXX_FLAGS"}:
            raise RuntimeError("Missing original compile flags")
        if "-DCT2_WITH_MPS" not in flags["CXX_DEFINES"]:
            raise RuntimeError("The supplied research build does not enable MPS")
        obj=out/"OpusMPSTrace.o";library=out/"libOpusMPSTrace.dylib"
        compile_command=[link[0],*flags["CXX_DEFINES"],*flags["CXX_INCLUDES"],
                         *flags["CXX_FLAGS"],"-c",str(cpp),"-o",str(obj)]
        replacements=0
        for index,token in enumerate(link):
            if token.startswith("-Wl,-exported_symbols_list,"):
                link[index]="-Wl,-exported_symbols_list,"+str(exports);replacements+=1
            elif token=="CMakeFiles/OpusRuntime.dir/OpusRuntime.cpp.o":
                link[index]=str(obj);replacements+=1
        if replacements!=2:raise RuntimeError("Unexpected original link recipe")
        link[link.index("-o")+1]=str(library)
        link[link.index("-install_name")+1]="@rpath/libOpusMPSTrace.dylib"
        # Recipes contain relative archive names; make them absolute so Stage.run's
        # project cwd cannot accidentally select another build's archives.
        for index,token in enumerate(link):
            if token.endswith(".a"):
                path=Path(token)
                link[index]=str(path if path.is_absolute() else build/path)
        archives=[Path(token) for token in link if token.endswith(".a")]
        original_pin=artifact(original)
        stage.state.update(
            main_library_before=original_pin,pinned_runtime=pins,source_guards=sources,
            original_bridge=artifact(source),source_sha256=sha(cpp),
            diagnostic_source=artifact(cpp),diagnostic_header=artifact(out/"OpusRuntime.h"),
            diagnostic_exports=artifact(exports),link_recipe=artifact(linkfile),compile_flags=artifact(flagsfile),
            archives=[artifact(p) for p in archives],recipes=[compile_command,link],
            mechanism="RAII surrounds exactly each replica->translate call. The normal atomic flag is set at trace step N; the unchanged per-step cancellation hook throws.")
        stage.persist()
        if args.prepare_only:
            stage.state["status"]="prepared_not_built"
        else:
            stage.run("compile-trace-wrapper",compile_command,timeout=180)
            stage.run("link-trace-wrapper",link,timeout=180)
            stage.state.update(status="completed",artifact=artifact(library))
        if sha(original)!=original_pin["sha256"]:raise RuntimeError("Timed MPS library changed")
        stage.state["main_library_preserved"]=True
    except BaseException as error:
        stage.state.update(status="failed",error=str(error),error_type=type(error).__name__)
        raise
    finally:
        stage.state["finished"]=time.time();stage.persist()
        save(out/"receipt.json",stage.state)


if __name__=="__main__":main()
