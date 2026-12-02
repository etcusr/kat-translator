#!/usr/bin/env python3
"""Isolated Hy-MT3-30B-A3B adapter for the existing receipt-verifiable bench.
No model download/build. Default budget remains product2048. A separate library
and explicit --budget-profile readme4096 are required for the long profile.
--native-control uses the original production library with greedy/native stops.
"""
import argparse
import ctypes as c
import importlib.util
import math
from pathlib import Path
import hy30_profile as profile

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("hy30_base_bench",HERE/"bench.py")
bench=importlib.util.module_from_spec(spec);spec.loader.exec_module(bench)
profile.install_on_bench(bench)

class ResearchGguf(bench.Gguf):
    def __init__(self,library,model,*,mode=0,seed=2301,stop=0,budget="product2048"):
        if budget not in profile.BUDGETS:raise ValueError("Invalid budget")
        profile.verify_model_file(model)
        super().__init__(library,model)
        try:
            L=self.lib
            L.ot_mt_research_configure.argtypes=[c.c_void_p,c.c_int,c.c_uint,c.c_float,c.c_int,c.c_float,c.c_float,c.c_int]
            L.ot_mt_research_configure.restype=c.c_int
            L.ot_mt_research_get_config.argtypes=[c.c_void_p,c.POINTER(c.c_int),c.POINTER(c.c_uint),c.POINTER(c.c_float),c.POINTER(c.c_int),c.POINTER(c.c_float),c.POINTER(c.c_float),c.POINTER(c.c_int)]
            L.ot_mt_research_get_config.restype=c.c_int
            L.ot_mt_research_diagnostics.argtypes=[c.c_void_p,c.POINTER(c.c_int),c.c_size_t];L.ot_mt_research_diagnostics.restype=c.c_int
            L.ot_mt_research_limits.argtypes=[c.c_void_p,c.POINTER(c.c_int),c.c_size_t];L.ot_mt_research_limits.restype=c.c_int
            actual=(c.c_int*3)()
            if L.ot_mt_research_limits(self.h,actual,len(actual))!=3 or list(actual)!=profile.BUDGETS[budget]:
                raise RuntimeError("Actual native limits differ from requested profile: "+str(list(actual)))
            self.actual_limits=dict(zip(["context","prompt_cap","max_generated"],actual))
            self.configure(mode,seed,stop)
        except BaseException:
            super().close();raise

    def configure(self,mode,seed,stop):
        if mode not in (0,1) or stop not in (0,1) or seed not in (2301,2302,2303):
            raise ValueError("Unsupported research configuration")
        L=self.lib
        rc=L.ot_mt_research_configure(self.h,mode,seed,.7,-1,1.,1.,stop)
        if rc!=0:raise RuntimeError("Research configuration rejected: "+str(rc))
        values=[c.c_int(),c.c_uint(),c.c_float(),c.c_int(),c.c_float(),c.c_float(),c.c_int()]
        rc=L.ot_mt_research_get_config(self.h,*(c.byref(x) for x in values))
        actual=[x.value for x in values];expected=[mode,seed,.7,-1,1.,1.,stop]
        if rc!=0 or any(not math.isclose(x,y,rel_tol=1e-6,abs_tol=1e-7) for x,y in zip(actual,expected)):
            raise RuntimeError("Research configuration readback mismatch")
        self.actual_config=dict(zip(["mode","seed","temperature","top_k","top_p","repetition","stop_profile"],actual))
        return self.actual_config

    def run(self,*args,**kwargs):
        result=super().run(*args,**kwargs);values=(c.c_int*4)()
        rc=self.lib.ot_mt_research_diagnostics(self.h,values,len(values))
        if rc!=4:raise RuntimeError("Research diagnostics failed: "+str(rc))
        result["research_diagnostics"]=dict(zip(["last_sampled_token","stop_token","sampled_count","decoded_count"],values))
        result["research_config"]=dict(self.actual_config)
        result["actual_limits"]=dict(self.actual_limits)
        return result

def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__,add_help=False)
    parser.add_argument("--sampler-mode",choices=["greedy","readme"],default="greedy")
    parser.add_argument("--sampling-seed",type=int,choices=[2301,2302,2303],default=2301)
    parser.add_argument("--stop-profile",choices=["native","hf30"],default="native")
    parser.add_argument("--budget-profile",choices=list(profile.BUDGETS),default="product2048")
    parser.add_argument("--native-control",action="store_true")
    options,rest=parser.parse_known_args(argv)
    if any(x.split("=",1)[0] in ("--engine","--prompt-profile") for x in rest):
        parser.error("--engine and --prompt-profile are pinned by Hy30 wrapper")
    if options.native_control and (options.sampler_mode!="greedy" or options.stop_profile!="native" or options.budget_profile!="product2048"):
        parser.error("Production control supports only existing greedy/native/product2048")
    mode=int(options.sampler_mode=="readme");stop=int(options.stop_profile=="hf30")
    native=bench.Gguf
    class NativeControl(native):
        def __init__(self,library,model):
            profile.verify_model_file(model)
            super().__init__(library,model)
    bench.Gguf=NativeControl
    if not options.native_control:
        bench.Gguf=lambda library,model:ResearchGguf(library,model,mode=mode,seed=options.sampling_seed,stop=stop,budget=options.budget_profile)
    original_metadata=bench.prompt_metadata
    def metadata(name):
        data=original_metadata(name)
        data["research_sampler"]=dict(mode=options.sampler_mode,seed=options.sampling_seed,
            temperature=.7 if mode else None,top_k=-1 if mode else None,top_p=1. if mode else None,
            repetition_penalty=1. if mode else None,stop_profile=options.stop_profile,
            eos_ids=[120025] if stop else "actual native EOG inventory required",
            chain_order=["repetition","temperature","top_p","distribution"] if mode else ["greedy"],
            seed_policy="Fresh sampler on every request; same seed per request; evaluate every fixed seed",
            runtime_profile="production-control" if options.native_control else "isolated-research",
            budget_profile=options.budget_profile,requested_limits=profile.BUDGETS[options.budget_profile],
            actual_limits="verified through native ABI in each research request",
            wrapper_sha256=bench.sha256(__file__),
            numerical_identity="Explicit README parameter chain; HF RNG/numerical identity not established")
        return data
    bench.prompt_metadata=metadata
    try:bench.main(["--engine","gguf","--prompt-profile",profile.NAME,*rest])
    finally:bench.Gguf=native;bench.prompt_metadata=original_metadata

if __name__=="__main__":main()
