#!/usr/bin/env python3
"""Metadata-only preparation; no wheel download, install, import of ML, or build."""
import concurrent.futures, csv, email, hashlib, json, pathlib, sys, urllib.request
ROOT=pathlib.Path(__file__).resolve().parents[2]
BASE=pathlib.Path(__file__).resolve().parent
OPUS=ROOT/'Dependencies/build/opus-gpu/OpusPython'
INDEX=ROOT/'Dependencies/build/index-mlx/IndexPython'
PYHOME=ROOT/'Dependencies/build/macos15/StandalonePython/python'
sys.path.insert(0,str(OPUS))
from packaging.requirements import Requirement
from packaging.utils import canonicalize_name, parse_wheel_filename
from packaging.tags import cpython_tags, compatible_tags, mac_platforms
from packaging.version import Version
from packaging.specifiers import SpecifierSet
pins={
'transformers':'5.6.0','safetensors':'0.7.0','accelerate':'1.16.0','librosa':'0.11.0','pillow':'13.0.0',
'numpy':'2.2.6','scipy':'1.15.3','numba':'0.61.2','llvmlite':'0.44.0','scikit-learn':'1.7.2',
'soundfile':'0.13.1','soxr':'0.5.0.post1','decorator':'5.2.1','audioread':'3.0.1','pooch':'1.8.2',
'lazy-loader':'0.4','msgpack':'1.1.1','cffi':'1.17.1','pycparser':'2.23','threadpoolctl':'3.6.0','platformdirs':'4.4.0','setuptools':'80.9.0'
}
reuse_opus=['cloudpickle','torch','filelock','typing-extensions','sympy','networkx','jinja2','fsspec','packaging','pyyaml','regex','tokenizers','tqdm','joblib','requests','certifi','charset-normalizer','idna','urllib3','mpmath','markupsafe']
reuse_index=['huggingface-hub','hf-xet','httpx','httpcore','h11','anyio','typer','click','rich','pygments','markdown-it-py','mdurl','shellingham','annotated-doc','psutil']
meta=BASE/'package-metadata';meta.mkdir(exist_ok=True)
platforms=list(mac_platforms(version=(27,2),arch='arm64'))
tags=list(cpython_tags((3,11),platforms=platforms))+list(compatible_tags((3,11),interpreter='cp311',platforms=platforms))
rank={t:i for i,t in reversed(list(enumerate(tags)))}
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def get(item):
 name,version=item;url=f'https://pypi.org/pypi/{name}/{version}/json'
 f=meta/(name+'-'+version+'.json')
 data=f.read_bytes() if f.exists() else urllib.request.urlopen(urllib.request.Request(url,headers={'User-Agent':'Kat-Omni-env-metadata'}),timeout=30).read()
 if not f.exists():f.write_bytes(data)
 d=json.loads(data);info=d['info']
 if not SpecifierSet(info.get('requires_python') or '').contains('3.11.14'):raise RuntimeError('Python constraint '+name)
 choices=[]
 for w in d['urls']:
  if not w['filename'].endswith('.whl') or w.get('yanked'):continue
  _,_,_,wtags=parse_wheel_filename(w['filename']);matches=wtags&rank.keys()
  if matches:choices.append((min(rank[t] for t in matches),w))
 if not choices:raise RuntimeError('No CPython311 M1 wheel '+name)
 w=min(choices,key=lambda x:x[0])[1]
 return {'name':name,'version':version,'source':'wheel','url':w['url'],'filename':w['filename'],'sha256':w['digests']['sha256'],'bytes':w['size'],'requires':info.get('requires_dist') or [],'license_expression':info.get('license_expression'),'license_metadata':info.get('license'),'license_classifiers':[s for s in info.get('classifiers',[]) if s.startswith('License')],'metadata_path':str(f),'metadata_sha256':sha(f),'metadata_url':url}
rows=list(concurrent.futures.ThreadPoolExecutor(max_workers=4).map(get,pins.items()))
for base,names in [(OPUS,reuse_opus),(INDEX,reuse_index)]:
 for name in names:
  matches=[]
  for f in base.glob('*.dist-info/METADATA'):
   m=email.message_from_string(f.read_text())
   if canonicalize_name(m.get('Name',''))==name:matches.append((f,m))
  if len(matches)!=1:raise RuntimeError('Ambiguous/missing '+name)
  f,m=matches[0];record=f.parent/'RECORD'
  tops=sorted({r[0].split('/')[0] for r in csv.reader(record.open()) if r and not r[0].startswith(('../','/')) and (base/r[0].split('/')[0]).exists()})
  rows.append({'name':name,'version':m['Version'],'source':'existing_readonly','root':str(base),'dist_info':str(f.parent),'metadata_sha256':sha(f),'record_sha256':sha(record),'top_level':tops,'requires':m.get_all('Requires-Dist',[]),'license_expression':m.get('License-Expression'),'license_metadata':m.get('License')})
byname={canonicalize_name(r['name']):r for r in rows}
marker_env={'implementation_name':'cpython','implementation_version':'3.11.14','os_name':'posix','platform_machine':'arm64','platform_release':'26.2.0','platform_system':'Darwin','platform_version':'26B131','python_full_version':'3.11.14','platform_python_implementation':'CPython','python_version':'3.11','sys_platform':'darwin','extra':''}
errors=[];checked=[]
for row in rows:
 for expr in row['requires']:
  req=Requirement(expr)
  if req.marker and not req.marker.evaluate(marker_env):continue
  dep=byname.get(canonicalize_name(req.name))
  if dep is None:errors.append({'package':row['name'],'requirement':expr,'issue':'missing'})
  elif dep['version'] not in req.specifier:errors.append({'package':row['name'],'requirement':expr,'found':dep['version']})
  else:checked.append([row['name'],expr,dep['version']])
out={'schema':'kat.omni.environment-plan.v1','host_id':'m1-max','python_home':str(PYHOME),'python_executable':str(PYHOME/'bin/python3.11'),'python_sha256':sha(PYHOME/'bin/python3.11'),'target_python':'3.11','platform':'macos-arm64','torch_runtime_deviation':'existing Mac torch 2.14.1; publisher torch 2.11.0+cu129; untested portability configuration','packages':rows,'dependency_closure_errors':errors,'dependency_checks':checked,'not_executed':['wheel download','pip install','torch import','MPS operation','model inference'],'forbidden_packages':['flash-attn','flash-linear-attention','fla','causal-conv1d','mamba-ssm','triton','torchvision','torchaudio']}
(BASE/'environment-plan.json').write_text(json.dumps(out,ensure_ascii=False,indent=2)+'\n')
print(json.dumps({'packages':len(rows),'new_wheels':len(pins),'checks':len(checked),'errors':errors,'download_bytes':sum(r.get('bytes',0) for r in rows)},indent=2))
if errors:raise SystemExit(2)
