#!/usr/bin/env python3
import collections,datetime,hashlib,json,pathlib
R=pathlib.Path('<REPO>')
B=R/'.build/translation-continuation-2026-12-01'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def pin(p):return {'path':str(p.resolve()),'bytes':p.stat().st_size,'sha256':sha(p)}
def read(n):return json.loads((B/n).read_text())
def save(p,v):
 with p.open('x') as f:json.dump(v,f,ensure_ascii=False,indent=2);f.write('\n')
 p.chmod(0o444)
 return pin(p)
rootp=B/'e10-hy30-root-quality-r1/review.json';peerp=B/'e10-hy30-independent-quality-r1/review.json'
assert sha(rootp)=='fafe561fdd3aca78c2feac3ae44df86393e9380872bd81472b5199032d38d5a4'
assert sha(peerp)=='30e23230315801e17b0900c91099ce05081487484cff5116b9844ad4633b70c7'
root=json.loads(rootp.read_text());peer=json.loads(peerp.read_text())
rlookup={(a['case_id'],a['label']):a for a in root['answers']}
plookup={(c['id'],a['label']):a for c in peer['cases'] for a in c['answers']}
assert set(rlookup)==set(plookup) and len(rlookup)==135
mapping=read('e10-hy30-blind-r1/mapping.private-until-review.json')
audit=read('e10-hy30-blind-r1/audit.private-until-review.json')
joined=[];seen=set();occurrences=0;disagreements=[]
for c in mapping['cases']:
 for a in c['answers']:
  key=(c['id'],a['label']);ra=rlookup[key];pa=plookup[key]
  assert ra['text_sha256']==pa['text_sha256']==a['text_sha256']
  if ra['verdict']!=pa['score']:
   disagreements.append(dict(case_id=c['id'],label=a['label'],root=ra['verdict'],independent=pa['score']))
  grouped=collections.defaultdict(list)
  for o in a['occurrences']:
   assert o['full_text_sha256']==a['text_sha256'] and o['code']==0 and o['thermal_valid'] is True
   grouped[o['variant']].append({k:o[k] for k in ['schedule','run_id','phase','profile','result_path','line','full_text_sha256']})
   occurrences+=1
  for variant,refs in grouped.items():
   identity=(c['id'],variant);assert identity not in seen;seen.add(identity)
   joined.append(dict(case_id=c['id'],original_id=c['original_id'],cohort=c['cohort'],
    direction=('en-ru' if c['target']=='ru' else 'ru-en'),variant=variant,label=a['label'],
    text_sha256=a['text_sha256'],root=ra['verdict'],independent=pa['score'],occurrences=refs))
assert occurrences==524
variants=sorted(set(x['variant'] for x in joined));counts={}
for variant in variants:
 counts[variant]={}
 for cohort in sorted(set(x['cohort'] for x in joined)):
  selected=[x for x in joined if x['variant']==variant and x['cohort']==cohort]
  if not selected:continue
  counts[variant][cohort]={}
  for direction in sorted(set(x['direction'] for x in selected)):
   rows=[x for x in selected if x['direction']==direction]
   counts[variant][cohort][direction]={'cases':len(rows),'root':dict(collections.Counter(x['root'] for x in rows)),
      'independent':dict(collections.Counter(x['independent'] for x in rows))}
bn={x['case_id']:x for x in joined if x['variant']=='accepted-bn-index9b-mlx-mtp2'}
severity={'pass':0,'minor':1,'major':2,'critical':3,'uncertain':0}
comparisons={}
for variant in variants:
 if variant=='accepted-bn-index9b-mlx-mtp2':continue
 rr=[x for x in joined if x['variant']==variant and x['cohort'] in ('known29','fresh8')]
 assert len(rr)==37
 comparisons[variant]={}
 for who in ['root','independent']:
  detail=[]
  for x in rr:
   base=bn[x['case_id']];a=severity[base[who]];c=severity[x[who]]
   detail.append({'id':x['case_id'],'direction':x['direction'],'cohort':x['cohort'],
      'baseline':base[who],'candidate':x[who],
      'confirmed_severity_comparison':'win' if c<a else 'loss' if c>a else 'tie',
      'major_fixed':a>=2 and c<2,'new_major':a<2 and c>=2,
      'contains_uncertainty':base[who]=='uncertain' or x[who]=='uncertain'})
  comparisons[variant][who]={'cases':detail,'by_direction':{
    direct:{'cases':len([x for x in detail if x['direction']==direct]),
      'confirmed_severity':dict(collections.Counter(x['confirmed_severity_comparison'] for x in detail if x['direction']==direct)),
      'major_fixed':[x['id'] for x in detail if x['direction']==direct and x['major_fixed']],
      'new_major':[x['id'] for x in detail if x['direction']==direct and x['new_major']],
      'uncertain_cases':[x['id'] for x in detail if x['direction']==direct and x['contains_uncertainty']]}
    for direct in ['ru-en','en-ru']}}
gs=read('e10-hy30-screen/greedy-summary.json');ps=read('e10-hy30-screen/profiles-summary.json')
timing={
 'greedy_pair_deltas_percent':[p['ordinary_full']['delta_percent'] for p in gs['pairs']],
 'greedy_control_drift_percent':gs['drift']['ordinary_full']['delta_percent'],
 'greedy_status':'INCONCLUSIVE_DRIFT_EXCEEDS_5_PERCENT',
 'profiles_control_drift_percent':ps['drift']['ordinary_full']['delta_percent'],
 'profiles_status':'SINGLE_UNPAIRED_PROFILE_BLOCKS_NOT_THREE_PAIR_CONFIRMATION',
 'ordinary_run_records':[dict(series=name,id=r['id'],variant=r['variant'],
   latency=r['scopes']['ordinary']['latency'],
   sampled_memory_bytes=r['scopes']['ordinary']['memory']['sampled_peak_by_metric'],
   load_seconds=[x['seconds'] for x in r['load_records']],thermal=r['thermal'])
    for name,d in [('greedy',gs),('profiles',ps)] for r in d['runs']],
 'limits':['Do not use the stable unpaired sampler series to replace the drifted paired series.',
 '87 paired ordinary observations per arm; p95 is preliminary, nearest-rank.',
 'Native GGUF mapped-weight footprint and MLX accounting differ. Native RSS/Metal around19.8GB versus Bn RSS around5.6GB; low native footprint is not a RAM saving.',
 'No repeat of the drifted screen to obtain a favorable control. Working80 is a predeclared distinct quality qualification.']
}
parity={k:dict(cases=len(audit[k]['cases']),all_observed_equal=audit[k]['all_observed_equal'])
        for k in ['production_research_greedy_parity','native_HF_stop_parity']}
assert all(x['all_observed_equal'] and x['cases']==38 for x in parity.values())
assert all(len(x['unique_full_sha256'])==len(x['unique_returned_sha256'])==1 for x in audit['stability'])
out=B/'e10-hy30-disclosure-r1';out.mkdir()
evidence_names=['e10-hy30-root-quality-r1/review.json','e10-hy30-independent-quality-r1/review.json',
'e10-hy30-blind-r1/mapping.private-until-review.json','e10-hy30-blind-r1/audit.private-until-review.json',
'e10-hy30-screen/greedy-summary.json','e10-hy30-screen/profiles-summary.json',
'e10-hy30-screen/predeclared-plan.json','e10-hy30-native-smoke.jsonl','e10-hy30-bn-verification-r2.json']
j={'schema':'kat.hy30.screen-disclosure.v1','status':'FROZEN_AFTER_BOTH_REVIEWS','created':datetime.datetime.now().astimezone().isoformat(),
 'evidence':[pin(B/n) for n in evidence_names],'unique_answers':135,'case_count':40,'raw_occurrences':occurrences,
 'counts':counts,'comparisons':comparisons,'disagreements':disagreements,'parity':parity,
 'stress':{'source_units':12,'variant_units':{'accepted-bn-index9b-mlx-mtp2':9,'hy30-production':18,
 'hy30-greedy-native':18,'hy30-greedy-hf':18,'hy30-sampled-seed2301':11,'hy30-sampled-seed2302':18,'hy30-sampled-seed2303':13},
 'all_major_completeness_failure':True,'greedy_new_behavior':'Six extra repetitions versus three omitted by Bn; both are defective. This blocks an unrestricted long-text quality claim.',
 'ordinary_timing_excluded':True},
 'timing':timing,'joined':joined,
 'methods':['Two frozen model-assisted readings, not human expert evaluation.',
 'Known Bn familiarity, root smoke-output familiarity and aggregate process-wall-time exposure were recorded before disclosure.',
 'Uncertain source readings remain separate from confirmed severity comparisons. Minor disagreement K027 is retained.',
 'No changed output, repeat, seed or stress answer was removed.']}
jp=save(out/'joined-review.json',j)
builder=B/'e10-hy30-finalist-prep-r1/finalist_schedule.py'
assert sha(builder)=='38a5aafc35f313c466c69768bf5cacb83c67d33f1ffb571c75df55b26d5f2253'
d={'schema':'kat.hy30.finalist-root-decision.v1','host_id':'m1-max','phase':'working80',
 'status':'ADMIT_WORKING80','eligible':True,'profile':'native-control',
 'created':datetime.datetime.now().astimezone().isoformat(),
 'parent_inputs_sha256':'d52d7127e345f6c6057b8334ae5d5d8ac9aabbc863e1526df14c6b7bc7699783',
 'corpus_manifest_sha256':'9f5e801f0eff733f0af1f41ddebde9d18c51dab99f5ef6471b707aa4bb9e3f3f',
 'profile_fingerprint_sha256':'27bbd6258e9519e7b3448eba7740e8506659ae965607f17a495ab23d4def9b8a',
 'builder_sha256':sha(builder),'no_best_seed_selection':True,'new_heldout20_not_read':True,'working_review':None,
 'screen_evidence':[pin(B/n) for n in evidence_names]+[jp],
 'reason':'Both frozen reviews find two confirmed Bn major errors (nucleobases and07:45) fixed by greedy Hy30 on37 ordinary cases, with zero new confirmed major/critical ordinary errors. RUEN has zero major in both; ENRU improves2 to0. Sampling is not selected because the all-seed set retains the time error on2301 and adds variability, not a consistent gain over greedy. Production and research/native/HF greedy outputs match all38 cases. This warrants one expanded working80 quality screen for a possible explicit Mac quality profile, despite higher memory cost and without a speed claim. Stress remains a major defect: greedy18/12 units versus Bn9/12. Its changed failure mode is retained and restricts any later scope; this is not product acceptance or unrestricted document/Voice admission. Pair drift8.872% invalidates exact speed comparison. No cause was isolated, so the screen is not rerun. Working80 is the planned new quality cohort with a fresh control and unchanged profile; final100 requires a separate frozen working review.',
 'limits':{'allow_product_integration':False,'allow_catalog_or_auto_change':False,
 'allow_voice_default':False,'allow_unrestricted_long_document_claim':False,'allow_final100_now':False,
 'new_heldout20_opened':False,'fresh8_error_evidence_retained':True,
 'comparison':'Complete model/runtime configurations; model weight effect is not isolated.',
 'compute_window':'Reserved separately through local coordination; no operation launched by this decision.'}}
dp=save(B/'e10-hy30-screen-decision-r1.json',d)
print(json.dumps({'joined_review':jp,'decision':dp,'disagreements':disagreements,
 'greedy_quality':comparisons['hy30-production']['independent']['by_direction'],
 'drift_percent':timing['greedy_control_drift_percent']},ensure_ascii=False))
