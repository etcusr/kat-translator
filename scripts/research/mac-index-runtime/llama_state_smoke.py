#!/usr/bin/env python3
"""Exercise the real TranslationRuntime C ABI in a fresh isolated process.

One process loads one library/model. Run separately for old MTP2, new MTP2 and
new target-only decoding, then compare full outputs. The trace library reports
accepted/rejected drafts; ordinary libraries must be used for timing results.
No application preferences, installed models, signing, or production pins change.
"""
import argparse
import ctypes as c
import hashlib
import json
import math
import platform
import subprocess
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SUFFIX = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
CASES = [
    {"id": "en-negation", "target": "ru", "text": "Do not switch off the router until the update has finished."},
    {"id": "ru-condition", "target": "en", "text": "Если поезд задержится, позвоните Анне, а не Борису."},
    {"id": "en-number", "target": "ru", "text": "The package weighs 12.5 kilograms and contains 24 sealed bottles."},
    {"id": "ru-time", "target": "en", "text": "Встреча начнётся завтра в половине восьмого утра."},
    {"id": "en-roles", "target": "ru", "text": "Alice lent her bicycle to Bob, who returned it to her on Tuesday."},
    {"id": "ru-list", "target": "en", "text": "Список покупок:\n1. Два яблока.\n2. Три груши.\n3. Один лимон."},
    {"id": "en-unicode", "target": "ru", "text": "The sign says “Café № 7” — it is open until 18:30."},
    {"id": "ru-last-sentence", "target": "en", "text": "Первая коробка синяя. Вторая коробка красная. Не открывайте вторую коробку."},
]
# Frozen before execution. RU -> EN keeps the expected translation shorter than
# the source token count. The native count must be 513..1152, otherwise this
# attempt is fixture_insufficient and may not silently change its input.
LONG_TARGET = "en"
LONG_TEXT = "\n\n".join(
    "Запись %d. В понедельник курьер привёз двенадцать коробок. "
    "Четыре коробки оставили у входа, а остальные перенесли на склад. "
    "Не вскрывайте синюю коробку до проверки. "
    "Сотрудник записал массу каждого пакета и сообщил результат Анне. "
    "Отчёт нужно отправить завтра утром." % i for i in range(1, 9)
)
GUARD_BUDGET = 4


class FixtureInsufficient(RuntimeError):
    """The frozen fixture cannot establish its intended coverage."""


def clean_success(result):
    return (result["code"] == 0 and bool(result["output"])
            and not result["partial_changed_after_return"] and not result["watchdog_triggered"])


def cancel_passed(result, mode):
    if (result["code"] != 2 or result["output"] != "" or
            result["partial_changed_after_return"] or result["watchdog_triggered"]):
        return False
    if mode == "prefill":
        trace = result["trace"]
        return (result["cancel_reason"] == "observed_prefill_batch" and
                trace.get("prefill_batches") == 1 and trace.get("prefill_cancelled") == 1)
    if mode == "partial":
        first, cancelled = result["first_polled_partial_seconds"], result["cancel_requested_seconds"]
        return (result["cancel_reason"] == "partial" and first is not None
                and cancelled is not None and first <= cancelled)
    return result["cancel_reason"] == "before" and result["cancel_requested_seconds"] == 0.0


def prefix(target):
    return "<|im_start|>user\n请将以下文本翻译为" + {"en": "英语", "ru": "俄语"}[target] + "，直接输出翻译结果，不要进行任何解释。\n\n"


def sha(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


class API:
    def __init__(self, library, model, metrics, request_timeout=45.0):
        self.lib = c.CDLL(str(library))
        self.model = model
        self.request_timeout = request_timeout
        L = self.lib
        L.ot_mt_load.argtypes = [c.c_char_p]
        L.ot_mt_load.restype = c.c_void_p
        L.ot_mt_free.argtypes = [c.c_void_p]
        L.ot_mt_flag_create.restype = c.c_void_p
        L.ot_mt_flag_cancel.argtypes = [c.c_void_p]
        L.ot_mt_flag_free.argtypes = [c.c_void_p]
        L.ot_mt_count.argtypes = [c.c_void_p, c.c_char_p, c.c_char_p, c.c_char_p]
        L.ot_mt_count.restype = c.c_int
        L.ot_mt_run.argtypes = [c.c_void_p, c.c_char_p, c.c_char_p, c.c_char_p, c.c_void_p,
                               c.c_char_p, c.c_size_t, c.POINTER(c.c_double)]
        L.ot_mt_run.restype = c.c_int
        L.ot_mt_partial.argtypes = [c.c_void_p, c.c_char_p, c.c_size_t]
        L.ot_mt_partial.restype = c.c_int
        self.metrics_lib = c.CDLL(str(metrics))
        self.metrics_lib.kat_metrics.argtypes = [c.POINTER(c.c_double)]
        self.metrics_lib.kat_metrics.restype = c.c_int
        self.h = None
        self.trace_version = 0
        version = getattr(L, "ot_mt_trace_version", None)
        if version is not None:
            version.argtypes = []; version.restype = c.c_int
            self.trace_version = version()
            if self.trace_version != 2:
                raise RuntimeError("Unsupported diagnostic trace protocol")
            L.ot_mt_trace_configure.argtypes = [c.c_int, c.c_int]
            L.ot_mt_trace_configure.restype = None
            for name in ("prefill_batches", "prefill_cancelled", "effective_budget", "budget_hits"):
                fn = getattr(L, "ot_mt_trace_" + name)
                fn.argtypes = []; fn.restype = c.c_int
            L.ot_mt_trace_cancel_seconds.argtypes = []
            L.ot_mt_trace_cancel_seconds.restype = c.c_double
        for name in ("ot_mt_free", "ot_mt_flag_cancel", "ot_mt_flag_free"):
            getattr(L, name).restype = None

    def metrics(self):
        values = (c.c_double * 5)()
        code = self.metrics_lib.kat_metrics(values)
        if code != 0 or any(not math.isfinite(x) or x < 0 for x in values):
            raise RuntimeError("Invalid native metrics")
        return dict(zip(["footprint", "resident", "resident_process_peak", "thermal", "metal_allocated"],
                        map(int, values)))

    def load(self):
        if self.h:
            raise RuntimeError("Model is already loaded")
        started = time.perf_counter()
        self.h = self.lib.ot_mt_load(str(self.model).encode())
        if not self.h:
            raise RuntimeError("Model load failed")
        return {"seconds": time.perf_counter() - started, "metrics": self.metrics()}

    def close(self):
        if self.h:
            self.lib.ot_mt_free(self.h)
            self.h = None

    def partial(self):
        output = c.create_string_buffer(65536)
        n = self.lib.ot_mt_partial(self.h, output, len(output))
        if n < 0 or n >= len(output):
            raise RuntimeError("Invalid partial buffer length")
        return output.value

    def count(self, text, target):
        return self.lib.ot_mt_count(self.h, prefix(target).encode(), text.encode(), SUFFIX.encode())

    def run(self, text, target, capacity=65536, cancel=None, output_budget_limit=0):
        if (cancel == "prefill" or output_budget_limit) and self.trace_version != 2:
            raise RuntimeError("Observed prefill/budget guard requires a separate protocol-2 trace library")
        if self.trace_version:
            self.lib.ot_mt_trace_configure(1 if cancel == "prefill" else 0, output_budget_limit)
        flag = self.lib.ot_mt_flag_create()
        if not flag:
            raise RuntimeError("Cancellation allocation failed")
        output = c.create_string_buffer(capacity)
        first = c.c_double(-1)
        previous = self.partial()
        stop = threading.Event()
        requested = []
        first_partial = []
        watchdog = []
        samples = [self.metrics()]
        monitor_errors = []
        start = time.perf_counter()
        if cancel == "before":
            self.lib.ot_mt_flag_cancel(flag)
            requested.append(dict(reason="before", seconds=0.0))

        def monitor():
            try:
                while not stop.wait(0.01):
                    elapsed = time.perf_counter() - start
                    current = self.partial()
                    if current and current != previous and not first_partial:
                        first_partial.append(elapsed)
                    reason = None
                    if elapsed >= self.request_timeout:
                        watchdog.append(elapsed)
                        reason = "watchdog"
                    elif cancel == "partial" and first_partial:
                        reason = "partial"
                    if reason is not None and not requested:
                        self.lib.ot_mt_flag_cancel(flag)
                        requested.append(dict(reason=reason, seconds=elapsed))
                    if len(samples) == 1 or elapsed - samples[-1].get("sample_seconds", 0) >= .1:
                        sample = self.metrics()
                        sample["sample_seconds"] = elapsed
                        samples.append(sample)
            except BaseException as error:
                monitor_errors.append(repr(error))
                self.lib.ot_mt_flag_cancel(flag)

        thread = threading.Thread(target=monitor, daemon=True)
        thread.start()
        try:
            code = self.lib.ot_mt_run(self.h, prefix(target).encode(), text.encode(),
                                      SUFFIX.encode(), flag, output, capacity, c.byref(first))
            finished = time.perf_counter()
        finally:
            stop.set()
            thread.join()
            self.lib.ot_mt_flag_free(flag)
        trace = {}
        if self.trace_version:
            trace = {name:getattr(self.lib, "ot_mt_trace_" + name)() for name in
                     ("prefill_batches", "prefill_cancelled", "cancel_seconds", "effective_budget", "budget_hits")}
            trace.update(protocol=self.trace_version, configured_output_budget=output_budget_limit,
                         cancel_timing_origin="native ot_mt_run entry; separate from Python request clock",
                         prefill_hook="after successful prefill batch API return; between batches, not inside a kernel")
        samples.append(self.metrics())
        stable = self.partial()
        time.sleep(.025)
        late_change = self.partial() != stable
        time.sleep(.05)
        late_change = late_change or self.partial() != stable
        raw = output.value
        decoded = raw.decode("utf-8", errors="strict")
        if monitor_errors:
            raise RuntimeError("Monitor failed: " + "; ".join(monitor_errors))
        watchdog_triggered = bool(watchdog) or finished - start >= self.request_timeout
        reason = "watchdog" if watchdog_triggered else (
            "observed_prefill_batch" if trace.get("prefill_cancelled") else
            requested[0]["reason"] if requested else None)
        cancellation_time = requested[0]["seconds"] if requested else None
        fields = ["footprint", "resident", "resident_process_peak", "thermal", "metal_allocated"]
        return {
            "code": code, "output": decoded, "output_sha256": hashlib.sha256(raw).hexdigest(),
            "seconds": finished - start, "first_token_seconds": first.value,
            "first_polled_partial_seconds": first_partial[0] if first_partial else None,
            "cancel_reason": reason, "watchdog_triggered": watchdog_triggered,
            "cancel_requested_seconds": cancellation_time,
            "cancel_return_seconds": finished - start - cancellation_time if cancellation_time is not None else None,
            "partial_changed_after_return": late_change,
            "partial_after_return_hex": stable.hex(), "trace": trace,
            "metrics_before": samples[0], "metrics_after": samples[-1],
            "memory_peak": {key: max(s[key] for s in samples) for key in fields},
            "sample_count": len(samples),
        }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library", type=Path, required=True)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--compare", type=Path,
                        help="Previously completed smoke JSONL with identical ordinary cases")
    parser.add_argument("--suite", choices=("basic", "full"), default="full",
                        help="Full requires diagnostic protocol 2; basic exercises the uninstrumented ABI and output parity")
    parser.add_argument("--request-timeout", type=float, default=45.0)
    parser.add_argument("--context-exhaustion", action="store_true",
                        help="Attempt the frozen natural numeric context-boundary fixture; early EOS is insufficient coverage")
    args = parser.parse_args()
    if not math.isfinite(args.request_timeout) or not 1 <= args.request_timeout <= 600:
        parser.error("--request-timeout must be finite and between 1 and 600 seconds")
    if args.context_exhaustion and args.suite != "full":
        parser.error("Natural context-boundary attribution requires the full diagnostic suite")
    if args.output.exists():
        parser.error("Output exists; preserve the previous attempt")
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        parser.error("This test is restricted to arm64 macOS")
    brand = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    if brand != "Apple M1 Max":
        parser.error("This test is restricted to the owner's M1 Max")
    comparison = None
    if args.compare:
        records = [json.loads(line) for line in args.compare.read_text().splitlines()]
        if not records or records[-1].get("type") != "completed" or not records[-1].get("passed"):
            parser.error("Comparison run is incomplete or failed")
        if records[0].get("corpus") != CASES:
            parser.error("Comparison run has different source texts")
        comparison = {row["id"]: row["output"] for row in records if row.get("type") == "case"}
        if set(comparison) != {item["id"] for item in CASES}:
            parser.error("Comparison run has different cases")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    api = None
    failures = []
    fixture_blocked = False
    coverage = dict(observed_prefill="not_requested", output_budget_guard="not_requested",
                    natural_context_boundary="not_requested")
    numeric = ", ".join(map(str, range(1, 301)))
    overflow = "word " * 2000
    with args.output.open("x") as stream:
        def save(row):
            stream.write(json.dumps(row, ensure_ascii=False, allow_nan=False) + "\n")
            stream.flush()

        def check(name, passed, **details):
            save(dict(type="check", name=name, passed=bool(passed), **details))
            if not passed:
                failures.append(name)
            print(name, "PASS" if passed else "FAIL", flush=True)

        def fresh_long_reference():
            save(dict(type="loaded", purpose="fresh_long_reference", **api.load()))
            tokens = api.count(LONG_TEXT, LONG_TARGET)
            save(dict(type="fixture_shape", id="long-reference", prompt_tokens=tokens,
                      required_min_exclusive=512, required_max_inclusive=1152))
            if not 512 < tokens <= 1152:
                raise FixtureInsufficient("Frozen long fixture is not 513..1152 prompt tokens")
            result = api.run(LONG_TEXT, LONG_TARGET)
            save(dict(type="reference", id="fresh-long", text=LONG_TEXT, target=LONG_TARGET, **result))
            if not clean_success(result):
                raise FixtureInsufficient("Fresh long reference did not complete with code 0; no cancellation recovery claim")
            api.close()
            save(dict(type="unloaded", purpose="fresh_long_reference", metrics=api.metrics()))
            return result["output"]

        try:
            save(dict(type="metadata", label=args.label, started=time.time(), host_cpu=brand,
                      os=platform.mac_ver()[0], library=str(args.library),
                      library_sha256=sha(args.library), model=str(args.model),
                      model_bytes=args.model.stat().st_size, model_sha256=sha(args.model),
                      script_sha256=sha(__file__), metrics_sha256=sha(args.metrics),
                      comparison=str(args.compare) if args.compare else None,
                      request_timeout_seconds=args.request_timeout, suite=args.suite,
                      corpus=CASES, corpus_sha256=hashlib.sha256(
                          json.dumps(CASES, ensure_ascii=False, sort_keys=True).encode()).hexdigest(),
                      lifecycle_fixtures=dict(long_text=LONG_TEXT, long_target=LONG_TARGET,
                          input_overflow=overflow, numeric_context_attempt=numeric,
                          explicit_trace_output_budget=GUARD_BUDGET),
                      scope="C ABI functional smoke; timing is diagnostic, not A/B evidence",
                      prefill_scope="Cancellation after an observed successful prefill batch API return, between batches; no in-kernel interruption claim"))
            api = API(args.library.resolve(), args.model.resolve(), args.metrics.resolve(), args.request_timeout)
            if args.suite == "full" and api.trace_version != 2:
                raise RuntimeError("Full suite requires the separate protocol-2 diagnostic wrapper")
            long_reference = fresh_long_reference() if args.suite == "full" else None
            save(dict(type="loaded", purpose="main_suite_fresh_handle", **api.load()))
            ordinary = {}
            for item in CASES:
                result = api.run(item["text"], item["target"])
                ordinary[item["id"]] = result["output"]
                save(dict(type="case", **item, **result))
                check("output-" + item["id"], clean_success(result))
                if comparison is not None:
                    check("parity-" + item["id"], result["output"] == comparison[item["id"]],
                          other_output=comparison[item["id"]])
            first_case = CASES[0]
            reference = ordinary[first_case["id"]]

            def recovery(name, text=None, target=None, expected=None, reference_id=None):
                text = first_case["text"] if text is None else text
                target = first_case["target"] if target is None else target
                expected = reference if expected is None else expected
                result = api.run(text, target)
                check(name, clean_success(result) and result["output"] == expected,
                      input_text=text, input_target=target,
                      reference_id=reference_id or "first_case_on_main_fresh_handle", **result)

            modes = ("before", "prefill", "partial") if args.suite == "full" else ("before", "partial")
            for mode in modes:
                use_long = args.suite == "full" and mode != "before"
                text = LONG_TEXT if use_long else first_case["text"]
                target = LONG_TARGET if use_long else first_case["target"]
                result = api.run(text, target, cancel=mode)
                if mode == "partial" and clean_success(result) and result["first_polled_partial_seconds"] is None:
                    save(dict(type="coverage", name="after_partial_cancel", status="fixture_insufficient",
                              reason="Request completed before a new partial was observed", **result))
                    raise FixtureInsufficient("No partial-output cancellation opportunity was observed")
                check("cancel-" + ("after-observed-prefill-batch" if mode == "prefill" else mode),
                      cancel_passed(result, mode), input_text=text, input_target=target, **result)
                if mode == "prefill":
                    coverage["observed_prefill"] = "passed" if cancel_passed(result, mode) else "failed"
                recovery("same-input-recovery-" + mode, text, target,
                         long_reference if use_long else reference,
                         "fresh-long" if use_long else "first_case_on_main_fresh_handle")
                if use_long:
                    recovery("short-reuse-after-" + mode)
            result = api.run(overflow, "ru", cancel="before")
            check("pre-cancel-before-input-validation", cancel_passed(result, "before"), **result)
            recovery("recovery-pre-cancel-overflow")
            result = api.run(first_case["text"], first_case["target"], capacity=2)
            check("small-output-buffer", result["code"] == 1 and result["output"] == ""
                  and not result["watchdog_triggered"], **result)
            recovery("recovery-small-output-buffer")
            result = api.run(overflow, "ru")
            check("input-overflow", result["code"] == 1 and result["output"] == ""
                  and not result["watchdog_triggered"], **result)
            recovery("recovery-input-overflow")
            if args.suite == "full":
                result = api.run(LONG_TEXT, LONG_TARGET, capacity=2)
                check("long-prefill-output-buffer-limit", result["code"] == 1 and result["output"] == ""
                      and result["trace"].get("prefill_batches", 0) >= 2
                      and not result["watchdog_triggered"], **result)
                recovery("recovery-long-prefill-buffer-limit")
                result = api.run(first_case["text"], first_case["target"], output_budget_limit=GUARD_BUDGET)
                save(dict(type="guard_result", name="explicit_output_budget", **result))
                if clean_success(result):
                    raise FixtureInsufficient("Short fixture reached EOS before the explicitly configured output budget")
                guard_passed = (result["code"] == 1 and result["output"] == ""
                    and not result["watchdog_triggered"]
                    and result["trace"].get("effective_budget") == GUARD_BUDGET
                    and result["trace"].get("budget_hits") == 1)
                check("explicit-output-budget-guard", guard_passed,
                      scope="Research output-budget override; not physical context exhaustion", **result)
                coverage["output_budget_guard"] = "passed" if guard_passed else "failed"
                recovery("recovery-explicit-output-budget")
            if args.context_exhaustion:
                tokens = api.count(numeric, "ru")
                if not 0 < tokens <= 1536:
                    coverage["natural_context_boundary"] = "fixture_insufficient"
                    save(dict(type="coverage", name="natural_context_boundary", status="fixture_insufficient",
                              prompt_tokens=tokens, reason="Input does not fit the normal input budget"))
                else:
                    result = api.run(numeric, "ru")
                    if clean_success(result):
                        status = "fixture_insufficient"
                        reason = "Natural EOS arrived before the context budget; this is not a runtime failure or a passed context-boundary test"
                    elif (result["code"] == 1 and result["output"] == "" and not result["watchdog_triggered"]
                          and result["trace"].get("configured_output_budget") == 0
                          and result["trace"].get("budget_hits") == 1):
                        status = "observed_native_context_budget"
                        reason = "Native output-budget guard reached without a research override"
                    else:
                        status = "unattributed_failure"
                        reason = "Return code alone does not establish context-boundary coverage"
                        check("natural-context-attribution", False, **result)
                    coverage["natural_context_boundary"] = status
                    save(dict(type="coverage", name="natural_context_boundary", status=status,
                              reason=reason, prompt_tokens=tokens, **result))
                    recovery("recovery-natural-context-attempt")
            api.close()
            save(dict(type="unloaded", purpose="main_suite", metrics=api.metrics()))
            save(dict(type="reloaded", **api.load()))
            recovery("recovery-after-unload-reload")
            api.close()
            save(dict(type="completed", passed=not failures, failures=failures, coverage=coverage,
                      finished=time.time(), metrics=api.metrics()))
        except FixtureInsufficient as error:
            fixture_blocked = True
            save(dict(type="blocked", status="fixture_insufficient", error=str(error),
                      failures=failures, coverage=coverage, finished=time.time()))
        except BaseException as error:
            save(dict(type="failed", error_type=type(error).__name__, error=str(error),
                      finished=time.time()))
            raise
        finally:
            if api:
                api.close()
    if fixture_blocked:
        raise SystemExit(3)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
