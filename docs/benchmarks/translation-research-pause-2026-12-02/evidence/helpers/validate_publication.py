"""Verify published text evidence, full answer preservation, links and unrelated changes."""
import argparse,hashlib,json,re,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument("--report",required=True);p.add_argument("--output",required=True);a=p.parse_args()
root=Path(__file__).resolve().parents[2];dest=root/a.report
def sha(x):return hashlib.sha256(x.read_bytes()).hexdigest()
idx=json.loads((dest/"evidence-index.json").read_text());strings=0;diagnostic_path_fields=0
def output_fields(v,path=()):
    if isinstance(v,dict):
        for k,x in v.items():
            if k in ("output","raw_output","translation","text","input","source_text") and isinstance(x,str):yield path+(k,),x
            elif isinstance(x,(dict,list)):yield from output_fields(x,path+(k,))
    elif isinstance(v,list):
        for i,x in enumerate(v):
            if path and path[-1] in ("outputs","sources") and isinstance(x,str):yield path+(i,),x
            else:yield from output_fields(x,path+(i,))
for e in idx["files"]:
    src=root/e["source"];pub=dest/e["published"]
    assert sha(src)==e["source_sha256"],("source_changed",str(src))
    assert sha(pub)==e["published_sha256"],("published_changed",str(pub))
    assert "<HOME>" not in pub.read_text(),pub
    if src.suffix in (".json",".jsonl"):
        try:
            x=[json.loads(s) for s in src.read_text().splitlines() if s.strip()] if src.suffix==".jsonl" else json.loads(src.read_text())
            y=[json.loads(s) for s in pub.read_text().splitlines() if s.strip()] if pub.suffix==".jsonl" else json.loads(pub.read_text())
            sx=dict(output_fields(x));sy=dict(output_fields(y))
            # Diagnostic fields named text may carry paths; complete model output fields must be exact.
            for k,v in sx.items():
                if k[-1] in ("output","raw_output","translation","input","source_text") or (len(k)>1 and k[-2] in ("outputs","sources")):
                    if e["source"].endswith("/e05-app-host-prep/checks.json") and k==(5,"output"):
                        assert v.startswith(str(root)+"/") and sy[k]==v.replace(str(root),"<REPO>")
                        diagnostic_path_fields+=1
                    else:
                        assert sy[k]==v,("changed_output",e["source"],k);strings+=1
        except json.JSONDecodeError:raise
links=0
for f in dest.rglob("*"):
    if not f.is_file():continue
    data=f.read_text()
    assert not re.search(r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}",data),("secret_marker",f)
    if f.suffix==".md":
        for link in re.findall(r"\[[^\]]+\]\(([^)]+)\)",data):
            if "://" in link or link.startswith("#"):continue
            t=link.split("#")[0]
            assert (f.parent/t).exists(),("broken_link",str(f),t);links+=1
before=json.loads((root/".build/translation-continuation-2026-12-01/protected-before.json").read_text())["protected"]
protected={str(k):sha(root/k)==v["sha256"] for k,v in before.items()}
assert all(protected.values()),("protected_changed",protected)
result=dict(status="pass",evidence_files=len(idx["files"]),full_output_fields_preserved=strings,diagnostic_path_fields_redacted=diagnostic_path_fields,relative_links=links,protected=protected)
(root/a.output).write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
print(json.dumps(result,ensure_ascii=False))
