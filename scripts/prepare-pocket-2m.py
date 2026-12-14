#!/usr/bin/env python3
"""Install the exact reviewed Pocket 2M overlay into the pinned FluidAudio source."""
from pathlib import Path
import hashlib,json,subprocess
ROOT=Path(__file__).resolve().parents[1]
def install(repo):
    repo=Path(repo)
    source=ROOT/'Dependencies/patches/fluid-pocket2m'
    lock=json.loads((source/'overlay.json').read_text())
    actual=subprocess.check_output(['git','-C',str(repo),'rev-parse','HEAD'],text=True).strip()
    if actual!=lock['base']:raise ValueError('FluidAudio base revision mismatch')
    jobs=[]
    for row in lock['files']:
        rel=Path(row['path'])
        if rel.is_absolute() or '..' in rel.parts:raise ValueError('Unsafe overlay path')
        src=source/rel;dst=repo/rel;data=src.read_bytes()
        if hashlib.sha256(data).hexdigest()!=row['sha256']:raise ValueError('Overlay checksum mismatch: '+str(rel))
        if dst.is_symlink() or any(p.is_symlink() for p in dst.parents if p!=repo.parent):raise ValueError('Unexpected source symlink: '+str(rel))
        if dst.exists():
            before=hashlib.sha256(dst.read_bytes()).hexdigest()
            if before==row['sha256']:continue
            if before!=row['original_sha256']:raise ValueError('Unexpected local modification: '+str(rel))
        elif row['original_sha256'] is not None:raise ValueError('Missing base file: '+str(rel))
        jobs.append((dst,data))
    # Validate all inputs before changing any files. Never reset/clean the checkout.
    for p,data in jobs:
        p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
    print('Pocket 2M overlay verified; files updated:',len(jobs))
if __name__=='__main__':install(ROOT/'Dependencies/vendor/FluidAudio')
