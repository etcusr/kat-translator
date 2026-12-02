#!/usr/bin/env python3
import collections,datetime,hashlib,json,statistics
from pathlib import Path
R=Path('<REPO>');B=R/'.build/translation-continuation-2026-12-01';O=B/'e10-nativelong-disclosure-r1'
def pin(p):
 z=p.read_bytes();return {'path':str(p.relative_to(R)),'bytes':len(z),'sha256':hashlib.sha256(z).hexdigest()}
def read(n,sha=None):
 p=B/n
 if sha:assert pin(p)['sha256']==sha,(n,pin(p))
 return json.loads(p.read_text())
def write(p,d):
 with p.open('x') as f:json.dump(d,f,ensure_ascii=False,indent=2);f.write('\n')
 return pin(p)
root=read('e10-nativelong-root-masked-quality-r1/review.json','976906c5867daf2ebe7a0b69491a8ba1116a926cf1bce6d81a085434a591e9fb')
peer=read('e10-nativelong-independent-quality-r1/review.json','7d4e306a70ec5423e1253ec803f9d70002ba4f5d9e948006f690761163682103')
mapname='e10-nativelong-blind-r1/mapping.private-until-review.json';mapping=read(mapname)
O.mkdir(exist_ok=False)
rc={c['id']:c for c in root['cases']};pc={c['id']:c for c in peer['cases']};joined=[];occurrences=0;disagreements=[]
for m in mapping['answers']:
 ident,label=m['public_id'],m['label'];a=next(x for x in pc[ident]['answers'] if x['label']==label);rr=[x for x in rc[ident]['criterion_assessments'] if x['label']==label]
 assert a['output']==m['output'] and a['output_sha256']==m['output_sha256'] and hashlib.sha256(m['output'].encode()).hexdigest()==m['output_sha256']
 assert all(x['output_sha256']==m['output_sha256'] for x in rr)
 series={x['series'] for x in m['origins']};assert len(series)==1;variant=next(iter(series));assert variant in ['bn','candidate'];assert len(m['origins'])==2 and {x['repeat'] for x in m['origins']}=={1,2}
 origins=[]
 for x in m['origins']:
  lines=Path(x['source_file']).read_bytes().splitlines();line=lines[x['line']-1];assert hashlib.sha256(line).hexdigest()==x['row_sha256'];assert json.loads(line)==x['row'];assert x['output']==m['output'];occurrences+=1
  origins.append({k:x[k] for k in ['series','case_id','repeat','source_file','line','row_sha256']})
 scores=[]
 for r,p in zip(rr,a['criteria']):
  assert r['criterion_id']==p['id'] and r['expectation']==p['expectation'];item={'id':p['id'],'root':r['severity'],'peer':p['score'],'confirmed_major':r['severity']=='major' and p['score']=='major'};scores.append(item)
  if item['root']!=item['peer']:disagreements.append(dict(case=ident,label=label,variant=variant,**item))
 rank={'pass':0,'minor':1,'uncertain':1,'major':2,'critical':3}
 worst=max((x['severity'] for x in rr),key=lambda x:rank[x])
 joined.append({'id':ident,'original_id':m['case_id'],'cohort':rc[ident]['cohort'],'source':rc[ident]['source'],'target':rc[ident]['target'],'label':label,'variant':variant,'output_sha256':m['output_sha256'],'origins':origins,'root_case_severity':worst,'peer_case_severity':a['document_score'],'criteria':scores})
assert len(joined)==14 and occurrences==28 and sum(len(x['criteria']) for x in joined)==104
summary={}
for reviewer,key in [('root','root_case_severity'),('peer','peer_case_severity')]:
 summary[reviewer]={}
 for variant in ['bn','candidate']:
  z=[x for x in joined if x['variant']==variant]
  summary[reviewer][variant]={'cases':dict(collections.Counter(x[key] for x in z)),'criteria':dict(collections.Counter(s[reviewer] for x in z for s in x['criteria'])),'by_direction':{src+'->'+dst:{'cases':dict(collections.Counter(x[key] for x in z if x['source']==src and x['target']==dst)),'criteria':dict(collections.Counter(s[reviewer] for x in z if x['source']==src and x['target']==dst for s in x['criteria']))} for src,dst in [('ru','en'),('en','ru')]},'by_cohort':{co:dict(collections.Counter(x[key] for x in z if x['cohort']==co)) for co in ['known3','fresh4']}}
comparisons={}
for reviewer,key in [('root','root_case_severity'),('peer','peer_case_severity')]:
 rows=[]
 for ident in rc:
  z={x['variant']:x for x in joined if x['id']==ident};s0=z['bn'][key];s1=z['candidate'][key];rank={'pass':0,'minor':1,'major':2,'critical':3};verdict='uncertain' if 'uncertain' in [s0,s1] else ('tie' if rank[s0]==rank[s1] else 'candidate_win' if rank[s1]<rank[s0] else 'candidate_loss')
  rows.append({'id':ident,'direction':z['bn']['source']+'->'+z['bn']['target'],'bn':s0,'candidate':s1,'verdict':verdict})
 comparisons[reviewer]={'cases':rows,'by_direction':{di:dict(collections.Counter(x['verdict'] for x in rows if x['direction']==di)) for di in ['ru->en','en->ru']}}
metrics={}
for variant,n,field in [('bn','e10-nativelong-bn-gate-poste05-r2/results.jsonl','total_seconds'),('candidate','e10-nativelong-plan-aligned-r1/document-r2/results.jsonl','seconds')]:
 p=B/n;allrows=[json.loads(l) for l in p.read_text().splitlines() if l.strip()];ds=[x for x in allrows if x['type']=='document'];assert len(ds)==14
 values=[x[field] for x in ds];measure=[]
 for x in ds:
  for key in ['metrics_before','metrics_after','sampled_process_peaks']:
   if isinstance(x.get(key),dict):measure.append(x[key])
 maxes={key:max(x.get(key,0) for x in measure) for key in ['footprint','resident','resident_process_peak','metal_allocated','thermal']}
 metrics[variant]={'source':pin(p),'completion':allrows[-1],'documents':14,'sum_document_seconds_descriptive':sum(values),'median_document_seconds_descriptive':statistics.median(values),'process_observed_max_bytes':maxes,'per_document':[{'case_id':x['case_id'],'repeat':x['repeat'],'seconds_descriptive':x[field],'whole_prompt_tokens':x.get('whole_prompt_tokens'),'source':x['source'],'target':x['target']} for x in ds]}
result={'schema':'kat.nativelong.disclosed-results.v1','created':datetime.datetime.now().astimezone().isoformat(),'disclosure_after_both_freezes':True,'inputs':[pin(B/n) for n in ['e10-nativelong-root-masked-quality-r1/review.json','e10-nativelong-root-masked-quality-r1/freeze-manifest.json','e10-nativelong-independent-quality-r1/review.json','e10-nativelong-independent-quality-r1/freeze-manifest.json',mapname]],'coverage':{'unique_answers':14,'origins':occurrences,'criterion_label_comparisons':104,'same_scores':104-len(disagreements),'different_scores':len(disagreements)},'answers':joined,'reviewer_summaries':summary,'paired_case_quality':comparisons,'disagreements':disagreements,'descriptive_metrics':metrics,'limits':['Two repetitions of seven documents are not independent quality cases.','Different model, runtime and full-document/chunk policy; unpaired screen cannot isolate any factor.','Both controls drift above 5%; no precise relative speed, speed advantage, or quantified slowdown claim.','Native mapped weight footprint and embedded MLX footprint use different accounting; do not infer app RAM saving or add RSS and Metal.','Maxima use available document process observations, not the whole app/Voice combination or necessarily continuous complete lifetimes.','All frozen root/peer severity disagreements retained. No majority adjudication or retrospective label editing.']}
a=write(O/'joined-review.json',result)
decision={'schema':'kat.nativelong.screen-decision.v1','created':result['created'],'status':'not_promoted_from_limited_document_screen','evidence':a,'launch_conditions':{'document_scenario':True,'official_specific_routes':True,'fresh_bn_review_before_candidate':True,'technical_smoke_pass':True,'full7x2_documents':True},'decision':{'product_integration':False,'finalist100':False,'expanded_long_document_series':False,'retain_current_bn_chunking':True},'reason':['The candidate preserves all source blocks and repairs several Bn wording/terminology defects, but adds a confirmed operational qualifier signed upon unloading on the known logistics document.','The two independent frozen readings disagree materially about the net case-level benefit: root sees Bn2 versus candidate1 major-error documents, peer sees Bn2 versus candidate3. Shared backup timing, candidate Wednesday afternoon shift and Bn identifier severity remain explicit disputes.','RU->EN contains the new confirmed logistics error; EN->RU improved terms coexist with a disputed earlier acceptance deadline. No sufficiently clear improvement across the intended mandatory document routes supports selecting a new long-document profile now.','No reliable resource advantage supports adoption: both control series drift beyond5%, there are no paired candidate/control blocks, and memory scopes/accounting differ.','Seven mostly short-to-medium documents, one process per model and two repeats do not demonstrate the advertised maximum context or whole-app behavior. Preserve this negative/mixed screen without expanding or retuning to seek a favorable result.'],'return_condition':'A concrete changed model/runtime/profile or a newly defined user document need addresses the observed tradeoffs; use a new preregistered experiment and fresh controls.','scope':'Decision applies to this pinned Q4_K_M native MTP0/8192 context profile versus current Bn chunking; not a claim about every NativeLong configuration or direction.','timing_claim_allowed':False,'raw_and_reviews_preserved':True,'all_source_blocks_retained':True}
z=write(O/'decision.json',decision);f=write(O/'freeze-manifest.json',{'schema':'kat.research.freeze.v1','files':[a,z,pin(Path(__file__))]})
for p in O.iterdir():p.chmod(0o444)
print(json.dumps({'joined':a,'decision':z,'freeze':f,'summary':summary,'comparisons':comparisons,'metrics':{v:{k:d[k] for k in ['sum_document_seconds_descriptive','median_document_seconds_descriptive','process_observed_max_bytes','completion']} for v,d in metrics.items()}},ensure_ascii=False))
