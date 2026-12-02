from pathlib import Path
import subprocess,os,json,time,hashlib
root=Path('<REPO>')
host=Path('<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3/e05-e06-20261201-r1')
r=json.loads((host/'preparation.json').read_text())
out=root/'.build/translation-continuation-2026-12-01/e06-app-build-r1';out.mkdir()
state={'status':'running','started':time.time(),'preparation':str(host/'preparation.json'),'argv':r['build_argv'],'environment':r['command_environment']}
def save(): (out/'state.json').write_text(json.dumps(state,indent=2)+'\n')
save()
with (out/'build.log').open('x') as log:
 p=subprocess.Popen(r['build_argv'],cwd=root,env=dict(os.environ,**r['command_environment']),stdout=log,stderr=subprocess.STDOUT)
 state['pid']=p.pid;save();code=p.wait()
state.update(exit_code=code,finished=time.time(),status='completed' if code==0 else 'failed')
state['settings_preserved']={n:hashlib.sha256((Path(r['source_root'])/n).read_bytes()).hexdigest()==v['sha256'] for n,v in r['settings'].items()}
save()
print(json.dumps({k:v for k,v in state.items() if k not in ('argv','environment')}),flush=True)
raise SystemExit(code)
