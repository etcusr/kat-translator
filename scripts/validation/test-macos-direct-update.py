#!/usr/bin/env python3
"""Synthetic release configuration tests; no keychain or network access."""
import base64, datetime, runpy, unittest
from pathlib import Path
from xml.etree import ElementTree as ET
m = runpy.run_path(str(Path(__file__).resolve().parents[1]/"macos-direct-update.py"))
key = base64.b64encode(bytes(range(32))).decode()
sig = base64.b64encode(bytes(range(64))).decode()
info = m["direct_update_info"]({"CFBundleIdentifier":m["BUNDLE"],"LSMinimumSystemVersion":"27.0",
    "CFBundleShortVersionString":"1.6.1","CFBundleVersion":"135"},key)
class UpdateTests(unittest.TestCase):
    def test_strict_defaults(self):
        self.assertEqual(m["validate_info"](info,key),("1.6.1",135))
        self.assertIs(info["SUEnableAutomaticChecks"], True)
        self.assertEqual(info["SUScheduledCheckInterval"], 86400)
        self.assertIs(info["SUAutomaticallyUpdate"], False)
        with self.assertRaises(ValueError): m["validate_info"]({**info,"SUScheduledCheckInterval":3600},key)
        for field in ("SURequireSignedFeed","SUVerifyUpdateBeforeExtraction","SURequireFeedBundleIdentifier"):
            with self.assertRaises(ValueError): m["validate_info"]({**info,field:False},key)
        for field in ("SUAllowsAutomaticUpdates","SUAllowsPackageUpdates","SUAllowsKeyRotationBeforeExtraction"):
            with self.assertRaises(ValueError): m["validate_info"]({**info,field:True},key)
    def test_identity_and_key(self):
        for field,val in (("CFBundleIdentifier","app.kattranslator"),("LSMinimumSystemVersion","15.0"),
                          ("SUPublicEDKey",base64.b64encode(bytes(32)).decode()),("SUFeedURL","https://invalid.example/"),
                          ("CFBundleVersion","135-beta")):
            with self.assertRaises(ValueError): m["validate_info"]({**info,field:val},key)
        with self.assertRaises(ValueError): m["direct_update_info"]({},"invalid")
    def test_appcast(self):
        now=datetime.datetime(2026,12,24,tzinfo=datetime.timezone.utc)
        data=m["appcast"]("1.6.1",135,123,sig,now,"Fix < & test")
        self.assertEqual(data,m["appcast"]("1.6.1",135,123,sig,now,"Fix < & test"))
        channel=ET.fromstring(data).find("channel")
        self.assertEqual(channel.find("{"+m["NS"]+"}bundleIdentifier").text,m["BUNDLE"])
        self.assertEqual(channel.find("item/description").text,"Fix &lt; &amp; test")
        enclosure=channel.find("item/enclosure")
        self.assertEqual(enclosure.attrib["{"+m["NS"]+"}edSignature"],sig)
        self.assertEqual(enclosure.attrib["length"],"123")
        self.assertTrue(enclosure.attrib["url"].endswith(m["archive_name"]("1.6.1",135)))
        with self.assertRaises(ValueError): m["appcast"]("1.6.1",135,123,"bad",now,"")
        with self.assertRaises(ValueError): m["appcast"]("../",135,123,sig,now,"")
if __name__ == "__main__": unittest.main()

