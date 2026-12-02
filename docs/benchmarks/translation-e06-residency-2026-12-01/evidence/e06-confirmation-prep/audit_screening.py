#!/usr/bin/env python3
"""Separate stdlib-only recalculation of completed E06 raw records; never loads a runtime."""
from pathlib import Path
import collections, hashlib, json, math, time

ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
D=BASE/"e06-directions-cpu"
OUT=BASE/"e06-independent-review.json"
MD=BASE/"e06-independent-review.md"
if OUT.exists() or MD.exists():
    raise FileExistsError("Preserve the previous audit; choose a fresh output.")
inputs={}
def artifact(p):
    p=Path(p).resolve()
    data=p.read_bytes()
    return dict(path=str(p),bytes=len(data),sha256=hashlib.sha256(data).hexdigest())
def read(p):
    p=Path(p)
    record=artifact(p);inputs[str(p.resolve())]=record
    return json.loads(p.read_text())
def stats(values):
    values=sorted(values)
    n=len(values)
    return dict(n=n,sum=sum(values),p50=values[math.ceil(n*.5)-1],
                p95=values[math.ceil(n*.95)-1],min=values[0],max=values[-1])
def delta(left,right):
    return 100*(sum(right)/sum(left)-1)
def close(a,b):
    assert math.isclose(a,b,rel_tol=1e-10,abs_tol=1e-10),(a,b)

state=read(D/"state.json")
assert state["status"]=="completed"
assert all(x["status"]=="completed" for x in state["scenarios"].values())
assert all(x["exit_code"]==0 for x in state["commands"])
corpus=read(D/"corpus.json")
cases={x["id"]:x for x in corpus["cases"]}
ids=list(cases)
assert len(ids)==4
data={};run_records=[];all_output_sets=collections.defaultdict(set)
for name,expected_runs,repeats in (("e06-loading-pilot",1,3),("e06-residency",7,10)):
    config_path=D/(name+"-schedule.json")
    config=read(config_path)
    receipts=read(D/(name+"-receipts/state.json"))
    assert receipts["status"]=="completed"
    assert receipts["config_sha256"]==artifact(config_path)["sha256"]
    assert len(config["runs"])==len(receipts["runs"])==expected_runs
    for run,receipt in zip(config["runs"],receipts["runs"]):
        assert run["id"]==receipt["id"]
        assert receipt["status"]=="completed" and receipt["exit_code"]==0
        rawpath=Path(receipt["result"])
        record=artifact(rawpath);inputs[str(rawpath.resolve())]=record
        assert record["sha256"]==receipt["jsonl_sha256"]
        rows=[json.loads(line) for line in rawpath.read_text().splitlines()]
        assert rows[0]["type"]=="metadata" and rows[-1]["type"]=="completed"
        assert not any(x["type"] in ("failed","skipped") for x in rows)
        meta=rows[0];end=rows[-1]
        assert meta["artifacts"]["corpus"]["sha256"]==artifact(D/"corpus.json")["sha256"]
        assert meta["artifacts"]["library"]["sha256"]=="3e9d32dc362ecd564208f04de6e5f8938a95d69c31ff05cd9a78d4670c7c7b47"
        assert meta["artifacts"]["direction_map"]["sha256"]=="f3687584a7c85bb80a5a52e4d84f3a8e57c2e5e5de90abec733cd690f79bcda2"
        for key in ("runner","engine","metrics","corpus","manifest","library","direction_map"):
            pin=meta["artifacts"][key]
            current=artifact(pin["path"])
            assert current==pin,(key,current,pin)
            inputs[current["path"]]=current
        settings=meta["settings"]
        expected_capacity=2 if "candidate" in run["id"] else 1
        assert settings["backend"]=="native" and settings["device"]=="cpu"
        assert settings["residency"]==expected_capacity and settings["batch_size"]==1 and settings["beam"]==5
        assert settings["expected_actual_compute"]=="int8_float32"
        measured=[x for x in rows if x.get("warmup") is False]
        warm=[x for x in rows if x.get("warmup") is True]
        valid=[x for x in rows if x["type"]=="validation"]
        assert len(measured)==4*repeats and len(warm)==6 and len(valid)==3
        assert [x["id"] for x in measured]==ids*repeats
        assert [x["pass_number"] for x in measured]==[p for p in range(1,repeats+1) for _ in ids]
        assert end["successful_measured_requests"]==receipt["measured_results"]==len(measured)
        assert end["skipped_measured_requests"]==receipt["skipped_results"]==0
        for row in measured+warm:
            assert row["code"]==0 and row["output"].strip()
            assert row["thermal_valid"] and row["memory_peak"]["thermal"]<2
            assert row["first_token_seconds"] is None
            assert row["groups"][0]["outputs"]==row["segment_outputs"]
            assert len(row["segment_outputs"])==1 and row["segment_outputs"][0]["output"]==row["output"]
            assert row["segment_outputs"][0]["code"]==0
            assert max(row["per_item_prompt_tokens"])<=480
            assert row["actual_loads"]==row["pool_after"]["total_actual_loads"]-row["pool_before"]["total_actual_loads"]
            assert row["cache_hit"]==(row["actual_loads"]==0)
            assert row["pool_after"]["live_contexts"]<=expected_capacity
            actual=row["runtime_prepare"]["runtime_after"]
            assert actual["device"]=="cpu" and actual["effective_compute_type"]=="int8_float32"
        for row in measured:
            assert row["input"]==cases[row["id"]] and row["include_in_performance"]
            assert row["actual_loads"]==(0 if expected_capacity==2 else 1)
            assert row["pool_after"]["live_contexts"]==expected_capacity
            all_output_sets[row["id"]].add(row["output"])
        v={x["name"]:x for x in valid}
        assert set(v)=={"cancel_before_prepare","recovery_after_cancel","unload_reload"}
        assert all(x["passed"] for x in valid)
        assert v["cancel_before_prepare"]["code"]==2 and v["cancel_before_prepare"]["output"]==""
        recovery=v["recovery_after_cancel"]
        reference=next(x for x in warm if x["input"]==recovery["input"])
        assert recovery["code"]==0 and recovery["output"]==reference["output"]
        unloaded=v["unload_reload"]
        assert unloaded["before"]["output"]==unloaded["after"]["output"]
        assert unloaded["after"]["actual_loads"]==1
        assert all(not x["loaded"] for x in unloaded["info_unloaded"]["runtimes"].values())
        data[run["id"]]=measured
        run_records.append(dict(id=run["id"],capacity=expected_capacity,pid=receipt["pid"],
            artifact=record,measured=len(measured),warmup_conditioning=len(warm),
            validations=len(valid),exit_code=receipt["exit_code"],
            actual_measured_loads=sum(x["actual_loads"] for x in measured),
            measured_cache_hits=sum(x["cache_hit"] for x in measured),
            max_live_contexts=max(x["pool_after"]["live_contexts"] for x in measured),
            maximum_thermal=max(x["memory_peak"]["thermal"] for x in measured+warm),
            latency=stats([x["request_seconds"] for x in measured]),
            first_complete_batch=stats([x["first_completed_batch_seconds"] for x in measured]),
            memory_peaks={key:max(x["memory_peak"][key] for x in measured) for key in ("footprint","resident","resident_process_peak","metal_allocated")}))
summary=read(D/"e06-residency-summary.json")
audit=read(D/"e06-residency-load-audit.json")
pilot=read(D/"loading-gate.json")
pilot_rows=data["e06-loading-pilot-01-baseline"]
pilot_share=100*sum(x["prepare_seconds"] for x in pilot_rows if x["actual_loads"])/sum(x["request_seconds"] for x in pilot_rows)
close(pilot_share,pilot["loading_prepare_fraction_percent"])
assert pilot["eligible"] and sum(x["actual_loads"] for x in pilot_rows)==12
pairs=[];pooled={"baseline":[],"candidate":[]}
for a,b in ((1,2),(4,3),(5,6)):
    left=f"e06-residency-{a:02d}-baseline";right=f"e06-residency-{b:02d}-candidate"
    l,r=data[left],data[right]
    assert [(x["input"],x["per_item_prompt_tokens"],x["output"]) for x in l]==[(x["input"],x["per_item_prompt_tokens"],x["output"]) for x in r]
    change=delta([x["request_seconds"] for x in l],[x["request_seconds"] for x in r])
    published=next(x for x in summary["pairs"] if x["baseline"]==left)
    close(change,published["ordinary_full"]["delta_percent"])
    pairs.append(dict(baseline=left,candidate=right,delta_percent=change,requests=40,
        per_case_delta_percent={identifier:delta([x["request_seconds"] for x in l if x["id"]==identifier],[x["request_seconds"] for x in r if x["id"]==identifier]) for identifier in ids}))
    pooled["baseline"].extend(l);pooled["candidate"].extend(r)
first=data["e06-residency-01-baseline"];last=data["e06-residency-07-baseline"]
drift=delta([x["request_seconds"] for x in first],[x["request_seconds"] for x in last])
close(drift,summary["drift"]["ordinary_full"]["delta_percent"])
assert audit["all_segment_outputs_byte_equal"] and all(len(v)==1 for v in all_output_sets.values())
pooled_metrics={key:dict(requests=len(rows),latency=stats([x["request_seconds"] for x in rows]),
    first_complete_batch=stats([x["first_completed_batch_seconds"] for x in rows]),
    memory_peaks={k:max(x["memory_peak"][k] for x in rows) for k in ("footprint","resident","resident_process_peak","metal_allocated")})
    for key,rows in pooled.items()}
pool=read(BASE/"e06-pool-functional/result.json")
pool_state=read(BASE/"e06-pool-functional/state.json")
assert pool["status"]=="passed" and pool_state["status"]=="completed" and len(pool["checks"])==27
assert all(x["passed"] for x in pool["checks"])
for p,record in inputs.items():
    assert artifact(p)==record,"Changed audited input: "+p
result=dict(status="passed_separate_raw_recalculation",generated=time.time(),
    authorship="Separate stdlib-only recomputation of retained raw records. The reviewer also authored part of the harness; this is not an independent blinded quality panel.",
    scope="Completed native CPU4.6 residency screening and separate functional pool probe; no native load, inference, builds or model-content hashing in this audit.",
    source=artifact(__file__),inputs=list(inputs.values()),runs=run_records,
    totals=dict(processes=8,measured=292,warmup_conditioning=48,screening_lifecycle_checks=24,pool_functional_checks=27,skipped=0),
    pilot=dict(requests=12,actual_loads=12,loading_prepare_fraction_percent=pilot_share,eligible=True),
    pairs=pairs,drift_percent=drift,per_case_drift_percent={identifier:delta([x["request_seconds"] for x in first if x["id"]==identifier],[x["request_seconds"] for x in last if x["id"]==identifier]) for identifier in ids},
    pooled=pooled_metrics,
    quality=dict(unique_inputs=4,new_independent_examples_from_repeats=0,all_outputs_byte_equal=True,
        answers=[dict(input=cases[k],output=next(iter(all_output_sets[k]))) for k in ids],
        root_review="Shared major time error in e06-en-es-two: 'at ten past nine' is rendered 'a las diez y nueve' instead of 'a las nueve y diez'. Both capacities are byte-identical; this is not a cache regression.",
        quality_claim="Output preservation on four fixed turns, not general translation quality."),
    pool=dict(checks=27,passed=True,expected_evictions=["B","A"],maximum_live_contexts=2,
        cancellation_scope="Pre-cancel/recovery of both resident handles; no active-decode observation."),
    decision="Candidate residency2 admitted to actual Swift implementation and fresh hosted-app confirmation only. Not product acceptance.",
    limits=["Sampled native harness process memory, not hosted app or combined ASR+MT+TTS memory.",
            "First complete native batch is not first token, Voice or audible TTS.",
            "Explicit unload and injected/pre-cancel checks do not prove OS memory-pressure delivery or device lifecycle."])
OUT.write_text(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+"\n")
l=pooled_metrics["baseline"];r=pooled_metrics["candidate"]
mib=lambda n:n/(1024**2)
lines=[
"# E06 — отдельный пересчёт завершённых raw-результатов","",
"Самостоятельный пересчёт исходных JSONL и receipts выполнен без загрузки runtime, inference, сборок и хеширования содержимого весов. Автор также подготовил часть harness: это не независимая слепая quality-панель.","",
"## Результат","",
f"- Pilot: 12/12 фактических загрузок; loading-prepare {pilot_share:.3f}% полного request time; gate пройден.",
f"- Три пары полного времени: "+", ".join(f'{x["delta_percent"]:+.3f}%' for x in pairs)+f"; общий drift {drift:+.3f}%.",
f"- В трёх парных блоках 120/120 запросов. Nearest-rank p50/p95: {l['latency']['p50']*1000:.3f}/{l['latency']['p95']*1000:.3f} → {r['latency']['p50']*1000:.3f}/{r['latency']['p95']*1000:.3f} мс.",
"- Все 292 measured +48 warm/conditioning записи завершены; 8 процессов exit0, skips0, thermal0. Lifecycle24/24 и отдельный pool27/27 PASS.",
"- Residency1 делает 40 measured loads/block; residency2 — 0 и 40 cache hits/block, два живых контекста.",
"- Полные paired inputs/token counts/outputs совпадают; SHA raw, расписаний и текущих небольших runtime/source artifacts сверены.","",
"## Память и границы","",
"| Метрика sampled process peak | Residency1 | Residency2 |",
"|---|---:|---:|",
f"| Footprint | {mib(l['memory_peaks']['footprint']):.3f} MiB | {mib(r['memory_peaks']['footprint']):.3f} MiB |",
f"| RSS | {mib(l['memory_peaks']['resident']):.3f} MiB | {mib(r['memory_peaks']['resident']):.3f} MiB |",
f"| Metal counter | {mib(l['memory_peaks']['metal_allocated']):.4f} MiB | {mib(r['memory_peaks']['metal_allocated']):.4f} MiB |","",
f"Footprint растёт на {mib(r['memory_peaks']['footprint']-l['memory_peaks']['footprint']):.3f} MiB. Метрики раздельны, не складываются; sampling может пропустить короткие пики. Это процесс native harness, не hosted app и не ASR+MT+TTS.",
f"First-complete-batch p50/p95: {l['first_complete_batch']['p50']*1000:.3f}/{l['first_complete_batch']['p95']*1000:.3f} → {r['first_complete_batch']['p50']*1000:.3f}/{r['first_complete_batch']['p95']*1000:.3f} мс. first_token_seconds везде null; это не first-token/Voice/TTS.","",
"## Качество и решение","",
"Четыре фиксированных turn, все полные ответы побайтно равны при обеих ёмкостях. Повторы не добавляют quality examples. Root обнаружил общую существенную ошибку времени: e06-en-es-two, at ten past nine → a las diez y nueve вместо a las nueve y diez. Ошибка сохранена и не является регрессией кеша.",
"Отдельный pool probe подтверждает A,B,A,C,B с вытеснением B, затем A, максимумом двух контекстов, pre-cancel/recovery обоих handles и явным unload/reload. Active decode, OS delivery memory pressure и app lifecycle этим не подтверждены.",
"Допуск — candidate implementation и свежее подтверждение фактического Swift capacity1/2. Product acceptance остаётся открытой.",""]
MD.write_text("\n".join(lines))
print(json.dumps(dict(output=str(OUT),markdown=str(MD),totals=result["totals"],
    pairs=[p["delta_percent"] for p in pairs],drift=drift,pooled=pooled_metrics,
    per_case_drift_percent=result["per_case_drift_percent"]),ensure_ascii=False,indent=2))
