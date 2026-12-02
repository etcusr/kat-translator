#!/usr/bin/env python3
"""Real MPS batch cancellation: observed decode and separate actual worker wire.

No probe is run during import or --help. The root schedules this functional work
in an exclusive M1 window. Direct phase observation is not a UI latency measure.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import queue
import subprocess
import threading
import time

from ct2_series import PYTHON, Stage, artifact, environment, save, verify_manifest
from e05_production_confirm import check_pins


def direct_probe(worker, model, request, out):
    spec = importlib.util.spec_from_file_location("e05_actual_production_probe", worker)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    engine = module.Engine(str(model))
    loads = []
    original_load = engine.load

    def load(direction):
        result = original_load(direction)
        loads.append(direction)
        return result
    engine.load = load
    trace = []
    cancelled = threading.Event()
    original_stopping = engine.stopping
    try:
        counts = [engine.count(dict(source=request["source"], target=request["target"], text=text))["count"]
                  for text in request["texts"]]
        if max(counts) > 480 or sum(counts) > 960:
            raise RuntimeError("Probe input exceeds fixed production limits")
        reference = engine.run_batch(request)
        if reference.get("code") != 0 or len(reference.get("items", [])) != 8 or any(
                item.get("code") != 0 or not item.get("text") for item in reference["items"]):
            raise RuntimeError("Reference batch failed")
        loads_after_reference = len(loads)
        base = original_stopping[0]

        class Observed(type(base)):
            def __call__(self, input_ids, scores, **kwargs):
                number = len(trace) + 1
                if number == 3:
                    cancelled.set()
                result = base(input_ids, scores, **kwargs)
                trace.append(dict(step=number, decoder_length=int(input_ids.shape[1]),
                    sequence_count=int(input_ids.shape[0]), cancelled_flag=cancelled.is_set(),
                    production_criterion_all_stopped=bool(result.all().item()),
                    monotonic=time.monotonic()))
                return result

        engine.stopped = cancelled.is_set
        engine.stopping = original_stopping.__class__([Observed(), *original_stopping[1:]])
        stopped = engine.run_batch(request)
        if stopped != {"code": 2}:
            raise RuntimeError("Observed decode cancellation returned content")
        if (len(trace) < 3 or not trace[-1]["production_criterion_all_stopped"]
                or not trace[-1]["cancelled_flag"] or trace[-1]["decoder_length"] < 4):
            raise RuntimeError("Cancellation was not observed inside actual decode")
        engine.stopping = original_stopping
        engine.stopped = lambda: False
        recovered = engine.run_batch(request)
        if recovered != reference or len(loads) != loads_after_reference:
            raise RuntimeError("Exact same-input recovery/reuse failed")
        actual = sorted({(str(p.device), str(p.dtype)) for model_value in engine.models.values()
                         for p in model_value.parameters()})
        result = dict(status="passed", request=request, token_counts=counts,
            reference=reference, cancelled=stopped, recovery=recovered,
            decode_trace=trace, loads=loads, actual_device_precision=actual,
            reference_load_count=loads_after_reference, final_load_count=len(loads),
            no_partial_content=True, exact_same_input_recovery=True,
            limits="Step3 observer sets the ordinary cancellation flag inside actual decode; this is not cross-thread/UI cancellation latency.")
        save(out / "direct-observed-decode.json", result)
        return result
    finally:
        engine.stopping = original_stopping
        engine.stopped = lambda: False
        engine.models.clear()
        engine.torch.mps.synchronize()
        engine.torch.mps.empty_cache()


def wire_probe(worker, model, request, out):
    events = []
    responses = queue.Queue()
    with (out / "worker-stderr.log").open("x") as stderr:
        argv = [str(PYTHON), "-S", "-B", str(worker), str(model)]
        proc = subprocess.Popen(argv, env=dict(os.environ, **environment(pytorch=True)),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=stderr,
            text=True, encoding="utf-8", bufsize=1)
        def read():
            try:
                for line in proc.stdout:
                    responses.put((time.monotonic(), line))
            finally:
                responses.put((time.monotonic(), None))
        thread = threading.Thread(target=read, daemon=True)
        thread.start()

        def send(value):
            events.append(dict(kind="send", monotonic=time.monotonic(), value=value))
            proc.stdin.write(json.dumps(value, ensure_ascii=False) + "\n")
            proc.stdin.flush()

        def reply(identifier=None, timeout=120):
            tick, line = responses.get(timeout=timeout)
            if line is None:
                raise RuntimeError("Worker closed before response")
            result = json.loads(line)
            events.append(dict(kind="response", monotonic=tick, value=result))
            if identifier is not None and result.get("id") != identifier:
                raise RuntimeError("Wrong or late worker response ID")
            return result

        try:
            ready = reply()
            if ready.get("code") != 0 or not ready.get("ready"):
                raise RuntimeError("Worker startup failed")
            send(dict(command="run_batch", id=1, **request))
            reference = reply(1)
            if (reference.get("code") != 0 or len(reference.get("items", [])) != 8
                    or any(item.get("code") != 0 or not item.get("text") for item in reference["items"])):
                raise RuntimeError("Wire reference failed")
            send(dict(command="run_batch", id=2, **request))
            # The worker is uninstrumented. This tests live wire cancellation;
            # only the separate direct probe establishes the observed decode phase.
            threading.Event().wait(.02)
            send(dict(command="cancel", id=2))
            stopped = reply(2)
            if stopped != {"code": 2, "id": 2}:
                raise RuntimeError("Wire cancelled request returned partial contents")
            send(dict(command="run_batch", id=3, **request))
            recovery = reply(3)
            if {k: v for k, v in recovery.items() if k != "id"} != {
                    k: v for k, v in reference.items() if k != "id"}:
                raise RuntimeError("Wire exact same-input recovery failed")
            send(dict(command="cancel", id=2))
            send(dict(command="run_batch", id=4, **request))
            late_cancel_recovery = reply(4)
            if late_cancel_recovery.get("items") != reference.get("items"):
                raise RuntimeError("Old cancel affected a later request")
            send(dict(command="cancel", id=5))
            send(dict(command="run_batch", id=5, **request))
            queued_cancel = reply(5)
            if queued_cancel != {"code": 2, "id": 5}:
                raise RuntimeError("Queued cancellation watermark failed")
            send(dict(command="run_batch", id=6, **request))
            final_recovery = reply(6)
            if final_recovery.get("items") != reference.get("items"):
                raise RuntimeError("Recovery after queued cancellation failed")
            proc.stdin.close()
            exit_code = proc.wait(timeout=30)
            thread.join(5)
            leftovers = []
            while not responses.empty():
                _, line = responses.get_nowait()
                if line is not None:
                    leftovers.append(line)
            if exit_code or leftovers:
                raise RuntimeError("Worker exited unsuccessfully or emitted a late extra response")
            result = dict(status="passed", argv=argv, ready=ready, reference=reference,
                cancelled=stopped, recovery=recovery, late_cancel_recovery=late_cancel_recovery,
                queued_cancel=queued_cancel, final_recovery=final_recovery,
                worker_exit_code=exit_code, extra_responses=leftovers,
                request=request, events=events,
                limits="Actual uninstrumented production subprocess and wire protocol; timer does not prove decode phase or app/UI cancellation latency.")
            save(out / "worker-wire.json", result)
            return result
        finally:
            save(out / "worker-wire-events.json", events)
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
            if not proc.stdin.closed:
                proc.stdin.close()
            proc.stdout.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--confirmation-root", type=Path, required=True)
    parser.add_argument("--output-root", type=Path, required=True)
    parser.add_argument("--mode", choices=("direct", "wire", "both"), default="both")
    args = parser.parse_args()
    stage = Stage(args.output_root, "E05 production MPS batch functional probes")
    pins = json.loads((args.confirmation_root / "pins.json").read_text())
    check_pins(pins)
    model_pins = verify_manifest(pins["manifest"]["path"])
    save(stage.out / "verified-model-pins.json", model_pins)
    save(stage.out / "source-pins.json", dict(
        probe=artifact(Path(__file__)), confirmation=artifact(args.confirmation_root / "pins.json"),
        worker=pins["candidate"], actual_production_source=pins["candidate_live"]))
    corpus = json.loads(Path(pins["corpus"]["path"]).read_text())
    case = next(x for x in corpus["cases"] if len(x["segments"]) == 8)
    request = dict(source=case["source"], target=case["target"], texts=[x["text"] for x in case["segments"]])
    save(stage.out / "request.json", request)
    stage.state.update(status="running", mode=args.mode)
    stage.persist()
    try:
        worker, model = Path(pins["candidate"]["path"]), Path(pins["model"])
        if args.mode in ("direct", "both"):
            direct_probe(worker, model, request, stage.out)
        if args.mode in ("wire", "both"):
            wire_probe(worker, model, request, stage.out)
        check_pins(pins)
        stage.state.update(status="completed", finished=time.time())
        stage.persist()
    except BaseException as error:
        stage.state.update(status="failed", finished=time.time(),
                           error_type=type(error).__name__, error=str(error))
        stage.persist()
        raise


if __name__ == "__main__":
    main()
