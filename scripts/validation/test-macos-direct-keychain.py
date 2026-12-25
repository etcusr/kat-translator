#!/usr/bin/env python3
"""Synthetic profile gate tests; no account, Keychain entries, or fake signing."""
import copy
import datetime
import hashlib
from pathlib import Path
import runpy
import unittest

gate = runpy.run_path(str(Path(__file__).with_name("check-macos-direct-keychain.py")))
TEAM = "AB12CD34EF"
OWN = TEAM+"."+gate["BUNDLE"]
LEAF = b"synthetic leaf data (not a certificate)"
DIGEST = hashlib.sha256(LEAF).hexdigest()
NOW = datetime.datetime(2026,12,25,tzinfo=datetime.timezone.utc)
PROFILE = {
    "TeamIdentifier":[TEAM], "ApplicationIdentifierPrefix":[TEAM],
    "ProvisionsAllDevices":True, "ExpirationDate":NOW+datetime.timedelta(days=365),
    "Entitlements":{"com.apple.application-identifier":OWN,
                    "keychain-access-groups":[TEAM+".*"]},
    "DeveloperCertificates":[LEAF],
}
SIGNATURE = {"com.apple.application-identifier":OWN,"keychain-access-groups":[OWN],
             "com.apple.security.device.audio-input":True,
             "com.apple.developer.team-identifier":TEAM}

class ProvisioningGateTests(unittest.TestCase):
    def validate(self, profile=PROFILE, entitlements=SIGNATURE, team=TEAM, digest=DIGEST):
        return gate["validate"](profile, entitlements, team, digest, now=NOW)

    def test_exact_own_and_authorized_prefix(self):
        self.assertEqual(self.validate(), OWN)
        exact=copy.deepcopy(PROFILE); exact["Entitlements"]["keychain-access-groups"]=[OWN]
        self.assertEqual(self.validate(exact), OWN)

    def test_reject_broken_direct_and_cross_channel_entitlements(self):
        with self.assertRaises(ValueError): self.validate(entitlements={"com.apple.security.device.audio-input":True})
        for change in ({"com.apple.application-identifier":TEAM+".app.kattranslator"},
                       {"keychain-access-groups":[TEAM+".*"]},
                       {"keychain-access-groups":[OWN,TEAM+".app.kattranslator"]},
                       {"keychain-access-groups":[]},
                       {"com.apple.developer.team-identifier":"ZZ99YY88XX"},
                       {"com.apple.security.get-task-allow":True},
                       {"com.apple.security.app-sandbox":True}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.validate(entitlements={**SIGNATURE,**change})

    def test_reject_profile_unsafe_or_unmatched(self):
        for change in ({"TeamIdentifier":["ZZ99YY88XX"]},
                       {"ApplicationIdentifierPrefix":[]},
                       {"ProvisionsAllDevices":False},
                       {"ProvisionedDevices":["sample device"]},
                       {"ExpirationDate":NOW},
                       {"DeveloperCertificates":[b"different public cert"]},
                       {"Entitlements":{"com.apple.application-identifier":TEAM+".*","keychain-access-groups":[TEAM+".*"]}},
                       {"Entitlements":{"com.apple.application-identifier":TEAM+".app.kattranslator","keychain-access-groups":[TEAM+".*"]}},
                       {"Entitlements":{"com.apple.application-identifier":OWN,"keychain-access-groups":[TEAM+".app.kattranslator"]}},
                       {"Entitlements":{"com.apple.application-identifier":OWN,"keychain-access-groups":[OWN],"get-task-allow":True}}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.validate(profile={**PROFILE,**change})
        with self.assertRaises(ValueError):self.validate(digest="0"*64)

if __name__=="__main__":unittest.main()
