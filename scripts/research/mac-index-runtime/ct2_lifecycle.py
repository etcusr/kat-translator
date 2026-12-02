#!/usr/bin/env python3
"""Real C ABI lifecycle probes for isolated CT2 candidates (never a mock).
Run outside timed A/B blocks. Every input, output, error and duration is retained.
"""
import argparse
import ctypes
import hashlib
import json
from pathlib import Path
import threading
import time

from opus_bench import Cpu, Metrics, request, small_artifact


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, required=True)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--cycles", type=int, default=12)
    parser.add_argument("--trace-library", type=Path, help="Separate RAII-instrumented wrapper; never used for timing")
    args = parser.parse_args()
    if args.cycles < 1:
        parser.error("--cycles must be positive")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    metrics = Metrics(args.metrics)
    engine = None
    with args.output.open("x") as stream:
        def save(row):
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            stream.flush()
        def checked(name, operation, predicate, **extra):
            started = time.perf_counter()
            result = operation()
            passed = bool(predicate(result))
            row = dict(type="check", name=name, result=result, passed=passed,
                       seconds=time.perf_counter()-started, metrics=metrics.snapshot(), **extra)
            save(row)
            if not passed:
                raise RuntimeError("Lifecycle probe failed: " + name)
            return result
        save(dict(type="metadata", label=args.label, model=str(args.model.resolve()),
                  artifacts={name:small_artifact(p) for name,p in {
                      "probe":Path(__file__), "engine":Path(__file__).with_name("opus_bench.py"),
                      "library":args.library, "metrics":args.metrics}.items()},
                  memory_sampling="snapshots, not an allocation peak",
                  scope="production native ABI; not app UI, ASR/TTS, memory pressure or device acceptance"))
        def raw_call(item,capacity=65536):
            buffer=ctypes.create_string_buffer(capacity)
            code=engine.lib.ot_opus_run(engine.context,item["text"].encode(),item["source"].encode(),
                                       item["target"].encode(),engine.flag,buffer,len(buffer))
            return dict(code=code,output=buffer.value.decode("utf-8","strict"),
                        raw_buffer_hex=bytes(buffer).hex() if capacity<=16 else bytes(buffer[:8]).hex(),
                        error=engine.error() if code<0 else None)
        short = dict(id="short", source="en", target="ru",
                     text="Do not cancel the reservation. The train leaves at 18:40, not at 18:14.")
        reverse = dict(id="reverse", source="ru", target="en",
                       text="Не отключайте насос, пока давление не опустится ниже 2,5 бара.")
        long = dict(id="decode", source="en", target="ru", text=" ".join(
            "Package %d contains twelve replacement parts. Keep the two damaged parts for inspection; do not throw them away." % i
            for i in range(1,7)))
        try:
            engine = Cpu(args.model,args.library,None)
            def prepare_cancel(during=False):
                engine.begin()
                timer = None
                try:
                    if during:
                        timer = threading.Timer(.005,engine.cancel)
                        timer.start()
                    else:
                        engine.cancel()
                    answer=engine.prepare(short)
                    return answer
                finally:
                    if timer:
                        timer.join()
                    engine.end()
            checked("pre_cancel_before_prepare", prepare_cancel, lambda r:r["code"]==2)
            checked("cancel_during_prepare", lambda:prepare_cancel(True), lambda r:r["code"]==2,
                    note="Cooperative loader checks at boundaries; does not promise immediate interruption of file I/O.")
            reference=checked("prepare_and_short_recovery", lambda:request(engine,short),
                              lambda r:r["code"]==0 and bool(r["output"]), input=short)
            reference_long=checked("long_reference",lambda:request(engine,long),
                                   lambda r:r["code"]==0 and bool(r["output"]),input=long)
            def mid():
                engine.begin()
                timer=None
                fired=threading.Event()
                try:
                    prepared=engine.prepare(long)
                    if prepared["code"]!=0:
                        raise RuntimeError("mid-cancel preparation failed")
                    def stop():
                        fired.set()
                        engine.cancel()
                    timer=threading.Timer(.01,stop)
                    start=time.perf_counter()
                    timer.start()
                    answer=raw_call(long)
                    answer.update(cancel_fired=fired.is_set(),elapsed_seconds=time.perf_counter()-start)
                    return answer
                finally:
                    if timer:
                        timer.join()
                    engine.end()
            checked("cross_thread_cancel",mid,
                    lambda r:r["code"]==2 and r["output"]=="" and r["cancel_fired"] and r["elapsed_seconds"]<2,
                    input=long,scope="External cancellation; exact decoder-phase proof is the separate trace case below.")
            checked("same_request_after_cancel",lambda:request(engine,long),
                    lambda r:r["code"]==0 and r["output"]==reference_long["output"],input=long)
            checked("switch_direction",lambda:request(engine,reverse),
                    lambda r:r["code"]==0 and bool(r["output"]),input=reverse)
            checked("switch_back",lambda:request(engine,short),
                    lambda r:r["code"]==0 and r["output"]==reference["output"],input=short)
            def direct(item,capacity):
                engine.begin()
                try:
                    return raw_call(item,capacity)
                finally:
                    engine.end()
            checked("output_capacity",lambda:direct(short,4),lambda r:r["code"]==1 and not r["output"],input=short)
            overflow=dict(short,text="The train leaves tomorrow. "*250)
            checked("input_limit",lambda:direct(overflow,65536),lambda r:r["code"]==1 and not r["output"],input=overflow)
            checked("recovery_after_limits",lambda:request(engine,short),
                    lambda r:r["code"]==0 and r["output"]==reference["output"],input=short)
            for i in range(args.cycles):
                checked("repeat_%02d"%i,lambda:request(engine,short),
                        lambda r:r["code"]==0 and r["output"]==reference["output"],input=short)
            engine.close()
            engine=None
            save(dict(type="unloaded",metrics=metrics.snapshot()))
            engine=Cpu(args.model,args.library,None)
            checked("reload",lambda:request(engine,short),
                    lambda r:r["code"]==0 and r["output"]==reference["output"],input=short)
            engine.close()
            engine=None
            if args.trace_library:
                save(dict(type="trace_metadata",artifact=small_artifact(args.trace_library),
                          scope="RAII covers exactly replica->translate; same patched CT2 archives, separate diagnostic wrapper"))
                engine=Cpu(args.model,args.trace_library,None)
                lib=engine.lib
                lib.ot_opus_trace_arm.argtypes=[ctypes.c_int];lib.ot_opus_trace_arm.restype=None
                lib.ot_opus_trace_steps.argtypes=[];lib.ot_opus_trace_steps.restype=ctypes.c_int
                lib.ot_opus_trace_inside.argtypes=[];lib.ot_opus_trace_inside.restype=ctypes.c_int
                def traced(step):
                    engine.begin()
                    try:
                        prepared=engine.prepare(long)
                        if prepared["code"]:raise RuntimeError("Trace preparation failed")
                        lib.ot_opus_trace_arm(step)
                        result=raw_call(long)
                        result.update(decoder_steps=lib.ot_opus_trace_steps(),scope_active_after=lib.ot_opus_trace_inside())
                        return result
                    finally:
                        engine.end()
                checked("trace_uncancelled_reference",lambda:traced(0),
                        lambda r:r["code"]==0 and r["decoder_steps"]>3 and r["scope_active_after"]==0 and
                                 r["output"]==reference_long["output"],input=long)
                checked("cancel_exact_decode_step_3",lambda:traced(3),
                        lambda r:r["code"]==2 and r["decoder_steps"]==3 and r["scope_active_after"]==0 and
                                 r["output"]=="",input=long,
                        mechanism="Trace sets the normal atomic cancellation flag at step 3; original hook performs the throw.")
                checked("trace_recovery_after_cancel",lambda:traced(0),
                        lambda r:r["code"]==0 and r["decoder_steps"]>3 and r["scope_active_after"]==0 and
                                 r["output"]==reference_long["output"],input=long)
                engine.close();engine=None
            save(dict(type="completed",metrics=metrics.snapshot(),finished=time.time(),
                      exact_decode_step_test=bool(args.trace_library)))
        except BaseException as error:
            save(dict(type="failed",error_type=type(error).__name__,error=str(error),finished=time.time()))
            raise
        finally:
            if engine is not None:
                engine.close()

if __name__=="__main__":
    main()
