#!/usr/bin/env python3
"""Future isolated M1 Omni audio compatibility smoke. Dry plan unless --execute."""
import argparse, hashlib, importlib.metadata as md, json, os, pathlib, platform, resource, sys, time, traceback
PROMPTS={
'en_asr':'Transcribe the following audio in English: <audio>',
'zh_asr':'请将这段音频转写为中文：<audio>',
'en_to_zh':'请将这段英语音频翻译成中文：<audio>',
'zh_to_en':'Translate the following Chinese audio into English: <audio>'}
def sha(p):
    h=hashlib.sha256()
    with pathlib.Path(p).open('rb') as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def load(p):return json.loads(pathlib.Path(p).read_text())
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--environment',type=pathlib.Path,required=True)
    p.add_argument('--admission',type=pathlib.Path)
    p.add_argument('--out',type=pathlib.Path,required=True)
    p.add_argument('--ops-only',action='store_true')
    p.add_argument('--model',type=pathlib.Path)
    p.add_argument('--fixtures',type=pathlib.Path)
    p.add_argument('--repeats',type=int,default=2)
    p.add_argument('--all-cases',action='store_true',help='Use all frozen fixtures, not the first per source language')
    p.add_argument('--execute',action='store_true')
    a=p.parse_args()
    print(json.dumps({'mode':'ops-only' if a.ops_only else 'official-2b-audio-only','execute':a.execute,'repeats':a.repeats,'weights_loaded':False,'native_generation':{'sample':False,'max_new_tokens':256,'EOS':[248044,248046]}},indent=2))
    if not a.execute:return
    g=load(a.admission) if a.admission else {}
    if g.get('host_id')!='m1-max' or g.get('compute_reserved') is not True:raise SystemExit('Reserve an exclusive M1 window in coordination first')
    if g.get('allow_compatibility_smoke') is not True:raise SystemExit('Compatibility operation not admitted')
    if not a.ops_only and (g.get('license_resolved') is not True or g.get('allow_inference') is not True or not g.get('license_evidence')):
        raise SystemExit('License/inference gate not admitted')
    if platform.system()!='Darwin' or platform.machine()!='arm64':raise SystemExit('M1 Mac only')
    e=load(a.environment)
    if e.get('schema')!='kat.omni.environment-install.v1' or e.get('installed') is not True:raise SystemExit('Environment not installed')
    if sha(e['plan'])!=e['plan_sha256'] or sha(e['python_executable'])!=e['python_sha256']:raise SystemExit('Environment inputs changed')
    if pathlib.Path(sys.executable).resolve()!=pathlib.Path(e['python_executable']).resolve():raise SystemExit('Use the explicit standalone Python in environment-install.json')
    plan=load(e['plan']);site=pathlib.Path(e['site']).resolve()
    # Only the owned site plus the standalone standard library. No product site path.
    std=pathlib.Path(e['python_home']).resolve()/'lib'
    sys.path[:]=[str(site)]+[v for v in sys.path if v and pathlib.Path(v).resolve().is_relative_to(std) and 'site-packages' not in pathlib.Path(v).parts]
    out=a.out.resolve();repo=pathlib.Path(__file__).resolve().parents[3]
    if not out.is_relative_to(repo/'.build') or out.exists():raise SystemExit('Use a fresh output directory under project .build')
    out.mkdir(parents=True)
    sys.dont_write_bytecode=True
    os.environ.update(PYTHONDONTWRITEBYTECODE='1',HF_HUB_OFFLINE='1',TRANSFORMERS_OFFLINE='1',
        HF_HUB_DISABLE_TELEMETRY='1',HF_HOME=str(out/'cache/hf'),NUMBA_CACHE_DIR=str(out/'cache/numba'),
        TORCH_HOME=str(out/'cache/torch'),PYTORCH_ENABLE_MPS_FALLBACK='0')
    versions={r['name']:md.version(r['name']) for r in plan['packages']}
    for r in plan['packages']:
        if versions[r['name']]!=r['version']:raise SystemExit('Version mismatch '+r['name'])
        if r['source']=='existing_readonly':
            if sha(pathlib.Path(r['dist_info'])/'METADATA')!=r['metadata_sha256'] or sha(pathlib.Path(r['dist_info'])/'RECORD')!=r['record_sha256']:
                raise SystemExit('Shared package metadata changed '+r['name'])
    for name in plan['forbidden_packages']:
        try:md.version(name)
        except md.PackageNotFoundError:continue
        raise SystemExit('Unexpected optional CUDA/extra package '+name)
    report={'schema':'kat.omni.compatibility.v1','host_id':'m1-max','mode':'ops-only' if a.ops_only else 'audio-only',
        'environment_sha256':sha(a.environment),'admission_sha256':sha(a.admission),'versions':versions,
        'status':'running','publisher_environment':False,'live_microphone':False,'speaker_playback':False,
        'autocast':'none','mps_fallback':'disabled','cases':[]}
    def save(): (out/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    save()
    try:
        import torch
        import torch.nn.functional as F
        import transformers
        report.update(torch_file=str(pathlib.Path(torch.__file__).resolve()),transformers_file=str(pathlib.Path(transformers.__file__).resolve()),
            mps_built=torch.backends.mps.is_built(),mps_available=torch.backends.mps.is_available())
        if not report['mps_available']:raise RuntimeError('MPS unavailable')
        if not pathlib.Path(transformers.__file__).resolve().is_relative_to(site):raise RuntimeError('Transformers came from outside isolated site')
        torch.set_num_threads(4);torch.manual_seed(20261201)
        torch.mps.synchronize()
        if a.ops_only:
            from transformers.models.qwen3_5.modeling_qwen3_5 import (
                torch_chunk_gated_delta_rule,torch_recurrent_gated_delta_rule,is_fast_path_available)
            if is_fast_path_available:raise RuntimeError('Unexpected CUDA/FLA fast path')
            with torch.inference_mode():
                for dtype in (torch.float32,torch.bfloat16):
                    x=torch.randn(1,16,65,device='mps',dtype=dtype)
                    y=F.conv1d(x,torch.randn(16,1,4,device='mps',dtype=dtype),groups=16)
                    q=torch.randn(1,20,65,64,device='mps',dtype=dtype)
                    z=F.scaled_dot_product_attention(q,q,q,is_causal=False)
                    c=F.gelu(F.conv2d(torch.randn(1,1,128,100,device='mps',dtype=dtype),torch.randn(4,1,3,3,device='mps',dtype=dtype),stride=2,padding=1))
                    torch.mps.synchronize()
                    report['cases'].append({'operation':'conv1d+audio_conv2d+sdpa','dtype':str(dtype),'finite':bool(y.isfinite().all() and z.isfinite().all() and c.isfinite().all()),'device':str(z.device)})
                q=torch.randn(1,65,16,128,device='mps',dtype=torch.bfloat16)
                beta=torch.sigmoid(torch.randn(1,65,16,device='mps'))
                g=-torch.rand(1,65,16,device='mps')
                y,state=torch_chunk_gated_delta_rule(q,q,q,g,beta,output_final_state=True,use_qk_l2norm_in_kernel=True)
                z,_=torch_recurrent_gated_delta_rule(q[:,:1],q[:,:1],q[:,:1],g[:,:1],beta[:,:1],state,True,True)
                torch.mps.synchronize()
                report['cases'].append({'operation':'native-torch-GDN-prefill-and-recurrent','device':str(y.device),'dtype':str(y.dtype),'state_dtype':str(state.dtype),'finite':bool(y.isfinite().all() and z.isfinite().all())})
            if not all(r['finite'] for r in report['cases']):raise RuntimeError('Non-finite compatibility result')
            report['meaning']='Primitive compatibility only; complete audio encoder/model loading and quality remain untested'
        else:
            if not a.model or not a.fixtures:raise RuntimeError('Full smoke needs model and frozen audio fixtures')
            model_path=a.model.resolve();fixture=load(a.fixtures)
            if not (model_path/'download-receipt.json').is_file():raise RuntimeError('Need exact downloader receipt')
            inputs=load(model_path/'download-input.json')
            if inputs.get('revision')!='00303f1ec75bc736f81e3be0561e151ff0c4ec72':raise RuntimeError('Wrong model revision')
            for entry in inputs['files']:
                if not entry['path'].endswith('.safetensors') and sha(model_path/entry['path'])!=entry['sha256']:
                    raise RuntimeError('Pinned source/tokenizer changed: '+entry['path'])
            report['model_revision']=inputs['revision'];report['model_input_manifest_sha256']=sha(model_path/'download-input.json')
            if a.repeats<1:raise RuntimeError('Invalid repeats')
            rows=fixture['cases']
            if not a.all_cases:
                rows=[next(r for r in rows if r['source']==s) for s in ('en','zh')]
            for r in rows:
                wav=pathlib.Path(r['wav'])
                if not wav.is_absolute():wav=a.fixtures.parent/wav
                if sha(wav)!=r['wav_sha256']:raise RuntimeError('Fixture changed '+r['id'])
                r=dict(r);r['wav']=str(wav.resolve())
            sys.path.insert(0,str(model_path))
            from index_omni import IndexTranslateOmni
            start=time.perf_counter()
            model=IndexTranslateOmni.from_pretrained(str(model_path),device_map={'':'mps'},verify_files=True,load_visual=False,load_zh_asr=False)
            torch.mps.synchronize();report['load_and_verify_seconds']=time.perf_counter()-start
            if str(model.device)!='mps:0' and str(model.device)!='mps':raise RuntimeError('Language not on MPS')
            report['actual']={'language_dtype':str(next(model.causal.parameters()).dtype),
                'language_device':str(model.device),'language_attention':getattr(model.causal.config,'_attn_implementation',None),
                'audio_dtype':str(next(model.audio.audio_tower.parameters()).dtype),
                'audio_device':str(next(model.audio.audio_tower.parameters()).device),
                'audio_attention':getattr(model.audio.audio_tower.config,'_attn_implementation',None)}
            if [model.tokenizer.eos_token_id,model.tokenizer.convert_tokens_to_ids('<|im_end|>')]!=[248044,248046]:raise RuntimeError('Native EOS changed')
            if model.tokenizer.convert_tokens_to_ids('<|audio_pad|>')!=248076:raise RuntimeError('Audio pad token changed')
            report['generation_config']=model.causal.generation_config.to_dict()
            original_generate=model.causal.generate;original_encode=model.audio.encode_audio
            observations={}
            def observed_generate(*args,**kwargs):
                t=time.perf_counter();result=original_generate(*args,**kwargs);torch.mps.synchronize()
                ids=result[0].detach().cpu().tolist()
                observations['generation']={'seconds':time.perf_counter()-t,'token_ids':ids,'output_tokens':len(ids),
                    'stop':'eos' if ids and ids[-1] in (248044,248046) else ('limit' if len(ids)>=256 else 'other'),
                    'input_embedding_tokens':int(kwargs['inputs_embeds'].shape[1]),
                    'max_new_tokens':kwargs.get('max_new_tokens'),'do_sample':kwargs.get('do_sample'),
                    'temperature':kwargs.get('temperature'),'eos_token_id':kwargs.get('eos_token_id')}
                return result
            def observed_encode(*args,**kwargs):
                t=time.perf_counter();result=original_encode(*args,**kwargs);torch.mps.synchronize()
                observations['audio_encoding']={'seconds':time.perf_counter()-t,'segments':[{'shape':list(tensor.shape),'dtype':str(tensor.dtype),'device':str(tensor.device)} for tensor in result]}
                return result
            model.causal.generate=observed_generate;model.audio.encode_audio=observed_encode
            for repeat in range(a.repeats):
                for r in rows:
                    wav=pathlib.Path(r['wav'])
                    if not wav.is_absolute():wav=a.fixtures.parent/wav
                    for task in (('en_asr','en_to_zh') if r['source']=='en' else ('zh_asr','zh_to_en')):
                        observations.clear();torch.mps.synchronize();t=time.perf_counter()
                        text=model.audio_generate(PROMPTS[task],[str(wav)],task=task)
                        torch.mps.synchronize()
                        row={'fixture_id':r['id'],'fixture_origin':r['origin'],'source':r['source'],'task':task,'repeat':repeat,
                            'prompt':PROMPTS[task],'wav_sha256':r['wav_sha256'],'text':text,'seconds':time.perf_counter()-t,
                            **observations,'mps_allocated_bytes_after':torch.mps.current_allocated_memory(),
                            'mps_driver_bytes_after':torch.mps.driver_allocated_memory(),'process_maxrss_bytes':resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}
                        row['functional_flags']={'empty':not text.strip(),'generation_limit':row.get('generation',{}).get('stop')=='limit'}
                        report['cases'].append(row);save()
            report['meaning']='Native unchanged audio code in a Mac portability environment; functional screen, not app/streaming/live-mic acceptance'
            report['quality_review']='pending human semantic review; ASR CER/translation adequacy must not be inferred from mere completion'
            if any(any(r['functional_flags'].values()) for r in report['cases']):raise RuntimeError('Empty output or 256-token limit in smoke')
        report['status']='pass';save()
    except Exception as exc:
        report['status']='fail';report['error']=repr(exc);report['traceback']=traceback.format_exc();save();raise
if __name__=='__main__':main()
