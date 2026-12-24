#!/usr/bin/env python3
"""Pinned local-only FluidAudio SDK with TTS, no bundled NeMo binary."""
from pathlib import Path
import hashlib
import json
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
PATCH = ROOT / 'Dependencies/patches/fluid-0188'
REPO = ROOT / 'Dependencies/vendor/fluid-0.18.8/FluidAudio'
REMOTE = 'https://github.com/FluidInference/FluidAudio.git'

def digest(data):
    return hashlib.sha256(data).hexdigest()

def prepare(repo=REPO):
    lock = json.loads((PATCH/'lock.json').read_text())
    patch = PATCH/'kat.patch'
    if digest(patch.read_bytes()) != lock['patch_sha256']:
        raise ValueError('FluidAudio patch checksum mismatch')
    repo = Path(repo)
    if not repo.exists():
        repo.parent.mkdir(parents=True, exist_ok=True)
        # A failed download never leaves a half-initialized dependency path.
        with tempfile.TemporaryDirectory(prefix='.fluid-fetch-', dir=repo.parent) as tmp:
            stage = Path(tmp)/'FluidAudio'
            subprocess.run(['git','init','-q',str(stage)],check=True)
            subprocess.run(['git','-C',str(stage),'-c','credential.helper=','fetch','--depth','1',REMOTE,'refs/tags/'+lock['version']],env=os.environ|{'GIT_TERMINAL_PROMPT':'0'},check=True)
            fetched = subprocess.check_output(['git','-C',str(stage),'rev-parse','FETCH_HEAD'],text=True).strip()
            if fetched != lock['base']:
                raise ValueError('FluidAudio tag revision mismatch')
            subprocess.run(['git','-C',str(stage),'checkout','--detach',fetched],check=True)
            if repo.exists(): raise ValueError('FluidAudio dependency appeared concurrently')
            stage.rename(repo)
    actual = subprocess.check_output(['git','-C',str(repo),'rev-parse','HEAD'],text=True).strip()
    if actual != lock['base']:
        raise ValueError('FluidAudio base revision mismatch')
    changed = set(subprocess.check_output(['git','-C',str(repo),'diff','--name-only','HEAD'],text=True).splitlines())
    unexpected = subprocess.check_output(['git','-C',str(repo),'ls-files','--others','--exclude-standard'],text=True).strip()
    expected = {item['path'] for item in lock['files']}
    added = {item['path'] for item in lock['files'] if item['original_sha256'] is None}
    if changed - expected or set(unexpected.splitlines()) - added:
        raise ValueError('Unexpected FluidAudio local modifications')
    states = []
    for item in lock['files']:
        rel=Path(item['path'])
        if rel.is_absolute() or '..' in rel.parts:
            raise ValueError('Unsafe FluidAudio patch path')
        p=repo/rel
        if p.is_symlink() or any(parent.is_symlink() for parent in p.parents if parent!=repo.parent):
            raise ValueError('Unexpected FluidAudio source symlink')
        value=digest(p.read_bytes()) if p.is_file() else None
        if value == item['original_sha256']: states.append('original')
        elif value == item['sha256']: states.append('patched')
        else: raise ValueError('Unexpected FluidAudio source: '+str(rel))
    if all(s=='original' for s in states):
        for args in (['--check'],[]):
            subprocess.run(['git','-C',str(repo),'apply',*args,str(patch)],check=True)
    elif not all(s=='patched' for s in states):
        raise ValueError('Partial FluidAudio patch')
    for item in lock['files']:
        if digest((repo/item['path']).read_bytes()) != item['sha256']:
            raise ValueError('FluidAudio post-patch checksum mismatch')
    print('FluidAudio '+lock['version']+' exact source, TTS-only local integration verified')

if __name__ == '__main__': prepare()
