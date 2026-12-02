#!/usr/bin/env python3
"""Exact official Omni 2B audio-only download; plan unless explicitly admitted."""
import argparse, hashlib, json, pathlib, platform, urllib.request
def sha(p):
    h=hashlib.sha256()
    with pathlib.Path(p).open('rb') as f:
        while b:=f.read(8*1024*1024):h.update(b)
    return h.hexdigest()
def read(p):return json.loads(pathlib.Path(p).read_text())
def valid(p,r):
    return p.is_file() and p.stat().st_size==r['bytes'] and sha(p)==r['sha256']
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--manifest',type=pathlib.Path,required=True);p.add_argument('--out',type=pathlib.Path,required=True)
    p.add_argument('--admission',type=pathlib.Path);p.add_argument('--compatibility',type=pathlib.Path)
    p.add_argument('--execute',action='store_true')
    a=p.parse_args();m=read(a.manifest)
    if m['schema']!='kat.omni.audio-download.v1' or m['revision']!='00303f1ec75bc736f81e3be0561e151ff0c4ec72':raise SystemExit('Wrong manifest')
    if any('visual297' in r['path'] for r in m['files']):raise SystemExit('Audio-only manifest must exclude visual weights')
    print(json.dumps({'repo':m['repo_id'],'revision':m['revision'],'files':len(m['files']),'bytes':sum(r['bytes'] for r in m['files']),'executing':a.execute},indent=2))
    if not a.execute:return
    g=read(a.admission) if a.admission else {};c=read(a.compatibility) if a.compatibility else {}
    if g.get('host_id')!='m1-max' or g.get('license_resolved') is not True or g.get('allow_weight_download') is not True or not g.get('license_evidence'):
        raise SystemExit('Omni license gate remains unresolved; preserve exact grant/evidence before downloading weights')
    if c.get('mode')!='ops-only' or c.get('status')!='pass' or c.get('host_id')!='m1-max':
        raise SystemExit('Need successful isolated M1 compatibility receipt first')
    if platform.system()!='Darwin' or platform.machine()!='arm64':raise SystemExit('M1 Mac only')
    out=a.out.resolve();repo=pathlib.Path(__file__).resolve().parents[3]
    if not out.is_relative_to(repo/'.build'):raise SystemExit('Use owned research .build directory')
    out.mkdir(parents=True,exist_ok=True)
    old=out/'download-input.json'
    if old.exists() and read(old)!=m:raise SystemExit('Output belongs to a different input')
    if not old.exists():
        if any(out.iterdir()):raise SystemExit('Refuse to mix pre-existing files')
        old.write_text(json.dumps(m,indent=2)+'\n')
    completed=[]
    for r in m['files']:
        rel=pathlib.PurePosixPath(r['path'])
        if rel.is_absolute() or '..' in rel.parts:raise SystemExit('Unsafe relative path')
        target=out/pathlib.Path(*rel.parts);target.parent.mkdir(parents=True,exist_ok=True)
        if target.exists():
            if not valid(target,r):raise SystemExit('Existing file does not match; preserve it: '+r['path'])
            completed.append(r['path']);continue
        part=target.with_name(target.name+'.partial')
        if part.exists():raise SystemExit('Partial preserved; select new output or inspect/remove only this owned partial')
        req=urllib.request.Request(r['url'],headers={'User-Agent':'Kat-Omni-explicit-audio-only'})
        with urllib.request.urlopen(req,timeout=60) as response,part.open('xb') as f:
            while block:=response.read(8*1024*1024):f.write(block)
        if not valid(part,r):raise SystemExit('Downloaded hash/size mismatch; partial preserved')
        part.rename(target);completed.append(r['path'])
        (out/'download-progress.json').write_text(json.dumps({'revision':m['revision'],'completed':completed},indent=2)+'\n')
    (out/'download-receipt.json').write_text(json.dumps({'schema':'kat.omni.download-complete.v1','host_id':'m1-max','manifest_sha256':sha(a.manifest),'admission_sha256':sha(a.admission),'compatibility_sha256':sha(a.compatibility),'completed':completed,'status':'pass'},indent=2)+'\n')
if __name__=='__main__':main()
