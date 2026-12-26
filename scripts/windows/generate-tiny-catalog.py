#!/usr/bin/env python3
"""Generate Windows TinyASR package pins from the existing accepted Android catalog."""
from pathlib import Path
import re,sys
root=Path(__file__).resolve().parents[2]
src=(root/'apps/android/inference/src/main/java/org/openoffline/translator/inference/TinySpeech.kt').read_text()
rows=re.findall(r'^    ([A-Z]+)\("([^"]+)", (\d+), (\d+), "([0-9a-f]{64})"\)',src,re.M)
if len(rows)!=33:raise SystemExit('Expected exact 33 existing packs')
old='70ba462fabf7683f1da0252f8223a94396aca4f6';others='525b2b7746dc7d08d89227741956cae111c31232'
if old not in src or others not in src:raise SystemExit('Shared revision changed')
out='''// Generated from accepted Android TinySpeechPack by scripts/windows/generate-tiny-catalog.py.
namespace Kat.Core;
public static partial class TinyPackages
{
    public static IReadOnlyList<TinyModelPack> All {get;}=Array.AsReadOnly(new TinyModelPack[]{
'''
for name,slug,size,expanded,sha in rows:
 rev=old if name in ('EAST','LATIN','WEST','CENTRAL','STEPPE') else others
 out+=f'        new("{slug}",{size},{expanded},"{sha}","{rev}"),\n'
out+='    });\n}\n'
p=root/'apps/windows/Kat.Core/TinyCatalog.generated.cs'
if '--check' in sys.argv:
 if not p.exists() or p.read_text()!=out:raise SystemExit('Tiny catalog stale')
else:p.write_text(out)
print(len(rows),'exact shared language packages')
