#!/usr/bin/env python3
"""E09 observation-only entry point for OpusGPUTranslationBackend(script:).
No generation option, request, tensor or returned response is changed.
No timing claim is valid for this pass. Configure with <script>.config.json.
"""
import functools
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import sys
import time

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def main():
    script = Path(__file__).resolve()
    config_path = script.with_suffix(".config.json")
    config = json.loads(config_path.read_text())
    require(config.get("schema") == 1, "Wrong observation config")
    host = Path(config["host_root"]).resolve()
    require(host.parent.name == "KatMLXAcceptance-20261202-r3" and
            host.name.startswith("e05-e09-"), "Only the new owned E09 host")
    require(script.is_relative_to(host), "Observer must be staged inside its own host")
    require(sha(script) == config["observer_sha256"], "Observer bytes changed")
    contents = Path(sys.executable).resolve().parent.parent
    worker = (contents / "Resources/OpusPython/opus_gpu.py").resolve()
    require(worker == Path(config["worker_path"]).resolve() and
            worker.is_relative_to(contents.resolve()), "Use the actual packaged worker")
    require(sha(worker) == config["worker_sha256"], "Packaged worker differs from oracle")
    require(len(sys.argv) == 2 and Path(sys.argv[1]).resolve() ==
            Path(config["model_root"]).resolve(), "Model root changed")
    trace_path = Path(config["trace_path"]).resolve()
    require(trace_path.parent == script.parent and not trace_path.exists(),
            "Use a fresh trace beside the owned observer")
    spec = importlib.util.spec_from_file_location("e09_verified_packaged_worker", worker)
    require(spec is not None and spec.loader is not None, "Worker import unavailable")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    require(Path(module.__file__).resolve() == worker and
            sha(worker) == config["worker_sha256"], "Wrong worker origin")
    with trace_path.open("x", encoding="utf-8") as trace:
        def emit(event, **fields):
            row = dict(schema=1, event=event, pid=os.getpid(), run_id=config["run_id"],
                       uptime=time.monotonic(), **fields)
            trace.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")
            trace.flush()
        engine = module.Engine(sys.argv[1])
        active = {}
        original_model_for = engine.model_for
        wrapped_models = set()
        def model_for(direction):
            model = original_model_for(direction)
            identity = id(model)
            if identity not in wrapped_models:
                original_generate = model.generate
                @functools.wraps(original_generate)
                def generate(*args, **kwargs):
                    require(active, "Generation outside an observed request")
                    input_ids = kwargs.get("input_ids")
                    parameter = next(model.parameters())
                    observed = dict(
                        direction=direction, request=dict(active),
                        num_beams=kwargs.get("num_beams"),
                        max_new_tokens=kwargs.get("max_new_tokens"),
                        do_sample=kwargs.get("do_sample"),
                        same_stopping_object=kwargs.get("stopping_criteria") is engine.stopping,
                        input_shape=list(input_ids.shape) if input_ids is not None else None,
                        model_device=str(parameter.device), model_dtype=str(parameter.dtype))
                    emit("generate_begin", **observed)
                    try:
                        result = original_generate(*args, **kwargs)
                    except BaseException as error:
                        emit("generate_error", error_type=type(error).__name__, **observed)
                        raise
                    # Observation pass only: a token copy does not replace/mutate result.
                    emit("generate_end", raw_generated_token_ids=result.tolist(), **observed)
                    return result
                model.generate = generate
                wrapped_models.add(identity)
            return model
        engine.model_for = model_for
        for command in ("run", "run_batch"):
            original = getattr(engine, command)
            def observed_request(request, _original=original, _command=command):
                require(not active, "Only one in-flight request")
                active.update(command=_command, id=request.get("id"),
                              source=request.get("source"), target=request.get("target"))
                emit("request_begin", request=dict(active))
                try:
                    response = _original(request)
                    emit("request_end", request=dict(active), code=response.get("code"),
                         text=response.get("text"),
                         items=response.get("items"))
                    return response
                finally:
                    active.clear()
            setattr(engine, command, observed_request)
        emit("observer_ready", worker_path=str(worker), worker_sha256=sha(worker),
             observer_sha256=sha(script), config_sha256=sha(config_path),
             executable=str(Path(sys.executable).resolve()))
        module.serve(engine, sys.stdin.buffer, sys.stdout)
        emit("observer_finished")

if __name__ == "__main__":
    main()
