#!/usr/bin/env python3
"""Collect unmodified iPad/Duo simulator presentation captures into a new local review gallery."""
import argparse, hashlib, html, json, re, shutil, struct
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--ipad', type=Path, required=True)
p.add_argument('--duo', type=Path, required=True)
p.add_argument('--inner', type=Path, help='Optional unfolded Duo XCTest attachments; preview only')
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
out = a.output.resolve()
if not out.is_relative_to(ROOT/'dist/store'): p.error('Output must be inside ignored dist/store')
rows = []
for device, source, size, locales in [('iPad', a.ipad, (2064,2752), ('en','ru','es','tr')), ('Duo', a.duo, (1398,2034), ('ru',))]:
    for case in json.loads((source/'manifest.json').read_text()):
        for item in case['attachments']:
            match = re.match(r'publication-tablet-(en|ru|es|tr)-(0[1-7]-[a-z-]+)_', item['suggestedHumanReadableName'])
            if not match or item.get('isAssociatedWithFailure'): continue
            language, scene = match.groups()
            data = (source/item['exportedFileName']).read_bytes()
            if data[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II',data[16:24]) != size:
                raise SystemExit('Unexpected PNG or screen dimensions')
            if data[25] not in (0,2): raise SystemExit('PNG must have no alpha channel')
            dest = Path('screenshots')/device/language/(scene+'.png')
            rows.append(dict(device=device, language=language, scene=scene, path=dest.as_posix(),
                width=size[0],height=size[1],bytes=len(data),sha256=hashlib.sha256(data).hexdigest(),
                source=str(source/item['exportedFileName'])))
    for locale in locales:
        assert len([r for r in rows if r['device']==device and r['language']==locale]) == 7
assert len(rows)==35 and len({r['path'] for r in rows})==35
if a.inner:
    for case in json.loads((a.inner/'manifest.json').read_text()):
        for item in case['attachments']:
            match = re.match(r'publication-duo-inner-ru-(01-voice|02-text|04-settings)-screen1_', item['suggestedHumanReadableName'])
            if not match or item.get('isAssociatedWithFailure'): continue
            data = (a.inner/item['exportedFileName']).read_bytes()
            size = struct.unpack('>II', data[16:24])
            # XCUIScreen exports a 1-pixel-short raster with orientation metadata.
            # Retain exact pixels for local UI review; these are not Store uploads.
            if data[:8] != b'\x89PNG\r\n\x1a\n' or size not in ((2006,2852),(2852,2006)):
                raise SystemExit('Unexpected unfolded Duo screenshot')
            if data[25] not in (0,2): raise SystemExit('PNG must have no alpha channel')
            scene=match.group(1)
            rows.append(dict(device='Duo — раскрыт', language='ru', scene=scene,
                path=(Path('screenshots')/'Duo-inner'/'ru'/(scene+'.png')).as_posix(),
                width=size[0], height=size[1], bytes=len(data), sha256=hashlib.sha256(data).hexdigest(),
                source=str(a.inner/item['exportedFileName'])))
    assert len(rows)==38 and len({r['path'] for r in rows})==38
rows.sort(key=lambda r: (r['device'] != 'iPad', r['language'], r['scene']))
out.mkdir(parents=True,exist_ok=False)
for row in rows:
    dest=out/row['path'];dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(row.pop('source'),dest)
(out/'screenshot-manifest.json').write_text(json.dumps({'version':'1.2.0','build':'75','pixelEdits':'none',
 'method':'Simulator-only presentation fixture rendered by actual app UI. Prepared text; no inference, audio or camera acceptance.',
 'duoDisplay':('outer and manually unfolded inner preview; repeated folding not verified' if a.inner else 'outer only'),'captures':rows},ensure_ascii=False,indent=2)+'\n')
labels={'01-voice':'Голос','02-text':'Текст','03-languages':'Языки','04-settings':'Настройки','05-models-and-voices':'Модели и голоса','06-voices':'Голоса','07-quick-setup':'Быстрая настройка'}
cards=''.join(f'<article data-device="{r["device"]}" data-lang="{r["language"]}"><h2>{r["device"]} · {labels[r["scene"]]}</h2><a href="{r["path"]}" target="_blank"><img loading="lazy" src="{r["path"]}" alt="{html.escape(labels[r["scene"]])}"></a></article>' for r in rows)
page = '''<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Kat · iPad и Duo</title>
<style>:root{color-scheme:dark}body{margin:0;background:#0a0c08;color:#eef1e7;font:16px system-ui;padding:28px}header{max-width:1100px;margin:auto}h1{color:#c8ff31}p{color:#adb5a2;line-height:1.5}select{font:inherit;background:#20251a;color:#c8ff31;border:1px solid #657d2a;border-radius:10px;padding:12px;margin:5px}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,370px),1fr));gap:28px;max-width:1500px;margin:30px auto}article{background:#151911;border:1px solid #2b3420;border-radius:18px;padding:16px}article[hidden]{display:none}h2{font-size:18px}img{width:100%;height:auto;border-radius:10px}a{color:#c8ff31}</style>
<header><h1>Kat · iPad и Duo</h1><p>Кандидат iOS 1.2.0 (75). Настоящие экраны приложения с подготовленными примерами перевода. Снимки симулятора; без диагностики и камеры. Нажми на снимок, чтобы открыть оригинал.</p><label>Устройство <select id="device"><option>iPad</option><option>Duo</option><option>Duo — раскрыт</option></select></label><label>Язык <select id="lang"><option value="ru">Русский</option><option value="en">English</option><option value="es">Español</option><option value="tr">Türkçe</option></select></label><p>iPad: семь экранов на четырёх языках. Duo: семь экранов на русском, внешний дисплей. Раскрытый Duo: голос, текст и настройки на русском. Это отдельные превью внутреннего экрана; повторное складывание не проверено. В Store ничего не загружено.</p></header><main>'''+cards+'''</main><script>const device=document.querySelector('#device'),lang=document.querySelector('#lang');function show(){if(device.value!=='iPad')lang.value='ru';lang.disabled=device.value!=='iPad';document.querySelectorAll('article').forEach(x=>x.hidden=x.dataset.device!==device.value||x.dataset.lang!==lang.value)}device.onchange=lang.onchange=show;show()</script></html>'''
if not a.inner:
    page=page.replace('<option>Duo — раскрыт</option>', '').replace('Раскрытый Duo: голос, текст и настройки на русском. Это отдельные превью внутреннего экрана; повторное складывание не проверено.', 'Внутренний экран и складывание не проверены.')
(out/'index.html').write_text(page)
print(f'Validated {len(rows)} unmodified PNGs. Gallery: {out}/index.html')
