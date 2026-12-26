#!/usr/bin/env python3
"""Windows uses exact existing Android NEMO model package pins."""
import json,sys
from pathlib import Path
root=Path(__file__).resolve().parents[2]
ids=['gigaam-v3-int8','parakeet-v2-en-int8','parakeet-v3-int8-20261214']
entries={x['id']:x for x in json.loads((root/'assets/catalogs/android-asr.json').read_text())['models']}
q=lambda value:json.dumps(value,ensure_ascii=False)
s=['// Generated from assets/catalogs/android-asr.json by scripts/windows/generate-nemo-catalog.py.','namespace Kat.Core;','public static partial class NemoPackages','{','    public static IReadOnlyList<NemoModelPack> All {get;}=Array.AsReadOnly(new NemoModelPack[]{']
for id in ids:
 x=entries[id]
 fields=[q(x[k]) for k in ('id','title','backend','license','sourceURL')]
 s.append('        new('+','.join(fields)+',new[]{'+','.join(map(q,x['languages']))+'},new NemoFile[]{')
 for f in x['parts']:
  s.append('            new('+','.join([q(f['path']),q(f['remoteURL']),str(f['byteCount']),q(f['sha256'])])+'),')
 s.append('        }),')
s.extend(['    });','}',''])
p=root/'apps/windows/Kat.Core/NemoCatalog.generated.cs'; expected='\n'.join(s)
if '--check' in sys.argv:
 if p.read_text()!=expected:raise SystemExit('NEMO catalog stale')
else:p.write_text(expected)
print('3 exact shared NEMO packages')
