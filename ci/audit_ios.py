"""Inspect a local Xcode distribution export on macOS. No upload or API access."""
from datetime import datetime, timezone
import os
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import re
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile

OPENSSL = next((s for s in ("/opt/homebrew/opt/openssl@3/bin/openssl",
                            "/usr/local/opt/openssl@3/bin/openssl") if Path(s).is_file()), "openssl")
ROOT = Path(__file__).resolve().parents[1]
BUNDLE = "com.donerliman.oyun"
TEAM = "4WNJT722WH"
APP_ID = TEAM + "." + BUNDLE
PROFILE = "4f670edd-7932-4744-b626-3cca937fada6"
CERT = "9ce56284e011bddf99a87baf36365e18066b105a5fa0d2b4da9ff9ca43770f90"
FORBIDDEN = re.compile(
    r"\.(p8|p12|pfx|key|pem|cer|csr|keystore|jks)$|password\.txt$|signing-manifest|"
    r"native_bridge|ios_scenario|admob|googleplaybilling|\.storekit|"
    r"(^|/)(android|tests|tools|build|ci|addons|plugins|PlugIns)/", re.I)
KEY_HEADER = re.compile(rb"-----BEGIN (?:ENCRYPTED |RSA |EC |DSA |OPENSSH )?PRIVATE KEY-----\s+[A-Za-z0-9+/]{32}")
REASONS = {"FileTimestamp": ["C617.1"], "DiskSpace": ["E174.1"], "SystemBootTime": ["35F9.1"]}


def require(condition, what):
    if not condition:
        raise ValueError(what)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def run(*args, cwd=None):
    # Never forward security/codesign diagnostics or raw blobs to Actions logs.
    result = subprocess.run(args, cwd=cwd, capture_output=True, timeout=120)
    require(result.returncode == 0, f"{args[0]} {args[1]} failed")
    return result.stdout


def audit_pck(path):
    data = path.read_bytes()
    require(struct.unpack_from("<4s4I", data) == (b"GDPC", 4, 4, 7, 2), "Godot pack version")
    base, index = struct.unpack_from("<QQ", data, 24)
    count, = struct.unpack_from("<I", data, index)
    pos = index + 4
    files = {}
    for _ in range(count):
        n, = struct.unpack_from("<I", data, pos)
        pos += 4
        name = data[pos:pos+n].rstrip(b"\0").decode()
        pos += n
        offset, size, digest, flags = struct.unpack_from("<QQ16sI", data, pos)
        pos += 36
        require(not flags and base + offset + size <= index, "PCK entry bounds")
        entry = data[base+offset:base+offset+size]
        require(name not in files and not FORBIDDEN.search(name) and not KEY_HEADER.search(entry),
                "forbidden or duplicate PCK resource")
        require(hashlib.md5(entry).digest() == digest, "PCK stored checksum")
        if name.endswith((".gd", ".gdc", ".gdextension")):
            source = name.removesuffix("c") if name.endswith(".gdc") else name
            require(source == "main.gd" or (source.startswith(("core/", "ui/"))
                    and source.endswith(".gd") and (ROOT / source).is_file()), "unexpected game script")
        files[name] = entry
    require(pos == len(data) and "main.gdc" in files, "PCK directory")
    require(b"autoload/" not in files["project.binary"], "unexpected release autoload")
    hashes = {}
    for name in ["levels/levels.json", "levels/repairs.json", "i18n/ui.json", "i18n/content.json",
                 "assets/ios-notices.txt", "assets/OFL.txt"]:
        require(files[name] == (ROOT / name).read_bytes(), "source mismatch " + name)
        hashes[name] = sha(files[name])
    for name, total in [("levels", 162), ("repairs", 12)]:
        rows = json.loads(files[f"levels/{name}.json"])
        require([row["id"] for row in rows] == list(range(1, total+1)), "invalid " + name)
    return {"sha256": sha(data), "files": count, "content_sha256": hashes, "levels": 162,
            "repairs": 12, "qa_autoload": False, "android_bridge": False}


def arm64(data):
    magic, count = struct.unpack_from(">II", data)
    if magic not in (0xCAFEBABE, 0xCAFEBABF):
        return data
    fmt = ">IIQQII" if magic == 0xCAFEBABF else ">IIIII"
    require(count == 1, "unexpected additional architecture")
    cpu, _, pos, size, *_ = struct.unpack_from(fmt, data, 8)
    require(cpu == 0x0100000C and pos + size <= len(data), "fat binary arm64 bounds")
    return data[pos:pos+size]


def signature(data):
    magic, cpu, _, kind, count, size = struct.unpack_from("<6I", data)
    require((magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2), "not an arm64 Mach-O executable")
    pos = 32
    sig = []
    platforms = []
    for _ in range(count):
        cmd, n = struct.unpack_from("<II", data, pos)
        require(n >= 8 and pos + n <= 32 + size, "load command size")
        if cmd == 0x1D:  # LC_CODE_SIGNATURE
            sig.append(struct.unpack_from("<II", data, pos+8))
        if cmd == 0x32:  # LC_BUILD_VERSION
            platforms.append(struct.unpack_from("<I", data, pos+8)[0])
        pos += n
    require(pos == 32 + size and platforms == [2], "expected iOS device platform")
    require(len(sig) == 1, "LC_CODE_SIGNATURE count")
    start, length = sig[0]
    require(pos <= start and start + length == len(data), "signature bounds")
    blob = data[start:]
    magic, used, count = struct.unpack_from(">III", blob)
    require(magic == 0xFADE0CC0 and 12 + count*8 <= used <= length, "embedded signature format")
    slots = {}
    for i in range(count):
        slot, off = struct.unpack_from(">II", blob, 12 + i*8)
        require(slot not in slots and 12 + 8*count <= off <= used-8, "invalid signature slot")
        n, = struct.unpack_from(">I", blob, off+4)
        require(8 <= n <= used-off, "invalid slot size")
        slots[slot] = blob[off:off+n]
    require(0 in slots and slots.get(0x10000, b"")[:4] == b"\xfa\xde\x0b\x01",
          "missing primary CodeDirectory or CMS")
    return start, slots


def signed_entitlements(executable):
    # codesign -d can emit a human-readable list. After codesign verifies the
    # application, read CSSLOT_ENTITLEMENTS from the signed Mach-O itself.
    _, slots = signature(arm64(executable))
    blob = slots.get(5, b"")
    require(blob[:4] == bytes.fromhex("fade7171"), "missing signed XML entitlements")
    return plistlib.loads(blob[8:])


def signatures(app, work):
    run("codesign", "--verify", "--deep", "--strict", app)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    ent = signed_entitlements((app / info["CFBundleExecutable"]).read_bytes())
    run("codesign", "-d", "--extract-certificates", app, cwd=work)
    leaf = (work / "codesign0").read_bytes()
    require(sha(leaf) == CERT, "signing leaf SHA-256")
    profile_path = app / "embedded.mobileprovision"
    signed = run(OPENSSL, "cms", "-verify", "-binary", "-inform", "DER",
                 "-in", profile_path, "-noverify")
    profile = plistlib.loads(run("security", "cms", "-D", "-i", profile_path))
    require(plistlib.loads(signed) == profile, "embedded CMS content")
    require(profile["Name"] == "Doner Liman App Store" and profile["UUID"].lower() == PROFILE
            and profile["TeamIdentifier"] == [TEAM] and "iOS" in profile["Platform"]
            and profile["DeveloperCertificates"] == [leaf], "profile identity and certificate")
    require(not profile.get("ProvisionsAllDevices") and "ProvisionedDevices" not in profile,
            "non-App Store profile")
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    require(profile["CreationDate"] <= now < profile["ExpirationDate"], "profile dates")
    for grants in (ent, profile["Entitlements"]):
        require(grants["application-identifier"] == APP_ID and
                grants["com.apple.developer.team-identifier"] == TEAM and
                not grants.get("get-task-allow") and grants.get("beta-reports-active") is True,
                "App Store entitlements")
    require(set(ent) <= {"application-identifier", "com.apple.developer.team-identifier",
                         "get-task-allow", "beta-reports-active", "keychain-access-groups"},
            "unexpected app entitlement")
    require(all(group == APP_ID for group in ent.get("keychain-access-groups", [])),
            "unexpected keychain access")
    return {"verified_deep_strict": True, "team": TEAM, "leaf_sha256": CERT, "entitlements": ent,
            "profile_uuid": PROFILE, "profile_name": profile["Name"], "profile_type": "App Store",
            "profile_sha256": sha(profile_path.read_bytes()),
            "expires_utc": profile["ExpirationDate"].isoformat() + "Z"}


def privacy(app):
    manifests = {}
    for file in sorted(app.rglob("*.xcprivacy")):
        obj = plistlib.loads(file.read_bytes())
        if file.parent == app:
            require(not any(obj.get(k) for k in ["NSPrivacyTracking", "NSPrivacyTrackingDomains",
                        "NSPrivacyCollectedDataTypes"]), "unexpected first-party collection")
        else:
            require(file.parent.name in {"GoogleMobileAdsPrivacy.bundle","UserMessagingPlatformPrivacy.bundle"}
                    and obj.get("NSPrivacyCollectedDataTypes"), "unrecognized privacy resource")
        apis = obj.get("NSPrivacyAccessedAPITypes", [])
        reasons = {row["NSPrivacyAccessedAPIType"].removeprefix("NSPrivacyAccessedAPICategory"):
                   row["NSPrivacyAccessedAPITypeReasons"] for row in apis}
        require(len(apis) == len(reasons), "duplicate privacy categories")
        manifests[file.relative_to(app).as_posix()] = reasons
    require(manifests.get("PrivacyInfo.xcprivacy")==REASONS and len(manifests)==3, "privacy reasons or vendor manifests")
    for vendor in ["GoogleMobileAds","UserMessagingPlatform"]:
        name = vendor+"Privacy.bundle/PrivacyInfo.xcprivacy"
        require(name in manifests,"missing "+vendor)
        manifests[name] = plistlib.loads((app/name).read_bytes())
    return manifests


def inspect(app, work):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleShortVersionString"] == "1.0.0"
            and info["CFBundleVersion"] == "12", "bundle ID or version")
    require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"] and sorted(info["UIDeviceFamily"]) == [1, 2],
            "expected iPhone/iPad device app")
    for suffix in ("", "~ipad"):
        require(info["UISupportedInterfaceOrientations"+suffix] == ["UIInterfaceOrientationPortrait"],
                "orientation")
    require(not any("UsageDescription" in key for key in info), "unexpected permission prompt")
    require((app / "Assets.car").stat().st_size > 0 and
            info["CFBundleIcons"]["CFBundlePrimaryIcon"].get("CFBundleIconName"), "compiled app icon")
    from ad_settings import verify_export
    channel = verify_export(info, "device")
    require(info.get("GADDelayAppMeasurementInit") and len(info["SKAdNetworkItems"])>=50, "consent gate and SKAdNetwork")
    fallback = os.environ.get("FALLBACK_SDK")=="true"
    require(info["DTSDKName"]==("iphoneos26.5" if fallback else "iphoneos27.2") and
            info["DTXcode"].startswith("26" if fallback else "27"), "SDK or toolchain")
    binary = (app/info["CFBundleExecutable"]).read_bytes()
    for symbol in (b'DLStore',b'DLBridge',b'GADMobileAds',b'UMPConsentInformation',b'StoreKit',b'DL9_EVENT'):
        require(symbol in binary, 'missing native component')
    require(b"StoreKitTest.framework" not in binary and b"DL_PRICE_REVIEW" not in binary, "test code in distribution")
    frameworks = [f.name for f in app.rglob("*.framework")]
    require(not frameworks, "unexpected embedded plugin framework")
    packs = list(app.rglob("*.pck"))
    require(len(packs) == 1, "expected one game pack")
    return {"bundle_id": BUNDLE, "version": "1.0.0", "build": 12, "sdk": info["DTSDKName"],
            "xcode": info["DTXcodeBuild"], "device_families": [1, 2], "orientation": "portrait",
            "app_icon": info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"],
            "storekit":2,"adChannel":channel,"demoUnitsOnly":channel!="production","ump":True,
            "permission_descriptions": [], "embedded_frameworks": frameworks,
            "privacy": privacy(app), "pck": audit_pck(packs[0]), "signing": signatures(app, work)}


def archive_privacy(exported, out, ipa_manifests):
    """Compare the original Xcode archive with the exported IPA. No publisher IDs in output."""
    archive = Path(os.environ["WORK"]) / "DonerLiman.xcarchive"
    apps = list((archive/"Products/Applications").glob("*.app"))
    require(len(apps)==1, "one app in Xcode archive")
    app = apps[0]
    manifests = privacy(app)
    require(manifests==exported["privacy"],"archive and export disagree on data declarations")
    raw = {f.relative_to(app).as_posix():plistlib.loads(f.read_bytes()) for f in app.rglob("*.xcprivacy")}
    require(raw==ipa_manifests,"archive privacy manifests do not match exported IPA")
    info = plistlib.loads((app/"Info.plist").read_bytes())
    access = {}
    collected = {}
    for name, manifest in raw.items():
        for row in manifest.get("NSPrivacyAccessedAPITypes", []):
            cat=row["NSPrivacyAccessedAPIType"].removeprefix("NSPrivacyAccessedAPICategory")
            access.setdefault(cat,{})[name]=row["NSPrivacyAccessedAPITypeReasons"]
        for row in manifest.get("NSPrivacyCollectedDataTypes", []):
            cat=row["NSPrivacyCollectedDataType"].removeprefix("NSPrivacyCollectedDataType")
            collected.setdefault(cat,{})[name]=dict(
                linked=row["NSPrivacyCollectedDataTypeLinked"], tracking=row["NSPrivacyCollectedDataTypeTracking"],
                purposes=[v.removeprefix("NSPrivacyCollectedDataTypePurpose")
                          for v in row["NSPrivacyCollectedDataTypePurposes"]])
    help_text = subprocess.run(["xcodebuild","-help"],capture_output=True,text=True)
    cli = [l.strip() for l in (help_text.stdout+help_text.stderr).splitlines() if "privacy" in l.lower()]
    report = dict(source=os.environ["GITHUB_SHA"],ipa=exported["ipa_sha256"],sdk=info["DTSDKName"],
        xcode=info["DTXcodeBuild"],archive="DonerLiman.xcarchive/Products/Applications/DonerLiman.app",
        method="Xcode archive manifest aggregation by CI; not an Organizer PDF or network trace",
        xcodebuildPrivacyOptions=cli,channel=exported["adChannel"],matchesIPA=True,
        usageDescription="NSUserTrackingUsageDescription" in info,
        skAdNetworks=len(info["SKAdNetworkItems"]), measurementDelayed=info["GADDelayAppMeasurementInit"],
        manifests=raw, reasons=access, collected=collected)
    (out/"archive-privacy.json").write_text(json.dumps(report,indent=2)+"\n")


def main(ipa, out):
    ipa = ipa.resolve()
    with zipfile.ZipFile(ipa) as archive:
        names = set()
        for item in archive.infolist():
            name = item.filename
            require(not PurePosixPath(name).is_absolute() and ".." not in PurePosixPath(name).parts
                    and not stat.S_ISLNK(item.external_attr >> 16) and name not in names
                    and not FORBIDDEN.search(name), "unsafe or unexpected IPA entry")
            names.add(name)
            require(not KEY_HEADER.search(archive.read(item)), "private key in IPA")
    with tempfile.TemporaryDirectory(prefix="liman-audit-") as tmp:
        work = Path(tmp).resolve()
        run("ditto", "-x", "-k", ipa, work / "unpacked")
        apps = list((work / "unpacked/Payload").glob("*.app"))
        require(len(apps) == 1, "IPA app count")
        report = inspect(apps[0], work)
        ipa_manifests = {f.relative_to(apps[0]).as_posix():plistlib.loads(f.read_bytes())
                         for f in apps[0].rglob("*.xcprivacy")}
    report.update(passed=True, ipa_sha256=sha(ipa.read_bytes()))
    out.parent.mkdir(parents=True, exist_ok=True)
    if os.environ.get("GITHUB_ACTIONS") == "true":
        archive_privacy(report,out.parent,ipa_manifests)
    out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("Verified App Store IPA", report["ipa_sha256"])


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))

