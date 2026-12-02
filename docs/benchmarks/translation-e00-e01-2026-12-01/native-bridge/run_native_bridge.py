#!/usr/bin/env python3
"""Run the isolated production bridge smoke sequentially on its pinned M1 Max."""
from pathlib import Path
import hashlib,json,os,subprocess,sys,time,math

work=Path(__file__).resolve().parent
manifest=json.loads((work/'build-manifest.json').read_text())
root=Path(manifest['working_directory'])
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def reject_constant(value):
    raise ValueError('Non-finite JSON constant: '+value)
def finite_tree(value):
    if isinstance(value,float):
        assert math.isfinite(value), 'Non-finite float'
    elif isinstance(value,dict):
        for item in value.values(): finite_tree(item)
    elif isinstance(value,list):
        for item in value: finite_tree(item)
def write_state(state):
    temp=work/'state.tmp'
    temp.write_text(json.dumps(state,ensure_ascii=False,indent=2,allow_nan=False)+'\n')
    temp.replace(work/'state.json')
def protected_snapshot():
    return {name:sha(root/name) for name in manifest['source_and_binary_sha256']}

assert subprocess.check_output(['/usr/sbin/sysctl','-n','machdep.cpu.brand_string'],text=True).strip()=='Apple M1 Max'
assert int(subprocess.check_output(['/usr/sbin/sysctl','-n','hw.memsize'],text=True))==68719476736
assert protected_snapshot()==manifest['source_and_binary_sha256'], 'Build sources/binary changed'
assert not (work/'state.json').exists(), 'Refuse to overwrite previous execution'
state=dict(schema_version=1,status='running',started_unix=time.time(),pid=os.getpid(),
           hardware='Apple M1 Max',runs=[],full_app_ui_tested=False,swift_routing_tested=False,ipc_tested=False)
write_state(state)
env=os.environ.copy()
for key in ('PYTHONPATH','PYTHONHOME','DYLD_LIBRARY_PATH','DYLD_FALLBACK_LIBRARY_PATH',
            'DYLD_INSERT_LIBRARIES','DYLD_FRAMEWORK_PATH'):
    env.pop(key,None)
env.update(HF_HUB_OFFLINE='1',TRANSFORMERS_OFFLINE='1',HF_HUB_DISABLE_TELEMETRY='1',
           TOKENIZERS_PARALLELISM='false',PYTHONDONTWRITEBYTECODE='1')
try:
    for row in manifest['runs']:
        state['active_run']=row['label'];write_state(state)
        started=time.time()
        with open(row['stdout'],'x') as out,open(row['stderr'],'x') as err:
            process=subprocess.run(row['command'],cwd=work,env=env,stdin=subprocess.DEVNULL,
                                   stdout=out,stderr=err,timeout=180)
        record=dict(label=row['label'],returncode=process.returncode,wall_seconds=time.time()-started,
                    receipt=row['receipt'],stdout=row['stdout'],stderr=row['stderr'])
        state['runs'].append(record);write_state(state)
        assert process.returncode==0, 'Host failed: '+row['label']
        raw=Path(row['receipt']).read_bytes()
        receipt=json.loads(raw,parse_constant=reject_constant)
        finite_tree(receipt)
        assert receipt['status']=='passed'
        assert receipt['hardware']=='Apple M1 Max' and receipt['memory_bytes']==68719476736
        assert receipt['test_kind']=='headless_production_native_bridge'
        assert receipt['full_app_ui_tested'] is False and receipt['swift_routing_tested'] is False and receipt['ipc_tested'] is False
        assert receipt['runtime']['mlx_version']==row['version']
        assert receipt['runtime']['worker_file']==manifest['shipping_worker']
        assert sha(Path(receipt['runtime']['worker_file']))==manifest['source_and_binary_sha256'][str(Path(manifest['shipping_worker']).relative_to(root))]
        assert all(receipt[k] is True for k in ['loaded','glossary_clear_ok','count_bounds_ok','no_late_callbacks','runtime_metadata_ok','runtime_images_ok'])
        expected=['pre_cancel','input_limit','output_limit','ru_en_stream','first_partial_cancel',
                  'reuse_after_partial_cancel','en_ru_stream','ru_en_after_direction_switch',
                  'external_thread_cancel','reuse_after_thread_cancel']
        assert [c['name'] for c in receipt['cases']]==expected
        for case in receipt['cases']:
            assert case['passed'] is True and case['code']==case['expected_code']
            assert case['late_callback_count']==0
            if case['code']==0:
                assert case['output'] and 0<=case['first_token_seconds']<=case['seconds']
                assert case['partial_count']>0 and 0<=case['first_partial_seconds']<case['seconds']
        assert protected_snapshot()==manifest['source_and_binary_sha256'], 'Protected file changed'
        record.update(validated=True,receipt_sha256=hashlib.sha256(raw).hexdigest(),
                      stdout_sha256=sha(Path(row['stdout'])),stderr_sha256=sha(Path(row['stderr'])))
        write_state(state)
    state['status']='completed'
    state['protected_files_unchanged']=True
    state['completed_unix']=time.time()
    state.pop('active_run',None)
except Exception as exc:
    state['status']='failed';state['error']=str(exc);state['completed_unix']=time.time()
    write_state(state)
    raise
write_state(state)
print(json.dumps(state,ensure_ascii=False,indent=2,allow_nan=False),flush=True)
