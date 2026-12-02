#!/usr/bin/env python3
"""Read only public packet and this review/prospective protocol; no private data/runtime."""
import collections
import hashlib
import json
from pathlib import Path

ROOT = Path("<REPO>")
BASE = ROOT / ".build/translation-continuation-2026-12-01"
OWN = BASE / "e10-nativelong-independent-quality-r1"
PUBLIC = BASE / "e10-nativelong-blind-r1"
READS = []
def read(path):
    path = Path(path)
    data = path.read_bytes()
    READS.append({"path": str(path.relative_to(ROOT)), "bytes": len(data),
                  "sha256": hashlib.sha256(data).hexdigest()})
    return json.loads(data)
def sha(text): return hashlib.sha256(text.encode("utf-8")).hexdigest()
review = read(OWN / "review.json")
for pin in review["input_pins"]:
    path = ROOT / pin["path"]
    data = path.read_bytes()
    actual = {"path":pin["path"], "bytes":len(data), "sha256":hashlib.sha256(data).hexdigest()}
    READS.append(actual)
    assert actual["sha256"] == pin["sha256"], ("pin", pin["path"])
    if "bytes" in pin: assert actual["bytes"] == pin["bytes"]
public = []
for name in ["known3.json", "fresh4.json"]:
    public.extend(read(PUBLIC / name)["cases"])
coverage = read(PUBLIC / "coverage.json")
manifest = read(PUBLIC / "packet-manifest.json")
protocol = read(BASE / "e10-nativelong-independent-quality-prep-r1/protocol.json")
pp = {c["id"]: c for c in protocol["cases"]}
pv = {c["id"]: c for c in public}
assert len(pv) == len(public) == len(review["cases"]) == 7
assert {c["id"] for c in review["cases"]} == set(pv)
assert sum(len(c["source_blocks"]) for c in public) == 57
assert coverage["preserved_document_occurrences"] == manifest["preserved_document_occurrences"] == 28
assert sum(len(c["answers"]) for c in public) == coverage["unique_answers"] == 14
rank = {"pass":0,"uncertain":1,"minor":2,"major":3}
case_rows = []
all_criteria = []
all_findings = []
all_answers = []
quote_counts = {"source":0,"output":0}
binding_serializations = {}
for c in review["cases"]:
    p = pv[c["id"]]; e = pp[c["prereg_case_id"]]
    for k in ["cohort","source_language","target_language","layout","source_blocks","source_text","source_sha256"]:
        assert c[k] == p[k], ("source identity", c["id"],k)
    assert "\n\n".join(c["source_blocks"]) == c["source_text"]
    assert sha(c["source_text"]) == c["source_sha256"]
    assert c["source_language"] == e["source"] and c["target_language"] == e["target"]
    assert c["layout"] == e["layout"] and len(c["source_blocks"]) == e["source_block_count"]
    assert c["prereg_source_blocks_sha256"] == e["source_blocks_sha256"]
    # Record an exact reproducible serialization match if one exists; no guessed binding.
    matches=[]
    for ascii_ in [False, True]:
        for compact in [False, True]:
            encoded=json.dumps(c["source_blocks"], ensure_ascii=ascii_, separators=(",",":") if compact else None)
            for trailing in ["","\n"]:
                if sha(encoded+trailing) == e["source_blocks_sha256"]:
                    matches.append({"ensure_ascii":ascii_,"compact_separators":compact,"trailing_newline":bool(trailing)})
    binding_serializations[c["id"]]=matches
    original = {x["label"]:x for x in p["answers"]}
    assert len(c["answers"]) == 2 and {a["label"] for a in c["answers"]} == set(original)
    expected_checks = {x["id"]:x for x in e["checks"]}
    case_findings=[]; case_criteria=[]; case_answers=[]
    for a in c["answers"]:
        o=original[a["label"]]
        assert a["output"] == o["output"] and a["output_sha256"] == o["output_sha256"] == sha(a["output"])
        assert len(a["criteria"]) == len(expected_checks)
        assert [x["id"] for x in a["criteria"]] == [x["id"] for x in e["checks"]]
        findings={f["id"]:f for f in a["findings"]}
        assert len(findings)==len(a["findings"])
        for f in a["findings"]:
            assert f["id"].startswith(c["id"]+"-"+a["label"]+"-")
            assert f["severity"] in {"minor","major","uncertain"}
            assert f["confirmed_error"] == (f["severity"] != "uncertain")
            assert set(f["criterion_ids"]) <= set(expected_checks)
            assert all(1<=n<=len(c["source_blocks"]) for n in f["source_blocks"])
            source="\n\n".join(c["source_blocks"][n-1] for n in f["source_blocks"])
            assert f["source_quotes"] and f["output_quotes"]
            for q in f["source_quotes"]:
                assert q and q in source, ("source quote",f["id"],q)
                quote_counts["source"]+=1
            for q in f["output_quotes"]:
                assert q and q in a["output"], ("output quote",f["id"],q)
                quote_counts["output"]+=1
            all_findings.append({**f,"case_id":c["id"],"label":a["label"],"cohort":c["cohort"],"direction":c["source_language"]+"->"+c["target_language"]})
            case_findings.append(f)
        for q in a["criteria"]:
            assert all(q[k]==v for k,v in expected_checks[q["id"]].items()), ("criterion changed",c["id"],q["id"])
            assert q["chunk_indices"] is None and q["score"] in rank and q["reason_ru"]
            expected_refs=[f["id"] for f in a["findings"] if q["id"] in f["criterion_ids"]]
            assert q["finding_ids"]==expected_refs
            if q["score"]!="pass":
                assert expected_refs
                assert q["score"] == max((findings[x]["severity"] for x in expected_refs),key=rank.__getitem__)
            else: assert not expected_refs
            all_criteria.append({**q,"case_id":c["id"],"label":a["label"],"cohort":c["cohort"],"direction":c["source_language"]+"->"+c["target_language"]})
            case_criteria.append(q)
        assert a["document_score"] == max((q["score"] for q in a["criteria"]),key=rank.__getitem__)
        assert len(a["block_coverage"]) == len(c["source_blocks"])
        assert [x["source_block"] for x in a["block_coverage"]] == list(range(1,len(c["source_blocks"])+1))
        assert all(x["present"] for x in a["block_coverage"])
        assert a["completeness"]["all_source_blocks_represented"] is True
        assert a["completeness"]["missing_whole_blocks"] == [] and a["completeness"]["duplicated_blocks"] == []
        all_answers.append({"case_id":c["id"],"label":a["label"],"score":a["document_score"],"cohort":c["cohort"],"direction":c["source_language"]+"->"+c["target_language"]})
        case_answers.append({"label":a["label"],"score":a["document_score"],"output_sha256":a["output_sha256"],"criteria":dict(collections.Counter(q["score"] for q in a["criteria"])),"findings":dict(collections.Counter(f["severity"] for f in a["findings"]))})
    case_rows.append({"id":c["id"],"cohort":c["cohort"],"direction":c["source_language"]+"->"+c["target_language"],"source_blocks":len(c["source_blocks"]),"criteria_per_answer":len(expected_checks),"answers":case_answers})
assert len(all_criteria)==104 and len(all_answers)==14
assert len({f["id"] for f in all_findings})==len(all_findings)
assert sum(len(c["checks"]) for c in protocol["cases"])==52
assert {c["prereg_case_id"] for c in review["cases"]}==set(pp)

def stats(answer_rows, criterion_rows, finding_rows):
    return {"unique_answers":len(answer_rows),"answer_scores":dict(collections.Counter(r["score"] for r in answer_rows)),
        "criterion_assessments":len(criterion_rows),"criterion_scores":dict(collections.Counter(r["score"] for r in criterion_rows)),
        "distinct_within_answer_findings":len(finding_rows),"finding_severity":dict(collections.Counter(f["severity"] for f in finding_rows)),
        "confirmed_findings":sum(f["confirmed_error"] for f in finding_rows)}
result={
 "schema":"kat.translation.nativelong.masked-coverage-audit.v1","status":"PASS",
 "scope":"Stdlib recheck of exact public bytes, full review coverage and quote containment. Not another semantic reviewer, no private mapping/frequencies, no runtime or model calls.",
 "review":next(r for r in READS if r["path"].endswith("/review.json")),
 "counts":{"source_documents":7,"source_blocks":57,"unique_full_answers":14,"preregistered_criteria":52,"criterion_assessments":104,"block_presence_assessments":114,"publicly_declared_preserved_occurrences":28,"runtime_inference_calls_performed":0},
 "overall":stats(all_answers,all_criteria,all_findings),
 "by_cohort":{k:stats([r for r in all_answers if r["cohort"]==k],[r for r in all_criteria if r["cohort"]==k],[r for r in all_findings if r["cohort"]==k]) for k in ["known3","fresh4"]},
 "by_direction":{k:stats([r for r in all_answers if r["direction"]==k],[r for r in all_criteria if r["direction"]==k],[r for r in all_findings if r["direction"]==k]) for k in ["ru->en","en->ru"]},
 "case_summary":case_rows,
 "quotes_verified":quote_counts,
 "prereg_source_blocks_serialization_matches":binding_serializations,
 "criterion_definitions_unchanged":True,
 "source_and_output_full_strings_and_sha_unchanged":True,
 "all_nonpass_criteria_have_exact_quote_evidence":True,
 "no_private_or_model_data_read":True,
 "interpretation_limits":[
   "104 criterion judgements are not 104 independent errors or inference requests.",
   "14 opaque answers derive from seven sources; labels are local, not global model assignments.",
   "28 occurrence coverage is asserted by public packet metadata; private origin frequencies were not inspected.",
   "Quote containment and block flags check evidence integrity, not the truth of semantic ratings.",
   "Uncertain findings are not confirmed errors. Grammar/style observations are not automatically semantic defects."
 ],
 "read_inputs":READS,
 "blockers":[]
}
out=OWN/"coverage-audit.json"
assert not out.exists(), "Keep prior audit immutable"
out.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
print(json.dumps({"status":"PASS","cases":7,"answers":14,"criterion_assessments":104,"quotes_verified":quote_counts,"prereg_block_hashes_matched":sum(bool(v) for v in binding_serializations.values()),"review_sha256":result["review"]["sha256"],"coverage_sha256":hashlib.sha256(out.read_bytes()).hexdigest()},ensure_ascii=False))
