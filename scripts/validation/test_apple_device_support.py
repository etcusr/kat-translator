"""Universal iOS configuration and exact simulator/runtime selection."""
import importlib.util
import json
from pathlib import Path
import plistlib
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('device_runner', ROOT / 'scripts/simulator/run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)

class AppleDeviceSupportTests(unittest.TestCase):
    def test_app_and_extension_are_universal(self):
        import re
        project = (ROOT / 'apps/ios/OfflineTranslator.xcodeproj/project.pbxproj').read_text()
        families = re.findall(r'TARGETED_DEVICE_FAMILY = "([^"]+)"', project)
        self.assertGreaterEqual(len(families), 6)
        self.assertEqual(set(families), {'1,2'})
        info = plistlib.loads((ROOT / 'apps/ios/Info.plist').read_bytes())
        self.assertEqual(set(info['UISupportedInterfaceOrientations']), {
            'UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
            'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight'})
        self.assertIn('UILaunchScreen', info)
        self.assertNotIn('UIRequiresFullScreen', info)
        self.assertEqual(info['CFBundleIdentifier'], '$(PRODUCT_BUNDLE_IDENTIFIER)')

    def test_uses_only_runtime_supporting_requested_device(self):
        for profile, (name, model) in runner.DEVICE_PROFILES.items():
            with self.subTest(profile=profile):
                runtime = {'identifier': 'com.apple.CoreSimulator.SimRuntime.iOS-27-0',
                           'name': 'iOS 27.0', 'version': '27.0', 'isAvailable': True,
                           'supportedDeviceTypes': [{'identifier': model}]}
                wrong = dict(runtime, identifier='com.apple.CoreSimulator.SimRuntime.iOS-28-0',
                             version='28.0', supportedDeviceTypes=[{'identifier':'other'}])
                device = {'name': name, 'deviceTypeIdentifier': model, 'isAvailable': True, 'udid': 'existing'}
                with patch.object(runner, 'capture', side_effect=[json.dumps({'runtimes':[runtime,wrong]}),
                     json.dumps({'devices':{runtime['identifier']:[device]}})]) as calls:
                    self.assertEqual(runner.simulator(profile), 'existing')
                    self.assertEqual(calls.call_count, 2)

    def test_missing_runtime_does_not_create_or_download(self):
        with patch.object(runner, 'capture', return_value=json.dumps({'runtimes':[]})) as calls:
            with self.assertRaisesRegex(SystemExit, 'no runtime is downloaded'):
                runner.simulator('duo')
            self.assertEqual(calls.call_count, 1)

if __name__ == '__main__':
    unittest.main()
