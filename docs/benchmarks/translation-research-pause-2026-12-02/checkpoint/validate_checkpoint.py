"""Checkpoint-only preservation validation; never executes model/build/app code."""
from pathlib import Path
import json,re,hashlib,subprocess
R=Path('<REPO>')
B=R/'.build/translation-continuation-2026-12-01'
P=B/'pause-checkpoint-2026-12-02-r1'
D=R/'docs/benchmarks/translation-research-pause-2026-12-02'
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
idx=json.loads((D/'evidence-index.json').read_text())
spec=json.loads((P/'publication-spec.json').read_text())
replacements=[(str(R),'<REPO>'),('<HOME>','<HOME>')]+[tuple(x) for x in spec.get('replacements',[])]
def redact(s):
 for a,b in replacements:s=s.replace(a,b)
 return s
# Explicitly inspected diagnostic paths / otool command outputs, not model text.
# Bind each exception to exact file, JSON path and original value SHA.
prefix='.build/translation-continuation-2026-12-01/'
allowed={
 (prefix+'e10-hy30-blinding-execution-r1/analysis_argv.receipt.json',('output',)):'999af9044d5e8818f6b686e94fa4c229eed2b8c9e56287499690dfbaa40bc845',
 (prefix+'e10-hy30-blinding-execution-r1/profile_drift_argv.receipt.json',('output',)):'0120491a1da56a0366eb68e9f82713286fa5c89e9821da284ec53e9c807935c3',
 (prefix+'e11-profile-gates-prep/build-recipes.json',('profiles','direct','output')):'405e90ecfea951cd1104e99a5c8674c881d173365c7c2c78959b5b06e59ba9a0',
 (prefix+'e11-profile-gates-prep/build-recipes.json',('profiles','store','output')):'c4a53763c8bcb0d11d558587144c1a0300eff32d4748394ac4f442259a97b011',
 (prefix+'e11-profile-gates-prep/build-recipes.json',('profiles','compatible','output')):'57984fad093661457560fdc0b73d478dfde42d94e5f4e101a350766d18f940bc',
 (prefix+'e11-profile-gates-prep/opus-macho-inputs.json',('selected_product_opus','metadata','dependencies','output')):'f1490cac797ebab1a67d94670b83d1123cfd9f806db188a5282d3a676883dd16',
 (prefix+'e11-profile-gates-prep/opus-macho-inputs.json',('retained_e05_r2','metadata','dependencies','output')):'618868a1583e3ebe570aee152f2d13fe8580b6c3a1e1709b54411bf69358c950',
 (prefix+'e11-profile-gates-prep/opus-macho-inputs.json',('before_e05','metadata','dependencies','output')):'a7abbe75d70885bfa6618129a60ee3a0216392e7e1bab78f62748051ba14df7d'
}
def fields(v,path=()):
 if isinstance(v,dict):
  for k,x in v.items():
   if k in ('output','raw_output','translation','input','source_text','text','response') and isinstance(x,str):yield path+(k,),x
   elif isinstance(x,(dict,list)):yield from fields(x,path+(k,))
 elif isinstance(v,list):
  for i,x in enumerate(v):
   if path and path[-1] in ('outputs','sources') and isinstance(x,str):yield path+(i,),x
   else:yield from fields(x,path+(i,))
count=0;seen=set()
for e in idx['files']:
 s=R/e['source'];p=D/e['published'];assert sha(s)==e['source_sha256'],('source_changed',e['source'])
 assert sha(p)==e['published_sha256'],('copy_changed',e['published'])
 raw=s.read_text();pub=p.read_text()
 assert pub==redact(raw),('unexpected_copy_transform',e['source'])
 assert '<HOME>' not in pub,e['published']
 if s.suffix not in ('.json','.jsonl'):continue
 a=[json.loads(x) for x in raw.splitlines() if x.strip()] if s.suffix=='.jsonl' else json.loads(raw)
 b=[json.loads(x) for x in pub.splitlines() if x.strip()] if p.suffix=='.jsonl' else json.loads(pub)
 fa=dict(fields(a));fb=dict(fields(b));assert set(fa)==set(fb)
 for k,v in fa.items():
  if fb[k]==v:count+=1;continue
  key=(e['source'],k)
  assert key in allowed,('changed_model_or_unreviewed_diagnostic_field',e['source'],k)
  assert hashlib.sha256(v.encode()).hexdigest()==allowed[key]
  assert fb[k]==redact(v)
  seen.add(key)
assert set(allowed)==seen,('unused_exception',set(allowed)-seen)
docs=[D/'README.md',D/'README.ru.md']
for name in ['docs/CURRENT_STATE','docs/README','docs/research/TRANSLATION_TEST_PLAN','docs/research/TRANSLATION_CHECKPOINT','docs/research/TRANSLATION_RESUME_PLAN','docs/research/TRANSLATION_CONTINUATION_PROMPT']:
 for suffix in ['', '.ru']:docs.append(R/(name+suffix+'.md'))
links=0
for p in docs:
 t=p.read_text()
 for link in re.findall(r'\[[^\]]+\]\(([^)]+)\)',t):
  if '://' in link or link.startswith(('#','mailto:')):continue
  path=link.split('#')[0]
  assert (p.parent/path).exists(),('broken_link',str(p.relative_to(R)),path)
  links+=1
# Scan all new checkpoint text, not model/runtime binaries or unrelated user files.
for p in D.rglob('*'):
 if not p.is_file():continue
 t=p.read_text()
 assert not re.search(r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[A-Za-z0-9]{30,}|hf_[A-Za-z0-9]{30,}',t),('secret_marker',str(p.relative_to(D)))
 for old,new in replacements:
  assert old not in t,('unredacted_identifier',str(p.relative_to(D)))
before=json.loads((B/'protected-before.json').read_text())['protected']
protected={n:sha(R/n)==v['sha256'] and (R/n).stat().st_size==v['bytes'] for n,v in before.items()}
assert all(protected.values()),'foreign_files_changed'
owned=sha(R/'apps/macos/tests/runtime/MacMLXIntegrationTests.swift')
assert owned=='a0d2d89475c0a3b075272b486c540af8de156b5d3b1a54fff03bd6ee1aa84ebe'
result={'status':'pass','evidence_files':len(idx['files']),'evidence_bytes':sum(x['published_bytes'] for x in idx['files']),'full_text_fields_preserved':count,'explicit_diagnostic_path_redactions':len(seen),'relative_links':links,'protected_five_sha_and_size':protected,'owned_pending_swift_unchanged':owned,'scope':'preservation/docs only; no new model, app, build or device tests'}
(P/'validation.json').write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
print(json.dumps(result,ensure_ascii=False))
