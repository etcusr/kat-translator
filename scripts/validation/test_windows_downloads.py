import base64
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

root = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('downloads', root / 'scripts/publication/windows_downloads.py')
downloads = importlib.util.module_from_spec(spec)
spec.loader.exec_module(downloads)


def example(arch, **changes):
    """Provide an isolated example release without publishing or fetching anything."""
    tag = 'windows-preview-v1.2.3-456'
    name = f'kat-translator-1.2.3-456-{arch}-setup.exe'
    url = f'https://github.com/etcusr/kat-translator/releases/download/{tag}/{name}'
    data = dict(schema=1, platform='windows-win32-preview', channel='preview',
                package='KatTranslator.DirectPreview', publisher='KatTranslator.DirectPreview',
                architecture=arch, version='1.2.3', build=456, minWindowsBuild=19041,
                size=127000000, sha256='a'*64, url=url, notes={'en': 'Test'})
    data.update(changes)
    envelope = dict(payload=base64.b64encode(json.dumps(data).encode()).decode(),
                    signature=base64.b64encode(bytes(64)).decode())
    asset = dict(name=name, state='uploaded', browser_download_url=url,
                 size=127000000, digest='sha256:' + 'a'*64)
    return json.dumps(envelope), dict(tag_name=tag, published_at='2026-01-01T00:00:00Z',
                                      draft=False, assets=[asset])


class WindowsDownloadsTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.site = Path(tmp.name)
        (self.site / 'updates').mkdir()
        for name in ('android.json', 'macos-direct-modern.xml'):
            (self.site / 'updates' / name).write_bytes((root / 'site/updates' / name).read_bytes())
        self.original = (root / 'site/index.html').read_text(encoding='utf-8')
        self.index = self.site / 'index.html'
        self.index.write_text(self.original, encoding='utf-8')

    def add(self, arch, **changes):
        feed, release = example(arch, **changes)
        (self.site / 'updates' / f'windows-preview-{arch}.json').write_text(feed)
        return release

    def feeds(self):
        return {p.name: p.read_bytes() for p in (self.site / 'updates').iterdir()}

    def test_no_feed_leaves_site_unchanged(self):
        self.assertEqual(downloads.render(self.site, self.fail), 0)
        self.assertEqual(self.index.read_text(encoding='utf-8'), self.original)

    def test_one_architecture(self):
        release = self.add('arm64')
        self.assertEqual(downloads.render(self.site, lambda _: release), 1)
        html = self.index.read_text(encoding='utf-8')
        self.assertIn('arm64-setup.exe', html)
        self.assertNotIn('x64-setup.exe', html)

    def test_both_with_different_sizes(self):
        release = self.add('x64')
        arm = self.add('arm64', size=121000000)
        arm['assets'][0]['size'] = 121000000
        release['assets'].extend(arm['assets'])
        self.assertEqual(downloads.render(self.site, lambda _: release), 2)
        html = self.index.read_text(encoding='utf-8')
        self.assertIn('121 MB', html)
        self.assertIn('127 MB', html)
        self.assertEqual(html.count('id="windows"'), 1)
        self.assertIn('windowsNote', html)
        self.assertIn('android-v', html)
        self.assertIn('macos-v', html)

    def test_mismatch_rejected_before_render(self):
        for changes in [dict(package='KatTranslator.DirectPreview.IsolatedTest'),
                        dict(url='https://example.org/setup.exe'), dict(sha256='b'*64),
                        dict(size=1), dict(channel='beta')]:
            with self.subTest(changes=changes):
                release = self.add('x64', **changes)
                self.assertEqual(downloads.render(self.site, lambda _: release), 0)
                self.assertEqual(self.index.read_text(encoding='utf-8'), self.original)

    def test_draft_or_missing_installer(self):
        for changes in [dict(draft=True), dict(assets=[]), dict(published_at=None)]:
            release = self.add('x64')
            release.update(changes)
            self.assertEqual(downloads.render(self.site, lambda _: release), 0)
            self.assertEqual(self.index.read_text(encoding='utf-8'), self.original)

    def test_api_unavailable_preserves_site_and_updates(self):
        def offline(_):
            raise TimeoutError()

        self.add('x64')
        self.add('arm64')
        before = self.feeds()
        self.assertEqual(downloads.render(self.site, offline), 0)
        self.assertEqual(self.index.read_text(encoding='utf-8'), self.original)
        self.assertEqual(self.feeds(), before)

    def test_failed_architecture_does_not_hide_other_or_change_feeds(self):
        self.add('x64')
        release = self.add('arm64')
        before = self.feeds()
        self.assertEqual(downloads.render(self.site, lambda _: release), 1)
        html = self.index.read_text(encoding='utf-8')
        self.assertNotIn('x64-setup.exe', html)
        self.assertIn('arm64-setup.exe', html)
        self.assertEqual(self.feeds(), before)


if __name__ == '__main__':
    unittest.main()
