#!/usr/bin/env python3
"""Reject builder-home provenance paths from a release; report filenames only."""
import argparse
import os
from pathlib import Path

def check(app, prefixes):
    markers=[os.fsencode(p.rstrip('/')+'/') for p in prefixes]
    keep=max(map(len, markers))-1
    matches=[]
    for path in app.rglob('*'):
        if path.is_symlink():
            target=os.fsencode(os.readlink(path))
            found=any(mark in target for mark in markers)
        elif path.is_file():
            found=False
            with path.open('rb') as stream:
                tail=b''
                while chunk:=stream.read(1024*1024):
                    block=tail+chunk
                    if any(mark in block for mark in markers):
                        found=True
                        break
                    tail=block[-keep:] if keep else b''
        else:
            continue
        if found: matches.append(path.relative_to(app).as_posix())
    return matches

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('--forbidden-prefix', action='append',default=[])
    args=parser.parse_args()
    if not args.app.is_dir() or args.app.suffix!='.app':
        parser.error('Pass a built app bundle')
    prefixes=[str(Path.home()), *args.forbidden_prefix]
    matches=check(args.app,prefixes)
    if matches:
        print(f'Build-home paths in {len(matches)} files:')
        print('\n'.join(matches[:40]))
        raise SystemExit(1)
    print('No builder-home path in app contents or symlink targets')
if __name__=='__main__': main()
