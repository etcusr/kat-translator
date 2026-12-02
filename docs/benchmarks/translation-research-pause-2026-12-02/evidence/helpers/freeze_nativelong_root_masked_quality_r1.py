#!/usr/bin/env python3
import collections,datetime,hashlib,json
from pathlib import Path
R=Path('<REPO>');B=R/'.build/translation-continuation-2026-12-01';O=B/'e10-nativelong-root-masked-quality-r1'
def pin(p):
 d=p.read_bytes();return {'path':str(p.relative_to(R)),'bytes':len(d),'sha256':hashlib.sha256(d).hexdigest()}
def write(p,d):
 with p.open('x') as f:json.dump(d,f,ensure_ascii=False,indent=2);f.write('\n')
 return pin(p)
assert not (O/'review.json').exists()
expected={'known3.json':'8047c21a30b2222c8ba8302ea27c985eb3505b012373554372963d71f86a3ebd','fresh4.json':'8845662813437b94e608a2dd1b46261978d38d0e53a9b5130cc994cc627a3e03','coverage.json':'1a5a5187e6d873a67f223e2ddf85860b012513b9a52b34abe9a9b901f21ba2e6','packet-manifest.json':'579c99d93bc22c9d56d0f7855d06471847399e4deb8caa396303010711e65e83'}
inputs=[];cases={}
for name,sha in expected.items():
 p=B/'e10-nativelong-blind-r1'/name;v=pin(p);assert v['sha256']==sha;inputs.append(v)
 if name in ['known3.json','fresh4.json']:
  for c in json.loads(p.read_text())['cases']:assert c['id'] not in cases;cases[c['id']]=c
pr=B/'e10-nativelong-semantic-prereg-r1/expectations.json';assert pin(pr)['sha256']=='c5bd797ead21439bfff963345a7d9b64061b9d223819afc6744cb617068203e2';inputs.append(pin(pr))
criteria={c['id']:c for c in json.loads(pr.read_text())['cases']};notes=json.loads((O/'reading-notes.json').read_text());result=[];counts=collections.Counter();n=0
for manual in notes['cases']:
 c=cases[manual['id']];q=criteria[manual['original']];assert len(c['source_blocks'])==q['source_block_count'];assert [x[0] for x in manual['checks']]==[x['id'] for x in q['checks']]
 answers={a['label']:a for a in c['answers']};assert set(answers)=={'A','B'}
 for a in answers.values():
  assert hashlib.sha256(a['output'].encode()).hexdigest()==a['output_sha256'];assert len(a['output'].split('\n\n'))==len(c['source_blocks']),(c['id'],a['label'])
 rows=[]
 for row,criterion in zip(manual['checks'],q['checks']):
  for label,status in zip(['A','B'],row[1:3]):
   assert status in ['pass','minor','major','critical','uncertain'];a=answers[label];paragraphs=a['output'].split('\n\n');n+=1;counts[(c['cohort'],label,status)]+=1
   rows.append({'criterion_id':row[0],'label':label,'severity':status,'assessment_ru':row[3],'expectation':criterion['expectation'],'dimensions':criterion['dimensions'],'source_blocks_one_based':criterion['source_blocks'],'source_quotes':[c['source_blocks'][i-1] for i in criterion['source_blocks']],'output_quotes':[paragraphs[i-1] for i in criterion['source_blocks']],'output_sha256':a['output_sha256']})
 result.append({'id':c['id'],'preregistered_case_id':q['id'],'cohort':c['cohort'],'source':c['source_language'],'target':c['target_language'],'layout':c['layout'],'source_sha256':c['source_sha256'],'source_blocks_read':len(c['source_blocks']),'all_source_and_output_text_read':True,'answer_pins':[{'label':a['label'],'sha256':a['output_sha256']} for a in c['answers']],'criterion_assessments':rows})
assert n==104 and len(result)==7 and sum(c['source_blocks_read'] for c in result)==57
limitations=['Model-assisted semantic review, not independent human expert assessment.','Root previously read all Bn document outputs and the previous independent Bn review; many Bn phrases can be recognized despite new per-case opaque labels. No claim of perfect blind identities.','Current private mapping, closed audit/key, current per-case timings and current independent masked semantic review were not read before this freeze.','All 14 full unique outputs and all 57 source blocks were read in the current public packet. All 52 preregistered criteria were assessed separately for both labels.','Earlier root-only Bn support backup severity was disputed. Here both before/until formulations are conservatively minor because the rest of the dialogue preserves keeping the copy; disagreement history is retained.','NativeLong result is an unpaired seven-document screen with two repeats; no model-only or precise speed claim can follow from this quality review.','Labels are independent per case and must not be aggregated as model identities.']
review={'schema':'kat.nativelong.masked-semantic-review.v1','reviewer':'root','created':datetime.datetime.now().astimezone().isoformat(),'status':'frozen_before_current_private_mapping_and_independent_masked_review','inputs':inputs,'manual_notes':pin(O/'reading-notes.json'),'limitations':limitations,'coverage':{'cases':7,'known_cases':3,'fresh_cases':4,'source_blocks':57,'unique_outputs':14,'criteria':52,'criterion_label_assessments':104,'known_criterion_label_assessments':32,'fresh_criterion_label_assessments':72},'cases':result}
a=write(O/'review.json',review)
coverage={'schema':'kat.nativelong.root-coverage.v1','manual_full_reading':True,'checked_output_sha256':14,'checked_criterion_quotes':104,'by_cohort_status':{cohort:dict(collections.Counter(v['severity'] for c in result if c['cohort']==cohort for v in c['criterion_assessments'])) for cohort in ['known3','fresh4']},'private_read_before_freeze':False,'peer_read_before_freeze':False}
b=write(O/'coverage.json',coverage)
freeze={'schema':'kat.research.freeze.v1','created':datetime.datetime.now().astimezone().isoformat(),'files':[pin(O/'reading-notes.json'),a,b,pin(Path(__file__))]}
f=write(O/'freeze-manifest.json',freeze)
for p in O.iterdir():
 if p.is_file():p.chmod(0o444)
print(json.dumps({'review':a,'freeze':f,'coverage':coverage},ensure_ascii=False))
