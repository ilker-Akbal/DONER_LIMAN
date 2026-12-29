"""Run with python3 ci/test_ad_settings.py. No SDK or network access needed."""
import copy
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import hashlib

import ad_settings as ads


class Profiles(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.file = Path(tmp.name).resolve() / "publisher.json"
        # Synthetic, non-serving application and units. Never commit the publisher file.
        account = "ca-app-pub-0000000000000000"
        self.data = dict(appId=account+"~0000000000", mode="production",
                         units={k:account+f"/{i:010d}" for i,k in enumerate(ads.PLACEMENTS)},
                         consentMessage="published", audience="general", rewards=copy.deepcopy(ads.REWARDS))
        self.production = dict(DL_IOS_CHANNEL="production", DL_PUBLISHER_FILE=str(self.file))
        expected = json.dumps([self.data["appId"], self.data["units"]], sort_keys=True,
                              separators=(",", ":")).encode()
        dig = patch.object(ads, "PUBLISHER_DIGEST", hashlib.sha256(expected).hexdigest())
        dig.start()
        self.addCleanup(dig.stop)
        self.write()

    def write(self):
        self.file.write_text(json.dumps(self.data),encoding="utf8")

    def test_profiles(self):
        for target,env,channel in (("device", {}, "testflight"),("sim", {}, "simulator"),
                                   ("device", self.production, "production")):
            with self.subTest(channel=channel):
                info = ads.export_profile(target,env)
                info["DLVerifiedCatalog"] = True
                info = plistlib.loads(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
                self.assertEqual(ads.verify_export(info,target,env), channel)
                if channel == "production":
                    self.assertTrue(info["DLAdsEnabled"])
                    self.assertNotIn("DLTestAdUnits",info)
                    self.assertEqual(info["DLAdUnits"],self.data["units"])
                    self.assertNotIn(ads.DEMO,repr(info))
                else:
                    self.assertNotIn("DLAdUnits",info)
                    self.assertEqual(info["DLTestAdsEnabled"],channel=="testflight")
                    self.assertEqual(info["DLTestAdUnits"],ads.TEST_UNITS)

    def test_no_cross_channel(self):
        for target,env in [("sim",self.production),("device",{"DL_IOS_CHANNEL":"production"}),
                           ("device",{"DL_PUBLISHER_FILE":str(self.file)}),("device",{"DL_IOS_CHANNEL":"typo"}),
                           ("device",dict(self.production,DL_PUBLISHER_FILE="in-repo.json"))]:
            with self.subTest(target=target,env=env), self.assertRaises(ValueError):
                ads.export_profile(target,env)

    def test_invalid_publisher_file(self):
        for key,bad in (("audience","pending"), ("consentMessage","draft"), ("mode","testflight"),
                        ("rewards",dict(ads.REWARDS, gold=["gold", 1])),
                        ("appId",ads.DEMO+"~1458002511")):
            data = dict(self.data)
            data[key] = bad
            self.file.write_text(json.dumps(data),encoding="utf8")
            with self.subTest(field=key), self.assertRaises(ValueError):
                ads.export_profile("device", self.production)

    def test_missing_duplicate_or_swapped(self):
        units = self.data["units"]
        undo, gold = units["undo"], units["gold"]
        for bad in (dict(units,gold=undo),dict(units,undo=gold,gold=undo),
                    dict(units,banner=ads.TEST_UNITS["banner"]),dict(list(units.items())[:-1])):
            self.file.write_text(json.dumps(dict(self.data,units=bad)),encoding="utf8")
            with self.assertRaises(ValueError):
                ads.export_profile("device",self.production)

    def test_tampered_package(self):
        good = dict(ads.export_profile("device",self.production), DLVerifiedCatalog=True)
        for key,value in [("DLTestAdUnits",{}), ("DLAdsEnabled",False), ("DLTestAdsEnabled",False),
                          ("DLDemoMode",True),("DLVerifiedCatalog",False),("GADDelayAppMeasurementInit",False),
                          ("DLAdUnits",ads.TEST_UNITS),("DLAdsEnabled",1)]:
            with self.subTest(field=key), self.assertRaises(ValueError):
                ads.verify_export(dict(good,**{key:value}),"device",self.production)
        with self.assertRaises(ValueError):
            ads.verify_export(good,"device",{})


if __name__ == "__main__":
    unittest.main()
