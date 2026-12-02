#!/usr/bin/env python3
import ast,copy,datetime,difflib,hashlib,json,pathlib
R=pathlib.Path('<REPO>');B=R/'.build/translation-continuation-2026-12-01'
old=B/'e10-nativelong-prep/bridge-r1';new=B/'e10-nativelong-prep/bridge-r2'
old_doc=B/'e10-nativelong-plan-aligned-r1/document-r1';new_doc=old_doc.with_name('document-r2')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def pin(p):return {'path':str(p.resolve()),'bytes':p.stat().st_size,'sha256':sha(p)}
def save(p,v):
 with p.open('x') as f:json.dump(v,f,ensure_ascii=False,indent=2);f.write('\n')
 p.chmod(0o444);return pin(p)
for n in ['TranslationRuntime.cpp','TranslationRuntime.h','build.py']:assert sha(old/n)==sha(new/n),n
exports=(old/'exports.txt').read_text();changed=(new/'exports.txt').read_text()
assert changed==exports.replace('_ot_mt_load\n','_ot_mt_load\n_ot_mt_load_config\n',1)
m=json.loads((new/'manifest.json').read_text());before=json.loads((old/'manifest.json').read_text())
assert m['inputs']==before['inputs']
assert m['compile_argv']==[v.replace(str(old),str(new)) for v in before['compile_argv']]
for r in m['generated']:assert pin(pathlib.Path(r['path']))==r
assert not (new/'build-receipt.json').exists()
assert not (new_doc/'plan.json').exists()
partial=new_doc/'corpus.json';assert partial.is_file() and partial.stat().st_size==0
partial.rename(new_doc/'corpus.preparation-failed.empty')
save(new_doc/'preparation-interruption.json',{'status':'RESUMED_OWN_SOURCE_PREPARATION_BEFORE_BUILD_OR_INFERENCE',
 'failed_script':pin(B/'prepare_nativelong_export_successor_r2.py'),
 'observed_exception':'FileNotFoundError: document-r1/corpus.json does not exist. Source corpus is referenced by plan, not located beside it.',
 'partial_artifact_preserved':pin(new_doc/'corpus.preparation-failed.empty'),
 'resolution':'Read the original exact corpus path from the frozen plan and retain its original pin. Do not copy or replace it.',
 'no_build_or_model_or_admission_started':True})
plan=json.loads((old_doc/'plan.json').read_text())
assert sha(old_doc/'plan.json')=='a826d60874e6a192833cc773f51fff4db0608ad0f0fabe37bc582899f9ffa53e'
assert pin(pathlib.Path(plan['corpus']['path']))==plan['corpus']
newplan=json.loads(json.dumps(plan).replace(str(old_doc),str(new_doc)))
newplan['bridge_manifest']=pin(new/'manifest.json')
newplan['corpus']=plan['corpus']
newplan['successor']={'prior_plan':pin(old_doc/'plan.json'),'change':'Export-only native ABI correction; fresh evidence directory; original corpus reused. All schedule, controls, budgets, sampler and runtime dependencies unchanged.',
 'bridge_manifest':pin(new/'manifest.json'),'failed_smoke':pin(old_doc/'smoke.jsonl'),
 'preparation_interruption':pin(new_doc/'preparation-interruption.json')}
for k in ['bn_plan','schedule','controls','model','model_expected','runtime_packages','python','metrics',
          'profile_inputs','helpers','metrics_helper','budget','corpus']:assert newplan[k]==plan[k],k
pp=save(new_doc/'plan.json',newplan)
a=json.loads((B/'e10-nativelong-plan-aligned-r1/admission-r1.json').read_text())
a['created']=datetime.datetime.now().astimezone().isoformat();a['candidate_plan']=pp
a['successor']={'prior_admission':pin(B/'e10-nativelong-plan-aligned-r1/admission-r1.json'),
 'reason':'Repair observed missing exported ABI symbol before model load. Scientific inputs and eligibility unchanged.',
 'download_reuse':pin(B/'e10-nativelong-plan-aligned-r1/download-r1.json')}
ap=save(B/'e10-nativelong-plan-aligned-r1/admission-r2.json',a)
t=ast.parse((B/'e10-nativelong-plan-aligned-r1/nativelong_runtime.py').read_text());required=[]
for n in ast.walk(t):
 if isinstance(n,ast.Dict) and any(isinstance(k,ast.Constant) and k.value=='load_config' for k in n.keys):
  required=['_ot_mt_'+k.value for k in n.keys]
assert required and set(required)<=set(changed.splitlines())
review={'status':'SOURCE_CORRECTION_VERIFIED_NOT_BUILT','prior_operation':pin(B/'e10-nativelong-smoke-operation-r1/receipt.json'),
 'required_ctypes_symbols':required,'missing_before':sorted(set(required)-set(exports.splitlines())),'missing_after':[],
 'cpp_header_build_byte_equal':True,'all_scientific_plan_fields_equal':True,
 'bridge_manifest':pin(new/'manifest.json'),'candidate_plan':pp,'admission':ap}
save(new/'source-correction-review.json',review)
with (new/'exports.patch').open('x') as f:f.write(''.join(difflib.unified_diff(exports.splitlines(True),changed.splitlines(True),fromfile='bridge-r1/exports.txt',tofile='bridge-r2/exports.txt')))
for p in new.iterdir():
 if p.is_file():p.chmod(0o444)
print(json.dumps(review,ensure_ascii=False))
