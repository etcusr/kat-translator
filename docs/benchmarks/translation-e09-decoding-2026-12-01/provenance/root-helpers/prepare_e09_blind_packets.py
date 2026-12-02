"""Build complete E09 semantic packets with per-case blinded sides; no runtime imports."""
import argparse,hashlib,json,random
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument("--phase",type=Path,required=True);p.add_argument("--out",type=Path,required=True);a=p.parse_args()
state=json.loads((a.phase/"state.json").read_text())
assert state["status"] in ("completed","completed_with_blockers"),state["status"]
a.out.mkdir(exist_ok=False)
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
corpus=json.loads((a.phase/"corpus.json").read_text());cases=corpus["cases"]
plans=sorted(a.phase.glob("*-schedule.json"));assert plans
rng=random.Random(941209);rng.shuffle(plans)
manifest={"schema":1,"scope":"All paired measured outputs, complete source texts, both sides blinded independently by case. No profile labels, timings, file paths or output counts exposed to reviewers.","phase_state_sha256":sha(a.phase/"state.json"),"corpus_sha256":sha(a.phase/"corpus.json"),"packets":[]}
mapping={"seed":941209,"bundles":{}}
for number,planpath in enumerate(plans,1):
 plan=json.loads(planpath.read_text());runs=plan["runs"];assert len(runs)==7
 grouped={"baseline":{},"candidate":{}};pins=[]
 for run in runs[:6]:
  path=Path(run["result"]);rows=[json.loads(l) for l in path.read_text().splitlines() if l.strip()]
  rows=[r for r in rows if r.get("type")=="result" and r.get("include_in_performance") and not r.get("warmup")]
  assert len(rows)==len(cases)
  kind="baseline" if run["id"].endswith("-baseline") else "candidate"
  assert kind=="candidate" or run["id"].endswith("-baseline")
  for row in rows:
   assert row["code"]==0 and row["output"].strip()
   grouped[kind].setdefault(row["id"],[]).append(row["output"])
  pins.append({"path":str(path),"sha256":sha(path)})
 bundle="bundle-"+str(number);entries=[];mapcases={}
 for n,case in enumerate(cases,1):
  cid=case["id"];flip=bool(rng.getrandbits(1));sides=["candidate","baseline"] if flip else ["baseline","candidate"]
  assert len(grouped["baseline"][cid])==len(grouped["candidate"][cid])==3
  source=case.get("text",case.get("input",case.get("source_text")))
  assert isinstance(source,str),case.keys()
  item={"id":cid,"cohort":case["cohort"],"source_language":case["source"],"target_language":case["target"],"input":source}
  for label,kind in zip(["A","B"],sides): item[label]={"outputs":list(dict.fromkeys(grouped[kind][cid]))}
  entries.append(item);mapcases[cid]=dict(zip(["A","B"],sides))
 rng.shuffle(entries)
 packet={"schema":1,"bundle":bundle,"review_instructions":"Assess every complete source/answer. Preserve shared errors as well as differences. Separate known ordinary, fresh and repetitive stress. Per side record critical/major/minor issues with source/output evidence, style separately, equivalence and pair preference. A/B meanings vary by case. Unique outputs represent the same number of paired runs; do not infer model labels. No timing conclusions. Mark uncertainty explicitly.","cases":entries}
 target=a.out/(bundle+".json");target.write_text(json.dumps(packet,ensure_ascii=False,indent=2)+"\n")
 manifest["packets"].append({"path":str(target),"sha256":sha(target),"cases":len(entries)})
 mapping["bundles"][bundle]={"schedule":str(planpath),"schedule_sha256":sha(planpath),"source_results":pins,"cases":mapcases}
(a.out/"mapping.private-until-review.json").write_text(json.dumps(mapping,ensure_ascii=False,indent=2)+"\n")
(a.out/"manifest.json").write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
print(json.dumps({"packets":[{"file":Path(x["path"]).name,"sha256":x["sha256"],"cases":x["cases"]} for x in manifest["packets"]]},ensure_ascii=False))
