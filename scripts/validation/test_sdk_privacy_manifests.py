"""Fail closed if a repackaged SDK disappears or brings a changed disclosure."""
import importlib.util
import hashlib
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import Mock

ROOT = Path(__file__).resolve().parents[2]


class SDKPrivacyTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location('sdk_privacy', ROOT / 'scripts/install-sdk-privacy-manifests.py')
        self.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.module)
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.app = Path(self.temp.name) / 'Sample.app'
        for name in ('OfflineTranslator', 'FluidAudio_LuxTtsG2pResources.bundle/Info.plist'):
            p = self.app / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(plistlib.dumps({'CFBundleIdentifier': 'test.fluid'}) if name.endswith('plist') else b'binary')

    def test_fluid_source_resource_matches_packaging_declaration(self):
        lock = json.loads((ROOT / 'Dependencies/patches/fluid-0188/lock.json').read_text())
        resources = [item for item in lock['files'] if item['path'].endswith('/PrivacyInfo.xcprivacy')]
        self.assertEqual(len(resources), 1)
        declaration = (ROOT / 'Dependencies/privacy/ios/FluidAudio.xcprivacy').read_bytes()
        self.assertEqual(resources[0]['sha256'], hashlib.sha256(declaration).hexdigest())

    def test_ios_static_sdk_manifests_have_own_bundles_and_repeat_safely(self):
        self.module.install(self.app, 'ios', identity=None)
        manifests = sorted(self.app.rglob('PrivacyInfo.xcprivacy'))
        self.assertEqual(len(manifests), 3)
        for name in ('ONNXRuntimePrivacy', 'SherpaOnnxPrivacy'):
            bundle = self.app / (name + '.bundle')
            info = plistlib.loads((bundle / 'Info.plist').read_bytes())
            self.assertNotIn('CFBundleExecutable', info)
            self.assertNotEqual(info['CFBundleIdentifier'], 'app.kattranslator')
            data = plistlib.loads((bundle / 'PrivacyInfo.xcprivacy').read_bytes())
            self.assertFalse(data['NSPrivacyTracking'])
            self.assertEqual(data['NSPrivacyAccessedAPITypes'][0]['NSPrivacyAccessedAPITypeReasons'], ['C617.1'])
        first = {p: p.read_bytes() for p in self.app.rglob('*') if p.is_file()}
        self.module.install(self.app, 'ios', identity=None)
        self.assertEqual(first, {p: p.read_bytes() for p in self.app.rglob('*') if p.is_file()})

    def test_missing_sdk_and_changed_upstream_stop_before_writes(self):
        (self.app / 'OfflineTranslator').unlink()
        with self.assertRaises(RuntimeError):
            self.module.install(self.app, 'ios', identity=None)
        self.assertEqual(list(self.app.rglob('PrivacyInfo.xcprivacy')), [])
        (self.app / 'OfflineTranslator').write_bytes(b'binary')
        target = self.app / 'FluidAudio_LuxTtsG2pResources.bundle/PrivacyInfo.xcprivacy'
        target.write_bytes(plistlib.dumps({'NSPrivacyTracking': True}))
        with self.assertRaises(RuntimeError):
            self.module.install(self.app, 'ios', identity=None)
        self.assertEqual(list(self.app.rglob('PrivacyInfo.xcprivacy')), [target])
        self.assertTrue(plistlib.loads(target.read_bytes())['NSPrivacyTracking'])

    def test_mac_layout_and_codeless_resource_signatures(self):
        paths = ['Contents/MacOS/Kat translator', 'Contents/Frameworks/libonnxruntime.dylib',
                 'Contents/Frameworks/libsherpa-onnx-c-api.dylib',
                 'Contents/Resources/IndexPython/google/_upb/_message.abi3.so',
                 'Contents/Resources/IndexPython/sentencepiece/_sentencepiece.test.so',
                 'Contents/Resources/FluidAudio_LuxTtsG2pResources.bundle/Contents/Info.plist']
        for name in paths:
            p = self.app / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(b'binary')
        fluid = self.app / 'Contents/Resources/FluidAudio_LuxTtsG2pResources.bundle/Contents'
        (fluid / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'test.fluid'}))
        signature = fluid / '_CodeSignature'
        signature.mkdir()
        (signature / 'CodeResources').write_bytes(b'stale seal from normal Mac build')
        # An existing Kat app manifest is replaceable during incremental builds.
        old_app_manifest = self.app / 'Contents/Resources/PrivacyInfo.xcprivacy'
        old_app_manifest.write_bytes((ROOT / 'Dependencies/privacy/macos/NoCollection.xcprivacy').read_bytes())
        runner = Mock()
        self.module.install(self.app, 'macos', identity='test', runner=runner)
        runner.assert_not_called()
        self.assertFalse(signature.exists(), 'Adding a resource must not leave a stale bundle signature')
        self.assertEqual(len(list(self.app.rglob('PrivacyInfo.xcprivacy'))), 6)
        for p in self.app.rglob('PrivacyInfo.xcprivacy'):
            data = plistlib.loads(p.read_bytes())
            if p.parent == fluid / 'Resources':
                self.assertEqual(data['NSPrivacyAccessedAPITypes'][0]['NSPrivacyAccessedAPITypeReasons'], ['C617.1'])
            else:
                self.assertEqual(data['NSPrivacyAccessedAPITypes'], [])
            if p == self.app / 'Contents/Resources/PrivacyInfo.xcprivacy':
                ios = plistlib.loads((ROOT / 'apps/ios/Resources/PrivacyInfo.xcprivacy').read_bytes())
                self.assertEqual(data['NSPrivacyCollectedDataTypes'], ios['NSPrivacyCollectedDataTypes'])
                self.assertEqual({x['NSPrivacyCollectedDataType'] for x in data['NSPrivacyCollectedDataTypes']},
                                 {'NSPrivacyCollectedDataType' + name for name in
                                  ('CoarseLocation', 'DeviceID', 'ProductInteraction', 'OtherDiagnosticData')})
                self.assertTrue(all(x['NSPrivacyCollectedDataTypeLinked'] and not x['NSPrivacyCollectedDataTypeTracking']
                                    for x in data['NSPrivacyCollectedDataTypes']))
            else:
                self.assertEqual(data['NSPrivacyCollectedDataTypes'], [])


if __name__ == '__main__':
    unittest.main()
