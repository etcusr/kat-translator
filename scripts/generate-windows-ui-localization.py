#!/usr/bin/env python3
"""Generate the exact Windows UI subset from shared Apple/Android and reviewed Windows-local strings."""
import json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
src=ROOT/'apps/windows/Kat.Desktop'
out=src/'UiStrings.generated.json'
locales=('ru','es','tr')
shared={}
for key,entry in json.loads((ROOT/'assets/bundled/Localizable.xcstrings').read_text())['strings'].items():
    loc=entry.get('localizations',{})
    try:
        en=loc['en']['stringUnit']['value']
        values={l:loc[l]['stringUnit']['value'] for l in locales}
        if en not in shared: shared[en]=values
    except KeyError: pass
for ru,entry in json.loads((ROOT/'assets/localization/android-ui.json').read_text()).items():
    if all(x in entry for x in ('en','es','tr')):
        shared.setdefault(entry['en'],{'ru':ru,'es':entry['es'],'tr':entry['tr']})
extra=json.loads((ROOT/'assets/localization/windows-ui.json').read_text())
for en,values in extra.items():
    if set(values)!=set(locales) or not all(isinstance(v,str) and v for v in values.values()):
        raise SystemExit(f'Incomplete Windows UI string: {en}')
    shared[en]=values
keys=set(extra)
for p in src.glob('*.xaml'):
    keys.update(re.findall(r"\{local:L '([^']*)'\}",p.read_text()))
for p in src.glob('*.cs'):
    keys.update(re.findall(r'UiText\.T\("([^"\n]*)"\)',p.read_text()))
missing=sorted(keys-shared.keys())
if missing:raise SystemExit('Missing complete translations: '+repr(missing))
expected=json.dumps({k:shared[k] for k in sorted(keys)},ensure_ascii=False,indent=2)+'\n'
if '--check' in sys.argv:
    if not out.exists() or out.read_text()!=expected:raise SystemExit('Windows strings stale')
else:out.write_text(expected)
print(f'{len(keys)} Windows interface strings · EN/RU/ES/TR')
