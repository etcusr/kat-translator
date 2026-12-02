#!/usr/bin/env python3
"""Prepare/explicitly install an isolated Omni environment; never change product sites."""
import argparse, csv, hashlib, json, os, pathlib, platform, subprocess, sys
def sha(p):
    h=hashlib.sha256()
    with pathlib.Path(p).open('rb') as f:
        while b:=f.read(8*1024*1024): h.update(b)
    return h.hexdigest()
def load(p): return json.loads(pathlib.Path(p).read_text())
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--plan',type=pathlib.Path,required=True)
    p.add_argument('--out',type=pathlib.Path,required=True)
    p.add_argument('--admission',type=pathlib.Path)
    p.add_argument('--execute',action='store_true',help='Install only after root admits an idle M1 window')
    a=p.parse_args(); plan=load(a.plan)
    if plan['schema']!='kat.omni.environment-plan.v1' or plan['host_id']!='m1-max': raise SystemExit('Wrong plan/host')
    if plan['dependency_closure_errors']: raise SystemExit('Dependency closure incomplete')
    rows=plan['packages']; out=a.out.resolve()
    repo=pathlib.Path(__file__).resolve().parents[3]
    if not out.is_relative_to(repo/'.build') or out==repo/'.build': raise SystemExit('Use a new owned directory under project .build')
    print(json.dumps({'operation':'isolated environment plan','out':str(out),'torch':'existing 2.14.1 read-only','new_wheels':sum(r['source']=='wheel' for r in rows),'new_wheel_bytes':sum(r.get('bytes',0) for r in rows),'executing':a.execute},indent=2))
    if not a.execute:return
    gate=load(a.admission) if a.admission else {}
    if gate.get('host_id')!='m1-max' or gate.get('allow_environment_setup') is not True or not gate.get('decision_reason'):
        raise SystemExit('Record root environment_setup decision and reason in admission JSON')
    if platform.system()!='Darwin' or platform.machine()!='arm64':raise SystemExit('M1 Mac only')
    if out.exists():raise SystemExit('Output exists; preserve it and select a fresh directory')
    if sha(plan['python_executable'])!=plan['python_sha256']:raise SystemExit('Python binary changed')
    for r in rows:
        if r['source']=='existing_readonly':
            d=pathlib.Path(r['dist_info'])
            if sha(d/'METADATA')!=r['metadata_sha256'] or sha(d/'RECORD')!=r['record_sha256']:
                raise SystemExit('Existing package changed: '+r['name'])
        elif sha(r['metadata_path'])!=r['metadata_sha256']:raise SystemExit('Wheel metadata changed: '+r['name'])
    out.mkdir(); site=out/'site';site.mkdir(); (out/'cache').mkdir()
    # Read-only package references only. The product site itself never goes on sys.path.
    links={}
    for r in rows:
        if r['source']!='existing_readonly':continue
        for top in r['top_level']:
            src=pathlib.Path(r['root'])/top
            if top in links and links[top]!=str(src):raise SystemExit('Top-level collision '+top)
            dst=site/top
            if not dst.exists():dst.symlink_to(src,target_is_directory=src.is_dir())
            links[top]=str(src)
    req=out/'wheels.txt'
    req.write_text('\n'.join(r['url']+' --hash=sha256:'+r['sha256'] for r in rows if r['source']=='wheel')+'\n')
    env={k:v for k,v in os.environ.items() if not k.startswith(('PYTHON','PIP_'))}
    env.update(PYTHONHOME=plan['python_home'],PYTHONNOUSERSITE='1',PYTHONDONTWRITEBYTECODE='1',
        PIP_CONFIG_FILE=os.devnull,PIP_DISABLE_PIP_VERSION_CHECK='1',PIP_CACHE_DIR=str(out/'cache/pip'),
        TMPDIR=str(out/'cache'))
    argv=[plan['python_executable'],'-m','pip','install','--no-deps','--no-compile','--require-hashes',
          '--only-binary=:all:','--target',str(site),'-r',str(req)]
    with (out/'install.log').open('w') as log:
        proc=subprocess.run(argv,env=env,stdout=log,stderr=subprocess.STDOUT)
    receipt={'schema':'kat.omni.environment-install.v1','host_id':'m1-max','plan':str(a.plan.resolve()),
        'plan_sha256':sha(a.plan),'site':str(site),'python_home':plan['python_home'],
        'python_executable':plan['python_executable'],'python_sha256':plan['python_sha256'],
        'links':links,'argv':argv,'exit_code':proc.returncode,'installed':proc.returncode==0,
        'mps_compatibility':'not tested','publisher_environment':False}
    (out/'environment-install.json').write_text(json.dumps(receipt,indent=2)+'\n')
    if proc.returncode:raise SystemExit(proc.returncode)
    # No import of Torch/Transformers and no compatibility/inference implied here.
    print(json.dumps({'installed':True,'receipt':str(out/'environment-install.json'),
        'next':'Run omni_audio_smoke.py --ops-only in the separately reserved compute window'},indent=2))
if __name__=='__main__':main()
