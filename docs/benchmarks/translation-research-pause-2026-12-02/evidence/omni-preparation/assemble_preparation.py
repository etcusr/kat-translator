#!/usr/bin/env python3
import hashlib,json,pathlib,subprocess
B=pathlib.Path(__file__).resolve().parent
R=B.parents[1]
def sha(p):return hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest()
def load(p):return json.loads(pathlib.Path(p).read_text())
def save(name,value):(B/name).write_text(json.dumps(value,ensure_ascii=False,indent=2)+'\n')
api=load(B/'official-2b-api.json');revision=api['sha'];files=[]
expected={row['path']:row['sha256'] for row in load(B/'official-2b/weights-manifest.json')['files']}
for row in api['siblings']:
    rel=row['rfilename']
    if rel in ('.gitattributes','modules/visual297.safetensors'):continue
    existing=B/'official-2b'/rel
    digest=row.get('lfs',{}).get('sha256') or expected.get(rel) or sha(existing)
    files.append({'path':rel,'bytes':row['size'],'sha256':digest,'git_blob':row.get('blobId'),
        'url':f'https://huggingface.co/IndexTeam/Index-Translate-omni-2B/resolve/{revision}/{rel}'})
save('audio-download-manifest.json',{'schema':'kat.omni.audio-download.v1','host_id':'m1-max','repo_id':'IndexTeam/Index-Translate-omni-2B','revision':revision,
    'scope':'exact official audio-only package; original metadata retained; visual weights omitted','files':files})
profile={'schema':'kat.omni.audio-profile.v1','repo_revision':revision,'load_visual':False,'load_zh_asr':False,'device_map':{'':'mps'},
    'language_dtype':'bfloat16 fixed by loader','audio_dtype':'preserved checkpoint tensor dtype; inspect actual at smoke',
    'inference_autocast':'none','mps_fallback':False,'task_prompts':{
'en_asr':'Transcribe the following audio in English: <audio>','zh_asr':'请将这段音频转写为中文：<audio>',
'en_to_zh':'请将这段英语音频翻译成中文：<audio>','zh_to_en':'Translate the following Chinese audio into English: <audio>'},
    'native_chat_template':'<|im_start|>user\n{expanded_audio_user}<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n',
    'audio_pad_id':248076,'EOS':[248044,248046],'max_new_tokens':256,'do_sample':False,'temperature':None,
    'audio_input_hz':16000,'features':{'mel_bins':128,'hop_length':160,'n_fft':400,'decode':'librosa CPU','feature_extractor':'WhisperFeatureExtractor; no Whisper weights'},
    'source_pins':{p['path']:p['sha256'] for p in files if any(s in p['path'] for s in ['loader.py','audio_generation.py','audio_encoding_2b35b.py','audio_frontends.py','runtime-config.json','tokenizer_config.json','language/config.json','language/generation_config.json'])}}
save('audio-profile.json',profile)
package=load(B/'environment-plan.json')
save('dependency-license-metadata.json',{'schema':'kat.omni.dependency-license-metadata.v1','scope':'All 58 selected distributions, exact versions and available metadata. Bundled wheel notices must be retained after explicit installation; this is not a claim of model-weight license closure.',
    'packages':[{k:v for k,v in row.items() if k not in ('requires','top_level')} for row in package['packages']]})
g={'schema':'kat.omni.admission.v1','host_id':'m1-max','scenario_eligible':True,'allow_environment_setup':False,'allow_compatibility_smoke':False,'compute_reserved':False,
    'license_resolved':False,'allow_weight_download':False,'allow_inference':False,'decision_reason':'Prepared only; root evaluates E10 conditions after E09',
    'license_evidence':[],'limitations':['Official HF card has no license field or LICENSE; official ModelScope License/LicenseLink/LicenseName empty.',
    'Root Index README explicitly lists Omni then links Apache-2.0 for the project; assess scope for exact language/audio/connector package.',
    'Original Index2 card Apache-2.0; its model file has different SHA/size, so exact file identity is not established.',
    'Qwen3.5/Qwen3-Omni licensing describes those upstream artifacts; frontend architecture alone does not establish exact Omni audio weight lineage.']}
save('admission-template.json',g)
models=load(R/'assets/catalogs/models.json')['models']
baseline=[]
for symbol,name in [('turbo','whisper-large-v3-turbo-f16.bin'),('lessacVoice','vits-piper-en_US-lessac-medium.tar.bz2'),('chineseVoice','vits-piper-zh_CN-huayan-medium.tar.bz2')]:
    row=next(x for x in models if x['symbol']==symbol);path=R/'model-store/downloads'/name
    baseline.append({'id':row['id'],'path':str(path),'actual_bytes':path.stat().st_size,'expected_bytes':row['byteCount'],'expected_sha256':row['sha256'],'source_url':row['remoteURL'],'fresh_sha_verified':False})
voice_entries=[v for v in load(R/'assets/catalogs/voice-manifests.json') if v['id'] in ['vits-piper-en_US-lessac-medium','vits-piper-zh_CN-huayan-medium']]
save('baseline-voice-manifests.json',voice_entries)
pins=['shared/apple/ASR/WhisperBackend.swift','shared/apple/ASR/OmnilingualBackend.swift','shared/apple/ASR/CoreMLRecognitionBackend.swift','shared/apple/Translation/RoutedTranslationBackend.swift','shared/apple/Speech/SherpaSpeechBackend.swift',
    'shared/packages/OfflineCore/Sources/OfflineCore/AudioFileImport.swift','shared/packages/OfflineCore/Sources/OfflineCore/LanguageSelection.swift','assets/catalogs/models.json','assets/catalogs/voice-manifests.json',
    'tests/benchmarks/AudioImportIntegrationTests.swift','apps/macos/tests/runtime/StreamedSpeechIntegrationTests.swift']
bn=load(R/'.build/translation-continuation-2026-12-01/e10-nativelong-bn-gate-prepared/plan.json')
save('baseline-inputs.json',{'schema':'kat.omni.baseline-inputs.v1','weights':baseline,'index_bn':{k:bn[k] for k in ['runtime','worker','model','bn_manifest','accepted_description']},
    'source_pins':{str(R/p):sha(R/p) for p in pins},'tts':'same Huayan for Chinese and Lessac for English in both arms',
    'runtime':'real RoutedASRBackend -> real RoutedTranslationBackend Index9B MLX0.32.5 MTP2 -> real SherpaSpeechBackend',
    'timing_scope':'closed file utterance, synthesize all speech after complete translation; excludes speaker playback and live mic/endpointing',
    'app_source_prepared_only':'scripts/research/mac-index-runtime/omni_AppBaseline.swift; not compiled or registered in project',
    'required_before_run':['fresh SHA verification; safe clone/extract public fixtures into owned test host','same packaged Bn runtime/worker receipt','isolated host compile using existing settings in coordinated window','no user ModelStore/history/defaults modifications']})
print(json.dumps({'selected_files':len(files),'download_bytes':sum(r['bytes'] for r in files),'weights_bytes':sum(r['bytes'] for r in files if r['path'].endswith('.safetensors')),'metadata_dependencies':len(package['packages']),'baseline_cache_files':len(baseline)},indent=2))
