#!/usr/bin/env python3
"""Independent stdlib-only E06 completed hosted-app evidence audit. Never loads model/runtime code."""
import argparse
import collections
import hashlib
import json
import math
import pathlib
import plistlib
import sys
import time

P = pathlib.Path
ROOT = P("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
HELPER_SHA = "9a2f14f0b2dfaee4c1652082903ff1732d543d85267cc368ea955380054293fa"
CORPUS_SHA = "2688770bf149a312e84ccb6de3826ab0ae54565c8c44ac02b5d46be8de647ee1"
MAX_SMALL = 16 * 1024 * 1024
MEMORY_KEYS = ("footprintBytes", "residentBytes", "lifetimeFootprintPeakBytes", "lifetimeResidentPeakBytes")
COUNTERS = ("creates", "prepareCalls", "prepareSuccesses", "cacheHits", "evictions", "frees",
            "systemPressureEvents", "injectedPressureEvents")
CAPACITIES = [1, 2, 2, 1, 1, 2, 1]
PAIRS = [[0, 1], [3, 2], [4, 5]]
PREFIX = "MacRuntimeTests/OpusGPUIntegrationTests/"
MEASURED = PREFIX + "testRealDirectionResidencyMeasuredBlock"
FUNCTIONAL = [PREFIX + "testRealDirectionResidencyLifecycle", PREFIX + "testRealDirectionResidencyQueuedCancelRecovery"] + [
    "MacRuntimeTests/OpusRoutingTests/" + name for name in (
        "testSwitchingRoutesTranslationAndUnloadsPreviousEngine",
        "testDirectionLRURetainsPreparedOutputsAndNeverCreatesThirdContext",
        "testFailedPreparationDoesNotBecomeAHitOrDestroyUnrelatedWarmDirection",
        "testDirectionIdentityChangesCannotReuseStalePreparedWeights",
        "testPressureKeepsActiveOutputAndTrimsSpareThenIdleContextWithoutCancellation",
        "testCoalescedWarningThenNormalStillTrimsIdleCache",
        "testDirectionOwnerDefaultsAndPressureSubscriptionReleaseWithoutWeights",
        "testCatalogDirectionLeaseForwardsReadyAndUnloadsOnModelSwitch",
        "testPendingCancellationRejectsOutputAndAllowsTheNextSubmission")]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def finite(value, positive=False):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and (value > 0 if positive else value >= 0)


def percentile(values, fraction):
    ordered = sorted(values)
    require(bool(ordered), "Empty percentile sample")
    return ordered[max(0, math.ceil(len(ordered) * fraction) - 1)]


def stats(rows):
    full = [x["full_request_seconds"] for x in rows]
    backend = [x["backend_processing_seconds"] for x in rows]
    return dict(requests=len(rows), full_wall_sum_seconds=sum(full),
                full_wall_mean_ms=1000 * sum(full) / len(full),
                full_wall_p50_ms=1000 * percentile(full, .50),
                full_wall_p95_ms=1000 * percentile(full, .95),
                full_wall_min_ms=1000 * min(full), full_wall_max_ms=1000 * max(full),
                backend_p50_ms=1000 * percentile(backend, .50),
                backend_p95_ms=1000 * percentile(backend, .95), first_token_seconds=None)


def delta(baseline, candidate):
    return 100 * (sum(x["full_request_seconds"] for x in candidate) /
                  sum(x["full_request_seconds"] for x in baseline) - 1)


def peaks(samples):
    require(bool(samples), "Empty memory samples")
    return dict(sample_count=len(samples),
                sampled_footprint_peak_bytes=max(s["footprintBytes"] for s in samples),
                sampled_resident_peak_bytes=max(s["residentBytes"] for s in samples),
                reported_lifetime_footprint_peak_bytes=max(s["lifetimeFootprintPeakBytes"] for s in samples),
                reported_lifetime_resident_peak_bytes=max(s["lifetimeResidentPeakBytes"] for s in samples),
                thermal_states=sorted({s["thermalState"] for s in samples}))


class Audit:
    def __init__(self):
        self.inputs = {}
        self.check_count = 0

    def check(self, ok, message):
        self.check_count += 1
        require(ok, message)

    def data(self, path, expected=None):
        path = P(path).resolve()
        self.check(path.is_file() and path.stat().st_size <= MAX_SMALL, "Small evidence file required: " + str(path))
        data = path.read_bytes()
        record = dict(path=str(path), bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
        if expected is not None:
            self.check(record["sha256"] == expected["sha256"], "Evidence SHA changed: " + str(path))
            if "bytes" in expected:
                self.check(record["bytes"] == expected["bytes"], "Evidence size changed: " + str(path))
        if str(path) in self.inputs:
            self.check(self.inputs[str(path)] == record, "Evidence changed during audit: " + str(path))
        self.inputs[str(path)] = record
        return data

    def read(self, path, expected=None):
        return json.loads(self.data(path, expected))

    def verify_record(self, record):
        return self.data(record["path"], record)

    def cache(self, value, capacity, *, timed=False, unloaded=False):
        self.check(value["configuredCapacity"] == capacity, "Configured capacity mismatch")
        self.check(value["peakLiveContexts"] <= capacity, "More live contexts than configured")
        self.check(value["creates"] - value["frees"] == value["liveContexts"], "Create/free/live accounting mismatch")
        self.check(0 <= value["preparedContexts"] <= value["liveContexts"] <= capacity, "Invalid resident counts")
        self.check(value.get("activeContextID") is None, "A completed request retains an active handle")
        for key in COUNTERS:
            self.check(isinstance(value[key], int) and value[key] >= 0, "Invalid cache counter " + key)
        self.check(value["droppedEvents"] == 0, "Dropped cache events")
        if timed:
            self.check(value["memoryPressureSourceRegistered"] == (capacity > 1), "Pressure listener mismatch")
            self.check(value["pressureState"] == "normal", "Timed request pressure was not normal")
            self.check(value["effectiveCapacity"] == capacity, "Effective timed capacity changed")
            self.check(value["injectedPressureEvents"] == 0 and value["events"] == [], "Timed block injection/event recording")
        if unloaded:
            self.check(value["liveContexts"] == value["preparedContexts"] == 0, "Unload retained contexts")
            self.check(value["creates"] == value["frees"], "Unload leaked native handles")

    def memory(self, samples, app_pid, *, bounded=False):
        self.check(bool(samples), "No memory samples")
        if bounded:
            self.check(len(samples) <= 4096, "Sampler bound exceeded")
        self.check(all(samples[i]["uptime"] <= samples[i + 1]["uptime"] for i in range(len(samples) - 1)),
                   "Memory samples out of time order")
        for sample in samples:
            self.check(sample["pid"] == app_pid, "Memory sample from another app PID")
            self.check(finite(sample["uptime"], positive=True), "Invalid sample time")
            self.check(all(isinstance(sample[k], int) and sample[k] >= 0 for k in MEMORY_KEYS), "Invalid memory values")
            self.check(sample["thermalState"] in (0, 1), "Measured thermal state invalid")

    def finish_inputs(self):
        for record in list(self.inputs.values()):
            self.verify_record(record)


def one(rows, kind, audit):
    matching = [x for x in rows if x.get("type") == kind]
    audit.check(len(matching) == 1, "Expected one " + kind + " row")
    return matching[0]


def functional(rows, audit, cases):
    audit.check(collections.Counter(x["type"] for x in rows) ==
                {"functional_output": 5, "functional_completed": 1, "queued_cancel_completed": 1},
                "Functional row coverage mismatch")
    done = one(rows, "functional_completed", audit)
    queued = one(rows, "queued_cancel_completed", audit)
    app_pid = done["pid"]
    audit.check(queued["pid"] == app_pid and done["worker_pid"] is None, "Functional app/worker PID mismatch")
    outputs = [x for x in rows if x["type"] == "functional_output"]
    third = dict(id="e06-pool-C", source="ru", target="de", text="Отнесите белую коробку к двери номер шесть.")
    expected_sequence = [cases[0], cases[1], cases[0], third, cases[1]]
    audit.check([x["input"] for x in outputs] == expected_sequence, "Actual A,B,A,C,B sequence changed")
    by_id = {}
    for row in outputs:
        audit.check(row["case"] == "lru" and isinstance(row["output"], str) and bool(row["output"]), "Invalid LRU response")
        if row["input"]["id"] in by_id:
            audit.check(by_id[row["input"]["id"]] == row["output"], "LRU/recovery output changed")
        by_id[row["input"]["id"]] = row["output"]
        audit.cache(row["cache"], 2)
    lru = done["lru"]
    audit.cache(lru, 2)
    audit.check([row["cache"]["creates"] for row in outputs] == [1, 2, 2, 3, 4], "Actual LRU create sequence changed")
    audit.check([row["cache"]["prepareSuccesses"] for row in outputs] == [1, 2, 2, 3, 4], "Actual LRU prepare sequence changed")
    audit.check([row["cache"]["cacheHits"] for row in outputs] == [0, 0, 1, 1, 1], "Actual LRU hit sequence changed")
    audit.check(lru["prepareCalls"] == lru["prepareSuccesses"] == lru["creates"] == 4, "LRU prepare counts changed")
    audit.check(lru["evictions"] == 2 and lru["liveContexts"] == lru["preparedContexts"] == 2, "LRU residency mismatch")
    audit.check([e["key"]["direction"] for e in lru["events"] if e["kind"] == "evict"] ==
                ["cat_oci_spa-en", "en-es"], "LRU eviction order changed")
    audit.check(lru["memoryPressureSourceRegistered"] is True, "Functional pressure listener absent")
    audit.cache(done["after_cancel"], 2)
    audit.check(done["after_cancel"]["liveContexts"] == 2, "Cancellation lost resident directions")
    atext = by_id[cases[0]["id"]]
    audit.check(done["cancel_recovery_outputs"] == [atext] * 8, "Cancellation same-input recovery mismatch")
    audit.check(done["pressure_outputs"] == [atext] * 4, "Injected pressure changed request outputs")
    pressure = done["pressure"]
    audit.cache(pressure, 2, unloaded=True)
    audit.check(pressure["pressureState"] == "normal" and pressure["injectedPressureEvents"] > 0,
                "Injected warning/normal not observed")
    pinned = None
    prior_sequence = -1
    for event in pressure["events"]:
        audit.check(event["sequence"] > prior_sequence, "Cache event order not strictly increasing")
        prior_sequence = event["sequence"]
        audit.check(event["liveContexts"] <= 2, "Functional event created a third live context")
        if event["kind"] == "pin":
            audit.check(pinned is None and event.get("contextID") is not None, "Overlapping/invalid active handle pin")
            pinned = event["contextID"]
        elif event["kind"] == "free":
            audit.check(event.get("contextID") != pinned, "Pinned handle freed")
        elif event["kind"] == "release":
            audit.check(event.get("contextID") == pinned and pinned is not None, "Handle release mismatch")
            pinned = None
    audit.check(pinned is None, "Functional trace ends with a pinned handle")
    audit.cache(done["final"], 2, unloaded=True)
    audit.check(queued["input"] == cases[0] and queued["recovery_output"] == atext, "Queued cancellation same-input recovery mismatch")
    audit.cache(queued["cancelled"], 2, unloaded=True)
    audit.check(queued["cancelled"]["creates"] == queued["cancelled"]["prepareCalls"] == 0, "Queued cancelled request reached native load")
    audit.cache(queued["recovery"], 2)
    audit.check(queued["recovery"]["creates"] == queued["recovery"]["prepareCalls"] ==
                queued["recovery"]["prepareSuccesses"] == 1, "Fresh request after queued cancellation failed")
    audit.cache(queued["after_unload"], 2, unloaded=True)
    return dict(app_pid=app_pid, worker_pid=None, lru_inputs=[x["input"] for x in outputs],
                lru_full_outputs=[x["output"] for x in outputs],
                lru=lru, after_cancel=done["after_cancel"], pressure=pressure, final=done["final"],
                queued_cancel=queued, cancel_recovery_outputs=done["cancel_recovery_outputs"],
                pressure_outputs=done["pressure_outputs"],
                cancellation_scope=done["cancellation_scope"], pressure_scope=done["pressure_scope"],
                functional_request_count_not_inferred=True), by_id


def target_in(value):
    targets = [target for config in value.get("TestConfigurations", []) for target in config.get("TestTargets", [])
               if target.get("BlueprintName") == "MacRuntimeTests" or target.get("TargetName") == "MacRuntimeTests"]
    if not value.get("TestConfigurations"):
        targets = [value["MacRuntimeTests"]]
    require(len(targets) == 1, "Unexpected xctestrun runtime target count")
    return targets[0]


def run_audit(series, native_reference):
    audit = Audit()
    state = audit.read(series / "state.json")
    audit.check(state["status"] == "completed", "Only completed series can receive the completed-evidence audit")
    schedule = audit.read(series / "schedule.json", state["schedule"])
    audit.verify_record(schedule["adapter"])
    audit.check(schedule["adapter"]["sha256"] == HELPER_SHA, "Unexpected frozen E06 helper")
    audit.verify_record(schedule["prepared"])
    launch = audit.read(schedule["parent_launch"]["path"], schedule["parent_launch"])
    resource_receipt = launch["resource_receipt"]
    resource_data = audit.read(resource_receipt["path"], resource_receipt)
    policy = schedule["runtime_loading_policy"]
    audit.check(policy["resource_receipt"] == resource_receipt, "Dyld policy uses another resource receipt")
    audit.check(policy["native"]["sha256"] == resource_data["files"]["Frameworks/OpusRuntime.framework/OpusRuntime"],
                "Scheduled embedded native pin differs from sealed resource receipt")
    fixture = audit.read(schedule["fixtures"]["path"], schedule["fixtures"])
    audit.check(fixture["status"] == "completed" and len(fixture["files"]) == 15 and len(fixture["receipts"]) == 3,
                "Fixture coverage/status mismatch")
    audit.check(collections.Counter(x["mode"] for x in fixture["files"]) ==
                {"fresh_APFS_clone": 10, "retained_public_copy_read_only": 5}, "Fixture clone/reuse modes changed")
    # Verify only small fixture receipts. The runner's before/after record covers its actual model checks.
    for receipt in fixture["receipts"]:
        audit.verify_record(receipt)
    corpus = audit.read(schedule["corpus"]["path"], schedule["corpus"])
    audit.check(schedule["corpus"]["sha256"] == CORPUS_SHA, "Frozen corpus changed")
    cases = corpus["cases"]
    ids = ["e06-en-es-one", "e06-es-en-one", "e06-en-es-two", "e06-es-en-two"]
    audit.check([x["id"] for x in cases] == ids, "Four frozen case identities changed")
    audit.check([x["source"] + "-" + x["target"] for x in cases] == ["en-es", "es-en", "en-es", "es-en"],
                "Corpus is no longer strict directional alternation")
    audit.check(schedule["pair_indices"] == PAIRS and schedule["drift_indices"] == [0, 6], "Pair/drift schedule changed")
    audit.check(schedule["measured_blocks"] == 7 and schedule["measured_per_block"] == 40 and
                schedule["paired_per_variant"] == 120 and schedule["total_measured"] == 280 and
                schedule["warmup_conditioning"] == 42, "Scheduled counts changed")
    specs = schedule["runs"]
    runstates = state["runs"]
    audit.check(len(specs) == len(runstates) == 8, "Expected functional plus seven blocks")
    audit.check([x["capacity"] for x in specs] == [None] + CAPACITIES, "Capacity sequence changed")
    audit.check(specs[0]["tests"] == FUNCTIONAL and all(x["tests"] == [MEASURED] for x in specs[1:]),
                "Selected tests changed")
    source_before, source_after = state["source_before"], state["source_after"]
    audit.check(source_before == source_after, "Runner source/settings before/after changed")
    audit.check(len(source_before["source_sha256"]) == 1413, "Unexpected copied-source count")
    audit.check(state["fixtures_before"] == state["fixtures_after"], "Runner fixture before/after changed")
    audit.check(state["fixtures_before"] == dict(files=15, receipts=3, sha256=schedule["fixtures"]["sha256"]),
                "Fixture verification receipt mismatch")
    blocks = []
    summaries = []
    all_outputs = {}
    functional_result = None
    functional_outputs = None
    case_lookup = {x["id"]: x for x in cases}
    for spec, entry in zip(specs, runstates):
        ident, capacity = spec["id"], spec["capacity"]
        audit.check(entry["id"] == ident and entry["capacity"] == capacity and entry["status"] == "completed",
                    "Run identity/state mismatch")
        audit.check(entry["exit_code"] == 0 and entry["summary_exit_code"] == 0, "Nonzero test/summary exit")
        testplist = plistlib.loads(audit.verify_record(spec["xctestrun"]))
        target = target_in(testplist)
        audit.check(target["OnlyTestIdentifiers"] == [x.split("/", 1)[1] for x in spec["tests"]],
                    "Actual xctestrun test selectors changed")
        audit.check(str(P(target["TestHostPath"]) / "Contents/Frameworks") == policy["first_search_path"],
                    "Scheduled framework-first path is not inside the actual app")
        for envkey in ("EnvironmentVariables", "TestingEnvironmentVariables"):
            env = target[envkey]
            audit.check(env["KAT_E06_APP_TEST"] == "1" and env["KAT_E06_BLOCK_ID"] == ident, "App opt-in/block changed")
            audit.check(env["KAT_E06_CORPUS_SHA256"] == CORPUS_SHA and env["KAT_E06_CORPUS_PATH"] == schedule["corpus"]["path"],
                        "App corpus environment changed")
            audit.check(env["KAT_OPUS_DIRECTIONS_PATH"] == fixture["directions_root"], "App fixture root changed")
            audit.check(env["DYLD_PRINT_LIBRARIES"] == "1" and
                        all(env[key].split(":")[0] == policy["first_search_path"] for key in ("DYLD_FRAMEWORK_PATH", "DYLD_LIBRARY_PATH")),
                        "Framework-first/logging policy missing from actual xctestrun")
            if capacity is not None:
                audit.check(env["KAT_E06_CAPACITY"] == str(capacity), "App capacity environment changed")
        log = audit.verify_record(entry["log"]).decode()
        rows = [json.loads(line.split("E06_APP_JSON ", 1)[1]) for line in log.splitlines() if "E06_APP_JSON " in line]
        retained = audit.read(series / (ident + "-rows.json"))
        audit.check(rows == retained, "Retained rows differ from full original log")
        summary = audit.read(entry["xcresult_summary"]["path"], entry["xcresult_summary"])
        n = 11 if capacity is None else 1
        audit.check(summary["totalTestCount"] == summary["passedTests"] == n and
                    summary["failedTests"] == summary["skippedTests"] == 0 and summary.get("expectedFailures", 0) == 0,
                    "Actual xcresult count/failure/skip mismatch")
        audit.check(not summary.get("testFailures"), "xcresult contains failures")
        summaries.append(dict(id=ident, total=n, passed=n, failed=0, skipped=0, expected_failures=0,
                              xcodebuild_pid=entry["pid"], result=summary.get("result"),
                              runtime_warnings=summary.get("runtimeWarnings", []),
                              summary_receipt=entry["xcresult_summary"], result_bundle=spec["result_bundle"]))
        dyld = entry["runtime_loading"]
        audit.check(dyld["status"] == "verified_embedded_native" and dyld["app_pid"] == entry["app_pid"] and
                    dyld["expected_path"] == policy["native"]["path"] and not dyld["unparsed"] and dyld["loaded"],
                    "Actual dyld path not verified")
        for loaded in dyld["loaded"]:
            audit.check(loaded["pid"] == entry["app_pid"] and loaded["line"] in log.splitlines() and
                        str(P(loaded["path"]).resolve()) == policy["native"]["path"],
                        "Retained dyld evidence does not match original app log/embedded path")
        markers = [line.split("E05_APP_RESOURCE_PINS_OK ", 1)[1].split()
                   for line in log.splitlines() if "E05_APP_RESOURCE_PINS_OK " in line]
        audit.check(len(markers) == (2 if capacity is None else 1), "Resource marker count mismatch")
        audit.check(all(marker and marker[0] == resource_receipt["sha256"] for marker in markers),
                    "App did not verify frozen resource receipt")
        if capacity is None:
            functional_result, functional_outputs = functional(rows, audit, cases)
            audit.check(functional_result["app_pid"] == entry["app_pid"], "Functional dyld app PID mismatch")
            continue
        audit.check(collections.Counter(x["type"] for x in rows) == {"metadata": 1, "result": 46, "completed": 1},
                    "Measured block row coverage mismatch")
        meta = one(rows, "metadata", audit)
        done = one(rows, "completed", audit)
        result_rows = [x for x in rows if x["type"] == "result"]
        pid = meta["pid"]
        audit.check(entry["app_pid"] == pid == done["pid"] and pid != entry["pid"], "App PID mistaken for xcodebuild PID")
        audit.check(meta["worker_pid"] is None and done["worker_pid"] is None, "Unexpected Python worker")
        audit.check(meta["block"] == done["block"] == ident and meta["capacity"] == done["capacity"] == capacity, "Block identity changed")
        audit.check(meta["corpus_sha256"] == CORPUS_SHA and meta["fixture_root"] == fixture["directions_root"], "Metadata pins changed")
        audit.check(meta["expected_measured"] == 40 and meta["memory_interval_seconds"] == .1 and
                    meta["cache_events_recorded"] is False and meta["first_token_seconds"] is None, "Measurement metadata changed")
        audit.cache(meta["initial_cache"], capacity, timed=True, unloaded=True)
        audit.check(meta["initial_cache"]["creates"] == meta["initial_cache"]["prepareCalls"] == 0, "App block was not fresh")
        expected_order = [("warmup", 0, ids[2]), ("warmup", 0, ids[3])] + [
            ("conditioning", 0, case) for case in ids] + [
            ("measurement", iteration, case) for iteration in range(1, 11) for case in ids]
        audit.check([(x["phase"], x["pass_number"], x["id"]) for x in result_rows] == expected_order,
                    "Warmup/conditioning/measurement request order changed")
        for row in result_rows:
            audit.check(row["block"] == ident and row["capacity"] == capacity and row["app_pid"] == pid and row["worker_pid"] is None,
                        "Request identity/PID mismatch")
            audit.check(row["input"] == case_lookup[row["id"]] and row["code"] == 0 and isinstance(row["output"], str) and row["output"],
                        "Invalid request/full output")
            audit.check(row["first_token_seconds"] is None and row["include_in_performance"] == (row["phase"] == "measurement"),
                        "Performance scope mismatch")
            audit.check(finite(row["full_request_seconds"], positive=True) and finite(row["backend_processing_seconds"]),
                        "Invalid request timings")
            before, after = row["cache_before"], row["cache_after"]
            audit.cache(before, capacity, timed=True)
            audit.cache(after, capacity, timed=True)
            for key in COUNTERS:
                audit.check(after[key] >= before[key], "Counter moved backwards within request")
            for field, key in (("prepare_success_delta", "prepareSuccesses"), ("prepare_call_delta", "prepareCalls"),
                               ("create_delta", "creates"), ("cache_hit_delta", "cacheHits")):
                audit.check(row[field] == after[key] - before[key], "Stored counter delta disagrees with snapshots")
            if row["phase"] != "warmup":
                audit.check(after["liveContexts"] == after["preparedContexts"] == capacity, "Resident set changed")
            if row["phase"] == "measurement":
                expect_prepare = 1 if capacity == 1 else 0
                audit.check(row["prepare_success_delta"] == row["prepare_call_delta"] == row["create_delta"] == expect_prepare,
                            "Measured actual create/prepare proof changed")
                audit.check(row["cache_hit_delta"] == (1 if capacity == 2 else 0), "Measured hit proof changed")
                if capacity == 2:
                    audit.check(after["evictions"] == before["evictions"] and after["frees"] == before["frees"],
                                "Measured candidate was trimmed")
            audit.memory(row["memory_samples"], pid)
            audit.check(len(row["memory_samples"]) >= 2, "Missing before/after request memory boundaries")
            if row["id"] in all_outputs:
                audit.check(all_outputs[row["id"]] == row["output"], "Full output changed across phases/capacities")
            all_outputs[row["id"]] = row["output"]
        measured = [x for x in result_rows if x["phase"] == "measurement"]
        audit.check(done["measured"] == 40 and done["warmup"] == 2 and done["conditioning"] == 4, "Completed count mismatch")
        audit.cache(done["before_unload"], capacity, timed=True)
        audit.cache(done["after_unload"], capacity, timed=True, unloaded=True)
        # A normal OS notification may increment systemPressureEvents between snapshots.
        audit.check(all(done["before_unload"][key] == result_rows[-1]["cache_after"][key]
                        for key in COUNTERS if key != "systemPressureEvents"), "Before-unload accounting changed")
        all_samples = done["all_memory_samples"]
        audit.memory(all_samples, pid, bounded=True)
        audit.memory([done["after_unload_memory"]], pid)
        sampleset = {json.dumps(x, sort_keys=True) for x in all_samples}
        audit.check(json.dumps(done["after_unload_memory"], sort_keys=True) in sampleset, "After-unload sample missing from complete buffer")
        audit.check(all(json.dumps(s, sort_keys=True) in sampleset for row in result_rows for s in row["memory_samples"]),
                    "Per-request samples absent from complete buffer")
        measured_samples = [s for row in measured for s in row["memory_samples"]]
        snapshots = [meta["initial_cache"]] + [row["cache_after"] for row in result_rows] + [done["after_unload"]]
        blocks.append(dict(id=ident, capacity=capacity, app_pid=pid, worker_pid=None, measured=40, warmup=2, conditioning=4,
                     stats=stats(measured), measurements=measured,
                     measured_memory=peaks(measured_samples), whole_block_memory=peaks(all_samples),
                     after_unload_memory=done["after_unload_memory"], runtime_loading=dyld,
                     initial_cache=meta["initial_cache"], before_unload=done["before_unload"], after_unload=done["after_unload"],
                     measured_counter_deltas={key: sum(row[field] for row in measured)
                         for key, field in (("creates", "create_delta"), ("prepareCalls", "prepare_call_delta"),
                                            ("prepareSuccesses", "prepare_success_delta"), ("cacheHits", "cache_hit_delta"))},
                     pressure=dict(listener_registered=meta["initial_cache"]["memoryPressureSourceRegistered"],
                                   system_event_count_start=snapshots[0]["systemPressureEvents"],
                                   system_event_count_end=snapshots[-1]["systemPressureEvents"],
                                   injected_event_count=snapshots[-1]["injectedPressureEvents"],
                                   sampled_states=sorted({x["pressureState"] for x in snapshots}),
                                   normal_event_alone_is_not_failure=True)))
    app_pids = [functional_result["app_pid"]] + [x["app_pid"] for x in blocks]
    audit.check(len(set(app_pids)) == 8, "Hosted app process reused, including functional vs measured")
    for case_id in ids[:2]:
        audit.check(all_outputs[case_id] == functional_outputs[case_id], "Functional and timed outputs differ")
    audit.check(len(all_outputs) == 4, "Wrong unique measured output count")
    pairs = []
    pooled = {1: [], 2: []}
    for pair_number, (bi, ci) in enumerate(PAIRS, 1):
        baseline, candidate = blocks[bi], blocks[ci]
        audit.check(baseline["capacity"] == 1 and candidate["capacity"] == 2, "Paired factor reversed")
        br, cr = baseline["measurements"], candidate["measurements"]
        pooled[1].extend(br); pooled[2].extend(cr)
        pairs.append(dict(pair=pair_number, baseline_block=baseline["id"], candidate_block=candidate["id"],
                          baseline_requests=40, candidate_requests=40, delta_percent=delta(br, cr),
                          baseline=stats(br), candidate=stats(cr),
                          per_case_delta_percent={case: delta([x for x in br if x["id"] == case],
                                                             [x for x in cr if x["id"] == case]) for case in ids}))
    pair_deltas = [x["delta_percent"] for x in pairs]
    drift = delta(blocks[0]["measurements"], blocks[6]["measurements"])
    audit.check(all(math.isclose(a, b, rel_tol=1e-12, abs_tol=1e-10)
                    for a, b in zip(pair_deltas, state["pair_deltas_percent"])) and len(state["pair_deltas_percent"]) == 3,
                "Independent pair deltas differ from controller")
    audit.check(math.isclose(drift, state["drift_percent"], rel_tol=1e-12, abs_tol=1e-10),
                "Independent drift differs from controller")
    per_case = {}
    for case in ids:
        br = [x for x in pooled[1] if x["id"] == case]
        cr = [x for x in pooled[2] if x["id"] == case]
        c0 = [x for x in blocks[0]["measurements"] if x["id"] == case]
        c1 = [x for x in blocks[6]["measurements"] if x["id"] == case]
        case_drift = delta(c0, c1)
        per_case[case] = dict(baseline=stats(br), candidate=stats(cr), control_drift_percent=case_drift,
                              drift_within_5_percent=abs(case_drift) <= 5,
                              precise_case_speed_claim_allowed=abs(drift) <= 5 and abs(case_drift) <= 5)
    native = audit.read(native_reference)
    native_answers = {x["input"]["id"]: x["output"] for x in native["quality"]["answers"]}
    native_exact = {key: all_outputs[key] == native_answers[key] for key in ids}
    audit.check(all(native_exact.values()), "Actual app answer differs from screening reference")
    pooled_memory = {}
    for capacity in (1, 2):
        audit.check(len(pooled[capacity]) == 120, "Paired p50/p95 sample count below 120")
        samples = [s for row in pooled[capacity] for s in row["memory_samples"]]
        pooled_memory[str(capacity)] = peaks(samples)
    for block in blocks:
        del block["measurements"]
    audit.finish_inputs()
    return dict(
        schema="kat.e06.app-independent-raw-audit.v1", status="PASS", generated_unix=time.time(),
        authorship="Separate stdlib recomputation of completed raw evidence; the reviewer also authored parts of the harness. This is not a blinded independent quality review.",
        scope="Hosted Mac app process with this XCTest MT fixture, actual Swift capacity1/2, existing E05 CPU4.6 native framework and weights; no ASR/TTS or worker.",
        series=str(series), audit_source=dict(path=str(P(__file__).resolve()), sha256=hashlib.sha256(P(__file__).read_bytes()).hexdigest()),
        integrity=dict(checks=audit.check_count, small_evidence_files=len(audit.inputs), source_files=len(source_before["source_sha256"]),
                       source_settings_before_after_equal=True, fixtures_before_after_equal=True,
                       model_file_hashes_recomputed_by_this_auditor=False, fixture_files=15, fresh_clones=10,
                       retained_read_only_files=5, fixture_receipts=3, retained_rows_equal_original_logs=True),
        inputs=list(audit.inputs.values()), xcresult=summaries, fresh_app_pids=app_pids,
        counts=dict(actual_test_instances=18, unique_test_methods=12, functional_tests=11,
                    measured_test_instances=7, failures=0, skipped=0, measured_requests=280,
                    warmup_requests=14, conditioning_requests=28, total_timed_block_completed_requests=322,
                    paired_requests_per_variant=120, drift_control_requests=40, unique_measured_inputs=4,
                    functional_request_count_not_inferred=True),
        blocks=blocks, functional=functional_result, pairs=pairs, pair_deltas_percent=pair_deltas,
        drift_percent=drift, drift_within_5_percent=abs(drift) <= 5,
        percentiles=dict(method="nearest rank ceil(p*n), pooled three paired blocks per variant; final drift control excluded",
                         baseline=stats(pooled[1]), candidate=stats(pooled[2])),
        per_case=per_case, pooled_measured_memory=pooled_memory,
        quality=dict(all_322_outputs_stable_across_phases_and_capacities=True, screening_exact=native_exact,
                     answers=[dict(input=x, output=all_outputs[x["id"]]) for x in cases],
                     shared_major_time_error="e06-en-es-two: 'at ten past nine' is rendered 'a las diez y nueve' instead of 'a las nueve y diez'; both capacities share the error.",
                     scope="Four fixed turns; repetitions are not new independent quality examples."),
        decision=dict(fresh_app_performance_supported=abs(drift) <= 5 and all(x < 0 for x in pair_deltas),
                      overall_precise_speed_claim_allowed=abs(drift) <= 5,
                      product_acceptance_owner="Root reviews this evidence with all E06 gates; no automatic adoption by this auditor"),
        limits=[
            "Full request wall time includes actual router queue/package/create/prepare. No first-token timing was measured.",
            "Swift create/prepare counters count API work, not hidden native model loading; actual native loads were measured in the separate research stage.",
            "Pressure listeners are absent by design for capacity1 and present for capacity2. Zero events without a listener does not prove absence of OS pressure.",
            "System normal notifications alone are allowed. Non-normal state, trim, load or hit-proof changes invalidate measured candidate data.",
            "Functional pressure is injected with real handles; it does not demonstrate delivery of an actual OS warning/critical event.",
            "Functional cancellation observes queue entry/request progress, not an active native decode step or cancellation latency.",
            "Sampled hosted-app footprint/RSS and reported process-lifetime peaks are separate, non-additive metrics. A 100 ms sampler can miss transient peaks.",
            "Hosted XCTest MT fixture memory does not establish combined Voice ASR+MT+TTS memory. Worker PID is absent.",
            "After-unload sampled bytes are reported as observed; allocator/OS retention is not a native-handle leak.",
            "No new model/runtime inference, build, model-file hash or xcresulttool run was performed by this auditor.",
            "All failed or superseded attempts remain separate evidence; this auditor never selects or reruns blocks."
        ])


def markdown(result):
    b = result["percentiles"]["baseline"]
    c = result["percentiles"]["candidate"]
    lines = [
        "# E06 — отдельный пересчёт completed app evidence",
        "",
        "**Статус проверки: PASS.** Это самостоятельный пересчёт raw-файлов стандартной библиотекой Python. Автор проверки также готовил часть harness; это не слепое независимое ревью качества.",
        "",
        "## Объём и целостность",
        "",
        "- Actual xcresult: 11 функциональных тестов и 7 отдельных измерительных запусков; 18/18 passed, 0 failed, 0 skipped.",
        "- Восемь разных PID hosted app, включая функциональную сессию; PID xcodebuild учтены отдельно.",
        "- 280 измерительных запросов, 14 warmup и 28 conditioning: 322 завершённых запроса во временных блоках. В парных метриках — 120 запросов на вариант.",
        "- Четыре закреплённых уникальных входа; повторения не расширяют корпус качества. Функциональные внутренние запросы не прибавлены к измерительным.",
        "- Полные ответы во всех фазах совпали; retained rows точно воспроизведены из исходных логов.",
        "- Runner зафиксировал неизменность 1413 исходников и настроек, 15 файлов fixtures / 3 receipts. Аудитор повторно не хешировал веса и не загружал runtime.",
        "- Фактический embedded Opus path подтверждён dyld-записью для каждого App PID; исходники и подпись приложения для исправления запуска не менялись.",
        "",
        "## Полное время запроса",
        "",
        "Время включает ожидание actual routed scalar request, очередь, поиск package, создание и prepare. Отдельное время первого токена не измерялось.",
        "",
        "| Пара | Контроль capacity1 | Кандидат capacity2 | Изменение полного времени |",
        "|---|---|---|---:|",
    ]
    for p in result["pairs"]:
        lines.append("| {} | {} | {} | {:+.6f}% |".format(p["pair"], p["baseline_block"], p["candidate_block"], p["delta_percent"]))
    lines += [
        "",
        "Общий дрейф первого → последнего capacity1: **{:+.6f}%**; порог ±5% {}.".format(
            result["drift_percent"], "соблюдён" if result["drift_within_5_percent"] else "превышен"),
        "",
        "| Показатель, 120 запросов на вариант | Capacity1 | Capacity2 |",
        "|---|---:|---:|",
        "| p50 full wall, ms | {:.6f} | {:.6f} |".format(b["full_wall_p50_ms"], c["full_wall_p50_ms"]),
        "| p95 full wall, ms | {:.6f} | {:.6f} |".format(b["full_wall_p95_ms"], c["full_wall_p95_ms"]),
        "",
        "Квантили: nearest rank ceil(p×n); финальная контрольная серия исключена из парного пула.",
        "",
        "| Вход | p50 control / candidate, ms | p95 control / candidate, ms | Дрейф контроля | Точная оценка по входу |",
        "|---|---:|---:|---:|---|",
    ]
    for case, d in result["per_case"].items():
        lines.append("| {} | {:.6f} / {:.6f} | {:.6f} / {:.6f} | {:+.6f}% | {} |".format(
            case, d["baseline"]["full_wall_p50_ms"], d["candidate"]["full_wall_p50_ms"],
            d["baseline"]["full_wall_p95_ms"], d["candidate"]["full_wall_p95_ms"],
            d["control_drift_percent"], "допустима в этом опыте" if d["precise_case_speed_claim_allowed"] else "не заявляется"))
    lines += [
        "",
        "## Память процесса hosted Mac app",
        "",
        "Область — hosted Mac app с XCTest и указанным MT fixture. ASR/TTS не работают; Python worker отсутствует. Это не измерение комбинированного Voice. RSS и footprint не складываются.",
        "",
        "| Парные measured samples | Capacity1 bytes | Capacity2 bytes |",
        "|---|---:|---:|",
    ]
    pm = result["pooled_measured_memory"]
    for key, label in [
        ("sampled_footprint_peak_bytes", "Sampled footprint peak"),
        ("sampled_resident_peak_bytes", "Sampled RSS peak"),
        ("reported_lifetime_footprint_peak_bytes", "Process lifetime footprint peak"),
        ("reported_lifetime_resident_peak_bytes", "Process lifetime RSS peak")]:
        lines.append("| {} | {} | {} |".format(label, pm["1"][key], pm["2"][key]))
    lines += [
        "",
        "Период сэмплирования 100 ms плюс границы запроса; короткие пики могут быть пропущены. Lifetime peaks относятся ко всей жизни процесса и отдельно сохранены от наблюдаемых measured peaks.",
        "",
        "| Блок | Capacity | App PID | Prepare / hit, measured | OS events / listener | Thermal states | После unload footprint / RSS, bytes |",
        "|---|---:|---:|---:|---|---|---:|",
    ]
    for block in result["blocks"]:
        pressure = block["pressure"]; m = block["after_unload_memory"]; dc = block["measured_counter_deltas"]
        lines.append("| {} | {} | {} | {} / {} | {}→{} / {} | {} | {} / {} |".format(
            block["id"], block["capacity"], block["app_pid"], dc["prepareCalls"], dc["cacheHits"],
            pressure["system_event_count_start"], pressure["system_event_count_end"],
            "есть" if pressure["listener_registered"] else "нет",
            ",".join(map(str, block["whole_block_memory"]["thermal_states"])),
            m["footprintBytes"], m["residentBytes"]))
    lines += [
        "",
        "У capacity1 listener намеренно отсутствует: нулевой счётчик не доказывает отсутствие системного давления. У capacity2 listener зарегистрирован; нормальные уведомления сами по себе не инвалидируют блок. Проверены normal state, отсутствие дополнительных create/prepare/trim и точный hit на каждый измерительный запрос.",
        "",
        "## Жизненный цикл и качество",
        "",
        "Actual A,B,A,C,B создаёт/prepare: 1,2,2,3,4; вытеснение B, затем A; максимум два живых контекста. Отмена до активации не создаёт native handles; следующий тот же вход восстанавливается. Отмена после наблюдаемого progress восстанавливает восемь полных ответов. Инъекция warning→normal сохраняет четыре ответа, освобождает idle/active после release; pinned handle не освобождается. Во всех финальных unload live=0 и creates=frees.",
        "",
        "Это проверка наблюдаемой границы запроса, не активного decode или задержки отмены. Инъецированное давление не подтверждает доставку реального OS warning/critical.",
        "",
        "Сохранён общий существенный дефект качества: at ten past nine → a las diez y nueve вместо a las nueve y diez. Обе capacity дают одинаковый ответ; регрессии кеша на этом корпусе нет.",
        "",
        "После unload сохранены фактические bytes; удержание страниц allocator/OS не считается утечкой native handles. Полные snapshots, ответы, receipts и per-case результаты находятся в парном JSON.",
        "",
        "Окончательное решение о принятии E06 делает основная сессия вместе с прочими критериями; этот пересчёт не принимает продукт автоматически.",
        "",
        "## Источники",
        "",
        "- Серия: " + result["series"],
        "- Входы и SHA каждого прочитанного малого evidence-файла перечислены в JSON.",
        "- Неуспешные и заменённые попытки сохраняются отдельно; блоки не отбирались и не перезапускались аудитором.",
        "",
    ]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--series", type=P, required=True)
    parser.add_argument("--native-reference", type=P, default=BASE / "e06-independent-review.json")
    parser.add_argument("--output-prefix", type=P, default=BASE / "e06-app-independent-review")
    args = parser.parse_args()
    state = json.loads((args.series / "state.json").read_text())
    if state.get("status") != "completed":
        print(json.dumps(dict(status="not_audited", series_status=state.get("status"),
                              reason="Completed state required; source/inputs are not changed"), ensure_ascii=False))
        return 2
    json_path, md_path = P(str(args.output_prefix) + ".json"), P(str(args.output_prefix) + ".md")
    require(not json_path.exists() and not md_path.exists(), "Fresh audit outputs required")
    result = run_audit(args.series.resolve(), args.native_reference)
    json_path.parent.mkdir(parents=True, exist_ok=True)
    with json_path.open("x") as stream:
        stream.write(json.dumps(result, ensure_ascii=False, indent=2, allow_nan=False) + "\n")
    with md_path.open("x") as stream:
        stream.write(markdown(result))
    print(json.dumps(dict(status=result["status"], output=str(json_path), pairs=result["pair_deltas_percent"],
                          drift=result["drift_percent"], counts=result["counts"], app_pids=result["fresh_app_pids"]),
                     ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
