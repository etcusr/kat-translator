#!/usr/bin/env python3
"""Derive CTC dictionaries from exact Apache-2.0 pinned PP-OCRv5 dict.txt."""
from pathlib import Path
import argparse,hashlib,json
root=Path(__file__).resolve().parents[2]
p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('--check',action='store_true');a=p.parse_args()
pins={'latin':('3c0a8a79b612653c25f765271714f71281e4e955962c153e272b7b8c1d2b13ff',502),
      'chinese':('d1979e9f794c464c0d2e0b70a7fe14dd978e9dc644c0e71f14158cdf8342af1b',18383),
      'korean':('a88071c68c01707489baa79ebe0405b7beb5cca229f4fc94cc3ef992328802d7',11945),
      'thai':('57f5406f94bb6688fb7077f7be65f08bbd71cecf48c01ea26c522cb5c4836b7a',524)}
for lang,(sha,count) in pins.items():
 data=(a.source/(lang+'-dict.txt')).read_bytes()
 if hashlib.sha256(data).hexdigest()!=sha:raise SystemExit('Dictionary raw SHA mismatch: '+lang)
 words=data.decode('utf-8-sig').splitlines()
 if len(words)!=count or not all(words):raise SystemExit('Dictionary entry count/blank mismatch: '+lang)
 result=(json.dumps(['',*words,' '],ensure_ascii=False)+'\n').encode()
 out=root/'apps/windows/ocr-dictionaries'/('ocr-'+lang+'-characters.json')
 if a.check:
  if out.read_bytes()!=result:raise SystemExit('Generated dictionary stale: '+lang)
 else:out.write_bytes(result)
 print(lang,len(words)+2,hashlib.sha256(result).hexdigest())
