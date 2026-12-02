"""Publish explicitly selected text evidence without modifying original records."""
import argparse,hashlib,json,re,time
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument("--spec",required=True);a=p.parse_args()
root=Path(__file__).resolve().parents[2];spec=json.loads(Path(a.spec).read_text());dest=root/spec["destination"]
assert not dest.exists(), "Use a fresh destination; never overwrite published evidence"
dest.mkdir(parents=True)
index={"schema":1,"created_unix":time.time(),"policy":"Original evidence is retained locally. Published copies only replace repository/home paths and local reviewer labels. Full source and translation strings are preserved. Source/public SHA-256 are separate.","files":[]}
replacements=[(str(root),"<REPO>"),("<HOME>","<HOME>")]
for item in spec["files"]:
 source=root/item["source"];target=dest/item["destination"]
 assert source.is_file() and not source.is_symlink(),source
 raw=source.read_bytes();text=raw.decode("utf-8")
 for old,new in replacements:text=text.replace(old,new)
 for old,new in spec.get("replacements",[]):text=text.replace(old,new)
 output=text.encode("utf-8");target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(output)
 index["files"].append({"source":str(source.relative_to(root)),"published":str(target.relative_to(dest)),"source_bytes":len(raw),"published_bytes":len(output),"source_sha256":hashlib.sha256(raw).hexdigest(),"published_sha256":hashlib.sha256(output).hexdigest()})
(dest/"evidence-index.json").write_text(json.dumps(index,indent=2)+"\n")
print(json.dumps({"destination":str(dest),"files":len(index["files"]),"bytes":sum(x["published_bytes"] for x in index["files"])}))
