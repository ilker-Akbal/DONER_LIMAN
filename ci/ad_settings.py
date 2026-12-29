"""Separate the simulator, internal QA and explicitly requested App Store profiles."""
import hashlib
import json
import os
from pathlib import Path
import re

PLACEMENTS = ("banner","transition","gems","gold","undo","compass","rescue")
REWARDS = dict(gems=["diamond",1], gold=["gold",100], undo=["undo",1],
               compass=["compass",1], rescue=["rewind3",1])
DEMO = "ca-app-pub-3940256099942544"
PUBLISHER_DIGEST = "cd497a51c81a086e3515dd61f4945a1801f0a4bcc0f8d52a588d085ddbe4a9f3"
TEST_UNITS = dict(banner=DEMO+"/2435281174", transition=DEMO+"/4411468910",
                  **dict.fromkeys(PLACEMENTS[2:], DEMO+"/1712485313"))


def production_config(source: Path):
    """Validate a local release profile without making a request or publishing anything."""
    if not source:
        raise ValueError("publisher profile required")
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
    canonical = json.dumps([app, units], sort_keys=True, separators=(",", ":")).encode()
    if hashlib.sha256(canonical).hexdigest() != PUBLISHER_DIGEST:
        raise ValueError("unexpected iOS application or swapped placement IDs")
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


def export_profile(target, env=None):
    env = os.environ if env is None else env
    if target not in ("sim", "device"):
        raise ValueError("unknown Apple export target")
    channel = env.get("DL_IOS_CHANNEL", "testflight")
    publisher = env.get("DL_PUBLISHER_FILE")
    if channel == "production":
        if target != "device" or not publisher:
            raise ValueError("production requires a device export and an external profile")
        file = Path(publisher)
        if not file.is_absolute() or Path(__file__).resolve().parents[1] in file.resolve().parents:
            raise ValueError("use an absolute publisher path outside the game repository")
        return plist_profile(channel, publisher=file)
    if channel != "testflight" or publisher:
        raise ValueError("invalid or mixed Apple export settings")
    return plist_profile("simulator" if target == "sim" else channel, audience="general")


def verify_export(info, target, env=None):
    expected = export_profile(target, env)
    observed = {k: v for k, v in info.items()
                if k in ("GADApplicationIdentifier", "GADDelayAppMeasurementInit",
                         "DLAdUnits", "DLAdsEnabled", "DLDemoMode", "DLTestAdUnits", "DLTestAdsEnabled")}
    if (observed != expected or info.get("DLVerifiedCatalog") is not True
            or any(type(observed[k]) is not type(v) for k, v in expected.items())):
        raise ValueError("Apple export does not match the requested ad profile")
    return "simulator" if target == "sim" else ("testflight" if expected["DLDemoMode"] else "production")
