#!/usr/bin/env python3
"""Assemble the reviewed license texts; this does not certify complete coverage."""
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / 'docs/licensing/2026-10-14/ios-notices'
OUTPUT = ROOT / 'assets/bundled/ThirdPartyNotices.txt'


def assemble():
    sections = [
        'Kat translator — software licenses and notices\n'
        'Kat source code: https://github.com/etcusr/kat-translator\n'
        'Dependency source inputs: https://github.com/etcusr/kat-translator/releases/tag/dependency-sources-2026-10-14\n'
        'Kat is licensed under GPL-3.0-or-later. Third-party components retain '
        'their respective licenses. Downloadable models and voices have separate '
        'terms described in the model and voice information.\n',
        'Kat license\n\n' + (ROOT / 'LICENSE').read_text(),
    ]
    for item in json.loads((SOURCE / 'manifest.json').read_text()):
        data = (SOURCE / item['file']).read_bytes()
        if hashlib.sha256(data).hexdigest() != item['sha256']:
            raise ValueError('License checksum mismatch: ' + item['file'])
        scope = '\n' + item['scope'] if item.get('scope') else ''
        sections.append(item['file'] + scope + '\n\n' + data.decode('utf-8').replace('\r\n', '\n').replace('\r', '\n'))
    pocket = (ROOT / 'docs/licensing/2026-12-11/pocket-2m-attribution.txt').read_bytes()
    if hashlib.sha256(pocket).hexdigest() != '67e7c63712201c462df24b94db8f06bea3c1051dd311f20c581009982c2e387f':
        raise ValueError('Pocket attribution checksum mismatch')
    sections.append(pocket.decode('utf-8'))
    cmu = (ROOT / 'shared/packages/OfflineCore/Sources/OfflineCore/Resources/EnglishPronunciation-NOTICE.txt').read_bytes()
    if hashlib.sha256(cmu).hexdigest() != 'bd4ce8e44170a5f9f481310ca85c51de3c4f851a65e679b40e603b143bd3542a':
        raise ValueError('CMU pronunciation notice checksum mismatch')
    sections.append('CMU Pronouncing Dictionary (American English display guide)\n'
                    'Source: https://github.com/cmusphinx/cmudict/tree/74790861f652b15e4ac49015a90074ad62a27690\n'
                    'Converted to sorted first-pronunciation TSV.\n\n' + cmu.decode('utf-8'))
    fluid = (ROOT / 'docs/licensing/2026-12-24/fluid-audio-0188-attribution.txt').read_bytes()
    if hashlib.sha256(fluid).hexdigest() != 'a8555c27c01e7932f3d9569704bb52c37f470b3f75700c82a63f5508fe57bed8':
        raise ValueError('FluidAudio attribution checksum mismatch')
    sections.append(fluid.decode('utf-8'))
    return '\n\n' + ('\n\n' + '=' * 72 + '\n\n').join(sections) + '\n'


if __name__ == '__main__':
    expected = assemble()
    if '--check' in sys.argv:
        if not OUTPUT.exists() or OUTPUT.read_text() != expected:
            raise SystemExit('Run python3 scripts/assemble-ios-notices.py')
        print('License text checksums and bundled notices match')
    else:
        OUTPUT.write_text(expected)
