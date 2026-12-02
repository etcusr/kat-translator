"""Save existing research evidence for a user-requested stop; never execute research."""
from pathlib import Path
import json, hashlib, subprocess, re, datetime, os
R=Path('<REPO>')
B=R/'.build/translation-continuation-2026-12-01'
P=B/'pause-checkpoint-2026-12-02-r1'
D=R/'docs/benchmarks/translation-research-pause-2026-12-02'
assert not D.exists(), 'Fresh checkpoint destination required'
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def save(p,v):
 p.parent.mkdir(parents=True,exist_ok=True)
 p.write_text(json.dumps(v,ensure_ascii=False,indent=2)+'\n')
small_ext={'.json','.jsonl','.log','.txt','.md','.py','.swift','.patch','.diff','.cpp','.h','.c','.jinja','.sh','.yaml','.yml','.toml','.1','.empty'}
selected=[]; excluded=[]
def add(p,target,category):
 if not p.is_file() or p.is_symlink():return
 rel=str(p.relative_to(R))
 reason=None
 if any(x in p.parts for x in ('__pycache__','cache','numba-cache','tree','.git','site','wheels')):reason='retained_runtime_or_historical_source_tree'
 elif 'private' in p.name.lower() or p.suffix in ('.hex','.bin'):reason='private_blinding_key_or_mapping_retained_locally'
 elif 'e10-hy30-finalist-corpus-v1' in p.parts and p.name in ('all.json','heldout.json','new-heldout-source.json'):reason='unopened_new_heldout20'
 elif p.suffix not in small_ext and p.name!='LICENSE':reason='binary_or_nonselected_input_retained_locally'
 elif p.stat().st_size>10000000:reason='large_input_retained_locally'
 elif p.name in ('tokenizer.json','vocab.json','merges.txt'):reason='model_tokenizer_payload_retained_locally_manifest_pinned'
 if reason:
  # File metadata only; do not hash large payloads, private keys or frozen whole source trees.
  e={'source':rel,'bytes':p.stat().st_size,'reason':reason}
  if reason=='unopened_new_heldout20':e['sha256']=sha(p)
  excluded.append(e);return
 if p.suffix=='.md':target += '.txt'
 selected.append({'source':rel,'destination':target,'category':category})
for top in sorted(B.iterdir()):
 if not top.name.startswith(('e10','e11')):continue
 if top.is_dir():
  for root,dirs,files in os.walk(top):
   dirs[:]=[d for d in dirs if d not in ('tree','__pycache__','cache','numba-cache','.git','site','wheels')]
   for n in sorted(files):
    p=Path(root)/n
    access='public'
    if top.name=='e10-hy30-finalist-working80-r1' and (p.suffix=='.jsonl' or 'analysis' in p.name or p.name.endswith('.log')):access='restricted_until_two_quality_freezes'
    add(p,'evidence/'+str(p.relative_to(B)),access)
 else:add(top,'evidence/'+top.name,'public')
for p in sorted(B.glob('*.py')):
 if any(x in p.name for x in ('hy30','nativelong','e10','e11')) or p.name in ('functional_outer_guard.py','publish_stage.py','validate_publication.py','update_stage_docs.py'):
  add(p,'evidence/helpers/'+p.name,'preserved_source_not_automatic_execution')
O=R/'.build/e10-omni-prep'
for root,dirs,files in os.walk(O):
 rp=Path(root)
 dirs[:]=[d for d in dirs if d not in ('site','cache','wheels','__pycache__')]
 for n in sorted(files):
  p=rp/n
  add(p,'evidence/omni-preparation/'+str(p.relative_to(O)),'public')
# Keep the exact pre-stop uncommitted research scripts; no integration or implementation change.
untracked=subprocess.check_output(['git','ls-files','--others','--exclude-standard','scripts/research'],cwd=R,text=True).splitlines()
for name in untracked:
 p=R/name
 add(p,'source-snapshot/'+name,'prepared_or_research_source_not_product_acceptance')
# Preserve the pending owned Swift test addition without staging it as a product change.
live=R/'apps/macos/tests/runtime/MacMLXIntegrationTests.swift'
assert sha(live)=='a0d2d89475c0a3b075272b486c540af8de156b5d3b1a54fff03bd6ee1aa84ebe'
src=P/'owned-dirty-source'
src.mkdir()
(src/'MacMLXIntegrationTests.swift').write_bytes(live.read_bytes())
patch=subprocess.check_output(['git','diff','--','apps/macos/tests/runtime/MacMLXIntegrationTests.swift'],cwd=R)
(src/'MacMLXIntegrationTests.patch').write_bytes(patch)
for p in src.iterdir():add(p,'source-snapshot/owned-dirty/'+p.name,'pending_test_preparation_not_applied_or_accepted')
# Existing host receipts only; no binaries/resources/runtime tree copies or execution.
H=Path('<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3')
ext=[]
for label,host in [('b0','KatMLXAcceptance-E11-B0-20261201-r2'),('bn','KatMLXAcceptance-E11-Bn-20261201-r3')]:
 for rel in ['root-build-r1/receipt.json','preparation.json','e11-inputs/stage.json']:
  source=H/host/rel
  assert source.is_file(),source
  target=P/'external-host-receipts'/label/rel
  target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(source.read_bytes())
  ext.append({'source':str(source),'snapshot':str(target.relative_to(R)),'sha256':sha(source)})
  add(target,'evidence/external-host-receipts/'+label+'/'+rel,'built_staged_not_executed')
for p in [P/'state.json',P/'root-hy30-working80-review-draft.md']:
 add(p,'checkpoint/'+p.name,'restricted_root_draft_not_independent_review' if 'draft' in p.name else 'public')
save(P/'external-host-source-receipt.json',ext)
add(P/'external-host-source-receipt.json','checkpoint/external-host-source-receipt.json','public')
spec_old=json.loads((B/'e09-publication-root-r1/publication-spec.json').read_text())
spec={'destination':str(D.relative_to(R)),'files':[{'source':x['source'],'destination':x['destination']} for x in selected],'replacements':spec_old.get('replacements',[])}
assert len({x['destination'] for x in selected})==len(selected)
manifest={'schema':1,'created_utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'state':'user_requested_stop_not_stage_completion','files':[dict(x,bytes=(R/x['source']).stat().st_size,sha256=sha(R/x['source'])) for x in selected],'excluded':excluded,'notes':['Private mappings/label keys/new heldout20 are preserved at original paths and must not be opened before their gates.','All frozen whole source trees, weights, runtime installations, compiled binaries and synthetic audio stay at original paths; existing manifests pin them.','Historical Markdown is saved as .md.txt to distinguish preserved evidence from current linked instructions.','Current untracked research scripts and own dirty Swift test are snapshotted without applying or accepting prepared E11 changes.']}
save(P/'source-manifest.json',manifest)
spec['files'].append({'source':str((P/'source-manifest.json').relative_to(R)),'destination':'checkpoint/source-manifest.json'})
save(P/'publication-spec.json',spec)
print(json.dumps({'selected_files':len(selected),'selected_bytes':sum(x['bytes'] for x in manifest['files']),'excluded_file_records':len(excluded),'source_manifest_sha256':sha(P/'source-manifest.json'),'spec':str((P/'publication-spec.json').relative_to(R))}))
