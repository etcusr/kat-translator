#!/usr/bin/env python3
import datetime,hashlib,json,pathlib
R=pathlib.Path('<REPO>')
B=R/'.build/translation-continuation-2026-12-01'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def pin(p):return {'path':str(p.resolve()),'bytes':p.stat().st_size,'sha256':sha(p)}
def write(p,d):
 p.parent.mkdir(parents=True,exist_ok=True)
 with p.open('x') as f:f.write(json.dumps(d,ensure_ascii=False,indent=2)+'\n')
 p.chmod(0o444)
 return pin(p)
peerpath=B/'e10-nativelong-bn-quality-r1/review.json'
assert sha(peerpath)=='fdd12c823c34cf44ae666efa818e01edb59d565be45af08f961d2aad3c435da9'
raw=B/'e10-nativelong-bn-gate-poste05-r2/results.jsonl'
assert sha(raw)=='cb7008df6dd88db42d6ad10a511782bc977e41f0707ca7ada067df95d2fd99ba'
peer=json.loads(peerpath.read_text());by={x['id']:x for x in peer['cases']}
notes={
'cooling':{'severity':'minor','note_ru':'Сохранены измерения, роли, порядок проверки и исключение доказанного перегрева. close it only temporarily передаёт временность, но опускает явную привязку закрытия к периоду измерения. Не объявляется существенной ошибкой.','quotes':['She asked the technician to close it only temporarily.']},
'logistics':{'severity':'pass','note_ru':'Сохранены количества480/960, два повреждённых ящика,40/3/37, разные накладные и счета, условие пятницы/понедельника и отсутствие автоматического штрафа. Допустимые casing/housing и cover/lid не считаются потерей идентичности.','quotes':[]},
'support_dialogue':{'severity':'disputed_major_or_minor','note_ru':'Root первоначально оценил keep-until → save-before как существенное изменение инструкции хранения уже созданной копии. Независимый разбор оценил консервативно minor, поскольку контекст сохранения копии частично остаётся. Обе оценки сохранены; в согласованный major-count этот спор не включён. Остальные роли/путь/разрешения/восстановление24 из25 проектов сохранены.','quotes':['Save the backup before completing the verification.']},
'e10-new-ru-commissioning':{'severity':'minor','note_ru':'Параметры, пробел в логах, исходный выброс31.2, границы проверок/подписания и состояние насоса сохранены. Последовательная П-1/П-2 → P-1/P-2 отмечена как вопрос буквальной прослеживаемости, не как новая противоречивая идентичность.','quotes':[]},
'e10-new-en-archive':{'severity':'major','note_ru':'Подтверждаются ошибки physical mounts→фотомонтажи, location check→проверка места проведения и collection move/material→операция по сбору/материалы для сбора. Root дополнительно считает boxes→хранилища изменением объекта; отдельного нового document-count это не создаёт. Пропущена явная фраза о десяти коробках второго рейса, но числа12/22/2 позволяют восстановить количество: minor coverage, не потеря итогового числа. Mixed trolley/грамматика/математическое прочтение wheel problem отмечены отдельно.','quotes':['Перемещение касается хранилищ','оригинальных фотомонтажей','проверка места проведения','все материалы для сбора','операцию по сбору']},
'e10-new-ru-ocr-courier':{'severity':'major','note_ru':'Один исходный идентификатор С-218 передан C-218 в заголовке и S-218 в основном тексте. Это несогласованность внутри документа, а не штраф за единую транслитерацию. Количества36/20/16/8/6/1/5/35, времена09:20/11/12:35, роли подписей, ещё не доставленная замена и18мая сохранены. completed replacement вместо expected part arrival — дополнительная неоднозначность, не автоматический major.','quotes':['Supply C-218','Number S-218 refers to the entire delivery; number S-218/2 applies only to the second vehicle.']},
'e10-new-en-ocr-exhibit':{'severity':'minor','note_ru':'Идентичность оригинала/реплики, роли музеев/перевозчика, дата прибытия/открытия, различие фотографии ящика и повреждения прибора, очистка только реплики и условия возврата сохранены. Музей-кредитор/заимствование и грамматика неудачны, но не подтверждают смену собственности.','quotes':[]}
}
assert set(notes)==set(by)
for key,n in notes.items():
 c=by[key];out=c['complete_joined_output']
 assert hashlib.sha256(out.encode()).hexdigest()==c['output_sha256']
 assert c['repetitions_byte_equal'] is True
 for quote in n['quotes']:assert quote in out,(key,quote)
 n.update(case_id=key,cohort=c['cohort'],output_sha256=c['output_sha256'],run_refs=c['run_refs'])
root={
 'schema':'kat.nativelong.root-baseline-notes.v1','status':'FROZEN_REVIEW_NOTES',
 'created':datetime.datetime.now().astimezone().isoformat(),'host_id':'m1-max',
 'method':{'full_read':'Root read all seven full source documents and all seven unique joined outputs before receiving detailed independent findings; all repeats byte-equal.',
 'freeze_timing':'This written note is frozen after independent review became available; it is not claimed to be an independently frozen blind review.',
 'coverage':'Case-level second reading with quoted observations. Does not claim another independent 52-criterion audit.',
 'reviewer_kind':'model-assisted; not human expert assessment',
 'prior_context':'Known three documents and earlier Bn results were familiar; reviewer saw generic agent notice that terminology/ID/context defects existed before full root read.'},
 'evidence':{'raw':pin(raw),'independent_criterion_review':pin(peerpath)},
 'cases':list(notes.values()),
 'agreement':{'confirmed_major_documents':['e10-new-en-archive','e10-new-ru-ocr-courier'],
 'independent_major_criteria':4,'root_additional_disputed_major_document':'support_dialogue',
 'style_and_source_ambiguity_separate':True},
 'launch_condition':'Document need plus official supported RUEN routes; major defects are observations, not a mandatory launch gate.',
 'limits':['No NativeLong candidate inference exists at this review.','No claim that whole-document context fixes observed errors.','Text/OCR replay is not actual Vision.','No comparative speed or whole-app memory conclusion.']
}
rootpin=write(B/'e10-nativelong-root-quality-r1/review.json',root)
a=json.loads((B/'e10-nativelong-plan-aligned-r1/admission-template.json').read_text())
for k in ['eligibility','bn_plan','candidate_plan']:
 p=pathlib.Path(a[k]['path']);assert pin(p)==a[k]
a.update(status='FROZEN_ROOT_ADMISSION_AFTER_ACTUAL_BN_REVIEW',decision='run_limited_screen',allow_weights=True,allow_inference=True,
 created=datetime.datetime.now().astimezone().isoformat(),host_id='m1-max',
 bn_results=pin(raw),quality_review=pin(peerpath),root_review=rootpin,
 remaining_material_defects=peer['remaining_material_defects'])
a['scope']={'profile':'Official Q4_K_M NativeLong9B; existing d812 research bridge; ctx8192/prompt4096/output4096; MTP0 greedy; official templates and stop IDs.',
 'sequence':'Pinned download, existing bridge build, mandatory smoke, then exact seven-document two-repeat screen.',
 'allow_product_integration':False,'allow_catalog_or_auto_change':False,'allow_shipping_or_store':False,
 'prerequisite':'Successful exact-library smoke is mandatory before document screen.',
 'causal_limit':'Bn MLX/MTP2/chunks versus candidate llama/MTP0/whole input compares complete configurations, not an isolated context-length effect.'}
a['instructions']='Actual admission, not a template. Original pending template and prior gate versions remain unchanged.'
ap=write(B/'e10-nativelong-plan-aligned-r1/admission-r1.json',a)
print(json.dumps({'root_review':rootpin,'admission':ap,'confirmed_major_criteria':len(peer['remaining_material_defects'])},ensure_ascii=False))
