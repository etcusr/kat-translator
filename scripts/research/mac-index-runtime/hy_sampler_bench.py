#!/usr/bin/env python3
"""Run the unchanged series harness with an explicit isolated Hy-7B sampler.

This wrapper owns only its imported bench module in this process. It pins GGUF and
hymt3-7b; do not pass --engine/--prompt-profile. All other bench arguments pass
through unchanged. The research library is created separately by prepare_hy_sampler.
"""
import argparse
import ctypes as c
import importlib.util
import math
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("hy_sampler_base_bench", HERE / "bench.py")
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, add_help=False)
    parser.add_argument("--sampler-mode", choices=["greedy", "readme"], default="greedy")
    parser.add_argument("--sampling-seed", type=int, choices=[2301, 2302, 2303], default=2301)
    parser.add_argument("--stop-profile", choices=["native", "hf7b"], default="native")
    options, rest = parser.parse_known_args(argv)
    if any(arg.split("=", 1)[0] in ("--engine", "--prompt-profile") for arg in rest):
        parser.error("--engine and --prompt-profile are pinned by this Hy-7B wrapper")
    mode = 1 if options.sampler_mode == "readme" else 0
    stop = 1 if options.stop_profile == "hf7b" else 0
    research_profile = dict(
        sampler_mode=options.sampler_mode, sampling_seed=options.sampling_seed,
        temperature=0.7 if mode else None, top_k=20 if mode else None,
        top_p=0.6 if mode else None, repetition_penalty=1.05 if mode else None,
        stop_profile=options.stop_profile,
        stop_ids=[127960, 127967] if stop else "native llama_vocab_is_eog; verify actual GGUF",
        history="full prompt and generated tokens" if mode else "not used by greedy",
        seed_policy="fresh sampler on every request; same configured seed per request",
        chain_order=["repetition", "temperature", "top_k", "top_p", "distribution"] if mode else ["greedy"],
        hf_equivalence="explicit README settings; not bitwise HF numerical/RNG equivalence",
        wrapper_sha256=bench.sha256(__file__),
    )
    original_metadata = bench.prompt_metadata

    def metadata(profile):
        value = original_metadata(profile)
        value["research_sampler"] = research_profile
        value["sampler"] = ("Explicit isolated README sampled chain" if mode else
                            "Existing native greedy inside isolated research library")
        value["eos_policy"] = ("Explicit HF-7B IDs 127960/127967" if stop else
                               "Unchanged native llama_vocab_is_eog using GGUF metadata")
        return value

    class ResearchGguf(bench.Gguf):
        def __init__(self, library, model):
            super().__init__(library, model)
            try:
                L = self.lib
                L.ot_mt_research_configure.argtypes = [
                    c.c_void_p, c.c_int, c.c_uint, c.c_float, c.c_int,
                    c.c_float, c.c_float, c.c_int]
                L.ot_mt_research_configure.restype = c.c_int
                L.ot_mt_research_get_config.argtypes = [
                    c.c_void_p, c.POINTER(c.c_int), c.POINTER(c.c_uint), c.POINTER(c.c_float),
                    c.POINTER(c.c_int), c.POINTER(c.c_float), c.POINTER(c.c_float),
                    c.POINTER(c.c_int)]
                L.ot_mt_research_get_config.restype = c.c_int
                L.ot_mt_research_diagnostics.argtypes = [c.c_void_p, c.POINTER(c.c_int), c.c_size_t]
                L.ot_mt_research_diagnostics.restype = c.c_int
                code = L.ot_mt_research_configure(
                    self.h, mode, options.sampling_seed, 0.7, 20, 0.6, 1.05, stop)
                if code != 0:
                    raise RuntimeError("Research sampler configuration rejected: " + str(code))
                values = [c.c_int(), c.c_uint(), c.c_float(), c.c_int(),
                          c.c_float(), c.c_float(), c.c_int()]
                code = L.ot_mt_research_get_config(self.h, *(c.byref(x) for x in values))
                actual = [x.value for x in values]
                expected = [mode, options.sampling_seed, 0.7, 20, 0.6, 1.05, stop]
                if code != 0 or any(not math.isclose(x, y, rel_tol=1e-6, abs_tol=1e-7)
                                    for x, y in zip(actual, expected)):
                    raise RuntimeError("Research sampler configuration readback mismatch")
                self.actual_config = dict(zip(
                    ["mode", "seed", "temperature", "top_k", "top_p", "repetition", "stop_profile"],
                    actual))
            except BaseException:
                super().close()
                raise

        def run(self, *args, **kwargs):
            result = super().run(*args, **kwargs)
            values = (c.c_int * 4)()
            code = self.lib.ot_mt_research_diagnostics(self.h, values, len(values))
            if code != 4:
                raise RuntimeError("Research diagnostics failed: " + str(code))
            result["research_diagnostics"] = dict(zip(
                ["last_sampled_token", "stop_token", "sampled_count", "decoded_count"], list(values)))
            result["research_config"] = self.actual_config
            return result

    bench.Gguf = ResearchGguf
    bench.prompt_metadata = metadata
    bench.main(["--engine", "gguf", "--prompt-profile", "hymt3-7b", *rest])


if __name__ == "__main__":
    main()
