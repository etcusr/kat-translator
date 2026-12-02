#!/usr/bin/env python3
"""Tiny schema checks; only pinned working80 sources and isolated pure functions."""
import ast, copy, difflib, hashlib, json
from pathlib import Path
ROOT=Path("<REPO>")
BASE=ROOT/".build/translation-continuation-2026-12-01"
HERE=Path(__file__).resolve().parent
OLD=BASE/"e10-hy30-finalist-blinding-prep-r1/blind_finalist.py"
ACTUAL=BASE/"e10-hy30-finalist-working80-r1/corpus.json"
ORIGINAL=BASE/"e10-hy30-finalist-corpus-v1/working.json"
EXPECTED="d79d568a7625900e0071c297d46c900fb2a78f6beab567b10a21d5b63ccdcfe8"
sha=lambda b:hashlib.sha256(b).hexdigest()
raw=ACTUAL.read_bytes()
assert raw==ORIGINAL.read_bytes() and sha(raw)==EXPECTED
before=OLD.read_bytes();assert before==(HERE/"blind_finalist.before.py").read_bytes()
assert sha(before)=="07bec79a43df16b0a538453ce3d79fd88944f47f8afc6a0c9811c31ea81c7335"
code=(HERE/"blind_finalist.py").read_bytes()
tree=ast.parse(code)
# Execute only the two pure source-validation functions; no adapter imports/build().
pure=[x for x in tree.body if isinstance(x,ast.FunctionDef) and x.name in ("need","frozen_criteria")]
assert len(pure)==2
scope={}
exec(compile(ast.Module(body=pure,type_ignores=[]),"<isolated criteria functions>","exec"),scope)
check=scope["frozen_criteria"]
cases=json.loads(raw)["cases"]
assert len(cases)==80
presence={}
for case in cases:
    result=check(case)
    expected={key:case[key] for key in ("kind","essential_meaning","reference") if key in case}
    assert {key:result[key] for key in expected}==expected
    assert all((key in result)==(key in case) for key in ("kind","essential_meaning","reference"))
    assert result["criteria_presence"]=={key:key in case for key in ("kind","essential_meaning","reference")}
    assert result["criteria_available"]==any(isinstance(case.get(key),str) and bool(case[key].strip())
                                            for key in ("essential_meaning","reference"))
    for key in ("kind","essential_meaning","reference"):
        tag="missing" if key not in case else "null" if case[key] is None else type(case[key]).__name__
        presence.setdefault(key,{})[tag]=presence.setdefault(key,{}).get(tag,0)+1
negative=[]
def reject(name,case):
    try:check(case)
    except ValueError:negative.append(name)
    else:raise AssertionError("Malformed schema accepted: "+name)
sample=cases[0]
for field in ("id","source","target","text","cohort"):
    item=copy.deepcopy(sample);item.pop(field,None);reject("missing-"+field,item)
for field,value in (("text"," "),("target","de"),("source",""),("id",42),("cohort",[]),
                    ("kind",""),("kind",3),("essential_meaning",""),("essential_meaning",[]),
                    ("essential_meaning",None),("reference",""),("reference",{})):
    reject("invalid-"+field+"-"+type(value).__name__,dict(sample,**{field:value}))
null_reference=next(x for x in cases if "reference" in x and x["reference"] is None)
assert "reference" in check(null_reference) and check(null_reference)["reference"] is None
missing_kind=next(x for x in cases if "kind" not in x)
assert "kind" not in check(missing_kind)
patch="".join(difflib.unified_diff(before.decode().splitlines(True),code.decode().splitlines(True),
                                 fromfile="frozen-r1/blind_finalist.py",tofile="schema-r2/blind_finalist.py"))
(HERE/"schema-correction.patch").write_text(patch)
result=dict(schema="kat.hy30.masker-schema-correction-checks.v1",
    status="SOURCE_SCHEMA_CHECKS_PASS",host_id="m1-max",
    original_helper_sha256=sha(before),helper_sha256=sha(code),patch_sha256=sha(patch.encode()),
    actual_working80=dict(path=str(ACTUAL),bytes=len(raw),sha256=sha(raw)),
    frozen_original_working80=dict(path=str(ORIGINAL),bytes=len(raw),sha256=sha(raw)),
    whole_file_bytes_equal=True,actual_cases_checked=80,optional_presence=presence,
    malformed_cases_rejected=len(negative),rejections=negative,
    exact_absence_null_and_existing_values_preserved=True,
    model_output_private_mapping_timing_read=False,final100_new20_read=False,
    executed_scope="Only AST-isolated need/frozen_criteria on authoritative working80 source data and malformed copies.")
with (HERE/"source-checks.json").open("x") as f:json.dump(result,f,ensure_ascii=False,indent=2);f.write("\n")
print(json.dumps(result,ensure_ascii=False))
