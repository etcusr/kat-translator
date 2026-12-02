#!/usr/bin/env python3
import ast,copy,datetime,difflib,hashlib,json,pathlib
R=pathlib.Path('<REPO>')
B=R/'.build/translation-continuation-2026-12-01'
old=B/'e10-nativelong-prep/bridge-r1';new=B/'e10-nativelong-prep/bridge-r2'
old_doc=B/'e10-nativelong-plan-aligned-r1/document-r1';new_doc=old_doc.with_name('document-r2')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def pin(p):return {'path':str(p.resolve()),'bytes':p.stat().st_size,'sha256':sha(p)}
def save(p,v):
 with p.open('x') as f:json.dump(v,f,ensure_ascii=False,indent=2);f.write('\n')
 return pin(p)
def copy_exact(a,b):
 with b.open('xb') as f:f.write(a.read_bytes())
 assert sha(a)==sha(b)
before=json.loads((old/'manifest.json').read_text())
assert sha(old/'manifest.json')=='b7445b527b6205f5b8ce131147b2687fa1a739073f7d1a3cd3ea4c92e860300d'
failure=json.loads((B/'e10-nativelong-smoke-operation-r1/receipt.json').read_text())
assert failure['status']=='failed' and failure['exit_code']==1
raw=[json.loads(l) for l in (old_doc/'smoke.jsonl').read_text().splitlines()]
assert len(raw)==1 and raw[0]['type']=='failed' and 'ot_mt_load_config' in raw[0]['error']
assert not new.exists() and not new_doc.exists()
new.mkdir();new_doc.mkdir()
for name in ['TranslationRuntime.cpp','TranslationRuntime.h','build.py']:copy_exact(old/name,new/name)
exports=(old/'exports.txt').read_text()
assert '_ot_mt_load_config\n' not in exports and exports.count('_ot_mt_load\n')==1
changed=exports.replace('_ot_mt_load\n','_ot_mt_load\n_ot_mt_load_config\n',1)
with (new/'exports.txt').open('x') as f:f.write(changed)
m=copy.deepcopy(before)
m['library']=str(new/'libNativeLongDocument.dylib')
m['compile_argv']=[v.replace(str(old),str(new)) for v in m['compile_argv']]
m['generated']=[pin(new/pathlib.Path(row['path']).name) for row in before['generated']]
assert m['inputs']==before['inputs']
assert m['compile_argv']==[v.replace(str(old),str(new)) for v in before['compile_argv']]
m['successor']={'created':datetime.datetime.now().astimezone().isoformat(),
 'prior_manifest':pin(old/'manifest.json'),'failed_operation':pin(B/'e10-nativelong-smoke-operation-r1/receipt.json'),
 'failed_raw':pin(old_doc/'smoke.jsonl'),'change':'Add only _ot_mt_load_config to exported_symbols_list. Existing C++ implementation/header/compiler options/static libraries and model profile are unchanged.',
 'model_load_reached_in_failed_attempt':False,'prior_artifacts_retained':True}
mp=save(new/'manifest.json',m)
copy_exact(old_doc/'corpus.json',new_doc/'corpus.json')
plan=json.loads((old_doc/'plan.json').read_text())
assert sha(old_doc/'plan.json')=='a826d60874e6a192833cc773f51fff4db0608ad0f0fabe37bc582899f9ffa53e'
newplan=json.loads(json.dumps(plan).replace(str(old_doc),str(new_doc)))
newplan['bridge_manifest']=mp
newplan['corpus']=pin(new_doc/'corpus.json')
newplan['successor']={'prior_plan':pin(old_doc/'plan.json'),'change':'Export-only native ABI correction; fresh evidence directory; all corpus/schedule/controls/budgets/sampler/runtime dependency/helper bytes retained.',
 'bridge_manifest':mp,'failed_smoke':pin(old_doc/'smoke.jsonl')}
for k in ['bn_plan','schedule','controls','model','model_expected','runtime_packages','python','metrics',
          'profile_inputs','helpers','metrics_helper','budget']:
 assert newplan[k]==plan[k],k
pp=save(new_doc/'plan.json',newplan)
a=json.loads((B/'e10-nativelong-plan-aligned-r1/admission-r1.json').read_text())
a['created']=datetime.datetime.now().astimezone().isoformat()
a['candidate_plan']=pp
a['successor']={'prior_admission':pin(B/'e10-nativelong-plan-aligned-r1/admission-r1.json'),
 'reason':'Repair observed missing exported ABI symbol before model load. No new weights, sampler, templates, corpus, decoding budgets or scientific eligibility.',
 'download_reuse':pin(B/'e10-nativelong-plan-aligned-r1/download-r1.json')}
ap=save(B/'e10-nativelong-plan-aligned-r1/admission-r2.json',a)
t=ast.parse((B/'e10-nativelong-plan-aligned-r1/nativelong_runtime.py').read_text())
required=[]
for n in ast.walk(t):
 if isinstance(n,ast.Dict) and any(isinstance(k,ast.Constant) and k.value=='load_config' for k in n.keys):
  required=['_ot_mt_'+k.value for k in n.keys]
assert required and set(required)<=set(changed.splitlines())
assert set(changed.splitlines())-set(exports.splitlines())=={'_ot_mt_load_config'}
review={'status':'SOURCE_CORRECTION_VERIFIED_NOT_BUILT','prior_operation':pin(B/'e10-nativelong-smoke-operation-r1/receipt.json'),
 'required_ctypes_symbols':required,'missing_before':sorted(set(required)-set(exports.splitlines())),'missing_after':[],
 'cpp_header_build_byte_equal':True,'all_scientific_plan_fields_equal':True,
 'bridge_manifest':mp,'candidate_plan':pp,'admission':ap}
save(new/'source-correction-review.json',review)
with (new/'exports.patch').open('x') as f:f.write(''.join(difflib.unified_diff(exports.splitlines(True),changed.splitlines(True),fromfile='bridge-r1/exports.txt',tofile='bridge-r2/exports.txt')))
for p in [new/'TranslationRuntime.cpp',new/'TranslationRuntime.h',new/'build.py',new/'exports.txt',new/'manifest.json',new_doc/'corpus.json',new_doc/'plan.json',B/'e10-nativelong-plan-aligned-r1/admission-r2.json']:p.chmod(0o444)
print(json.dumps(review,ensure_ascii=False))
