"""Typed, mutually exclusive ad profiles. Never read the publisher file in CI."""
import json
from pathlib import Path
import re

PLACEMENTS = ("banner","transition","gems","gold","undo","compass","rescue")
REWARDS = dict(gems=["diamond",1], gold=["gold",100], undo=["undo",1],
               compass=["compass",1], rescue=["rewind3",1])
DEMO = "ca-app-pub-3940256099942544"
TEST_UNITS = dict(banner=DEMO+"/2435281174", transition=DEMO+"/4411468910",
                  **dict.fromkeys(PLACEMENTS[2:], DEMO+"/1712485313"))


def production_config(source: Path):
    """Validate a local release profile without making a request or publishing anything."""
    data = json.loads(source.read_text(encoding="utf-8-sig"))
    app = data["appId"]
    if not re.fullmatch(r"ca-app-pub-\d{16}~\d{10}", app) or app.startswith(DEMO):
        raise ValueError("expected a publisher application")
    units = data["units"]
    if set(units)!=set(PLACEMENTS) or len(set(units.values()))!=7:
        raise ValueError("expected seven independent placements")
    if not all(re.fullmatch(re.escape(app.split("~")[0])+r"/\d{10}", u) for u in units.values()):
        raise ValueError("misconfigured placement")
    if data["mode"]!="production" or data["rewards"]!=REWARDS:
        raise ValueError("wrong mode or reward mapping")
    return data


def plist_profile(channel, *, publisher=None, audience=None):
    if channel not in ("simulator","testflight","production"):
        raise ValueError("unknown channel")
    if channel=="production":
        config = production_config(publisher)
        if config.get("consentMessage")!="published" or config.get("audience")!="general":
            raise ValueError("production requires reviewed consent and audience configuration")
        return dict(GADApplicationIdentifier=config["appId"], DLAdUnits=config["units"],
                    DLAdsEnabled=True, DLDemoMode=False, GADDelayAppMeasurementInit=True)
    # All QA builds (including TestFlight) use Google's documented sample
    # identifiers. They cannot silently fall back to a real placement.
    if publisher is not None:
        raise ValueError("production identifiers are not accepted for tests")
    return dict(GADApplicationIdentifier=DEMO+"~1458002511", DLTestAdUnits=TEST_UNITS,
                DLDemoMode=True, GADDelayAppMeasurementInit=True,
                DLTestAdsEnabled=channel=="testflight" and audience=="general")
