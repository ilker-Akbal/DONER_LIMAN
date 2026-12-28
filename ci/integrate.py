"""Build the pinned vendor slices into the disposable Xcode project only.
Sources of hashes: Google's two official SwiftPM Package.swift files.
No production ad unit ID is accepted by this TestFlight target.
"""
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import shutil
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parent / "ios"
SDKS = {
    "GoogleMobileAds": ("googlemobileadsios-spm-13.13.0", "9721b8258709181c07ccb886f1acb60d2675e56992f70ef0780161ef2cee555b"),
    "UserMessagingPlatform": ("googleusermessagingplatformios-spm-3.1.0", "90fe6bf3b0f4ce0d0199628c0871de58b6f673375148b98d52348aecc86db231"),
}
# https://developers.google.com/admob/ios/test-ads
DEMO = 'ca-app-pub-3940256099942544/'
UNITS = dict(banner=DEMO+'2435281174', transition=DEMO+'4411468910',
             **dict.fromkeys(['gems', 'gold', 'undo', 'compass', 'rescue'], DEMO+'1712485313'))


def insert(project, name, kind, section):
    fid = hashlib.sha256(name.encode()).hexdigest()[:24].upper()
    bid = hashlib.sha256((name + ' build').encode()).hexdigest()[:24].upper()
    assert fid not in project and bid not in project
    files = '/* Begin PBXFileReference section */'
    builds = '/* Begin PBXBuildFile section */'
    assert files in project and builds in project
    project = project.replace(files, files + '\n\t\t' + fid + ' = {isa = PBXFileReference; lastKnownFileType = '
                              + kind + '; path = "' + name + '"; sourceTree = SOURCE_ROOT; };')
    project = project.replace(builds, builds + '\n\t\t' + bid + ' = {isa = PBXBuildFile; fileRef = ' + fid + '; };')
    pos = project.index('files = (', project.index('isa = PBX'+section+'BuildPhase;')) + len('files = (')
    return project[:pos] + '\n\t\t\t\t' + bid + ',' + project[pos:]


def install(base, meta, out, archive=None):
    sim = base.name == 'sim'
    selection = 'ios-arm64_x86_64-simulator' if sim else 'ios-arm64'
    path = base/'DonerLiman.xcodeproj/project.pbxproj'
    project = path.read_text()
    for name, kind in [('DLStore.swift','sourcecode.swift'), ('DLBridge.m','sourcecode.c.objc')]:
        shutil.copyfile(ROOT/name, base/name)
        project = insert(project,name,kind,'Sources')
    summary = {}
    for framework,(dist,digest) in SDKS.items():
        url = f'https://dl.google.com/googleadmobadssdk/{digest[:16]}/{dist}.zip'
        data = (archive[framework].read_bytes() if archive else urllib.request.urlopen(url,timeout=120).read())
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Unexpected SDK digest')
        prefix = f'{framework}.xcframework/{selection}/'
        with zipfile.ZipFile(io.BytesIO(data)) as pack:
            for member in pack.namelist():
                if not member.startswith(prefix) or member.endswith('/'):
                    continue
                target = (base/'SDK'/member[len(prefix):]).resolve()
                assert (base/'SDK').resolve() in target.parents
                target.parent.mkdir(parents=True,exist_ok=True)
                target.write_bytes(pack.read(member))
        sdk = base/'SDK'/(framework+'.framework')
        assert (sdk/framework).is_file()
        # Both products are static. Preserve each original privacy manifest
        # as a separate vendor resource bundle, never replace the app's.
        bundle = base/(framework+'Privacy.bundle')
        bundle.mkdir()
        shutil.copyfile(sdk/'PrivacyInfo.xcprivacy',bundle/'PrivacyInfo.xcprivacy')
        (bundle/'Info.plist').write_bytes(plistlib.dumps({
            "CFBundleName":framework+"Privacy","CFBundlePackageType":"BNDL",
            "CFBundleIdentifier":"com.donerliman.oyun."+framework+"Privacy","CFBundleVersion":"1",
            "CFBundleShortVersionString":"1.0.0"}))
        project = insert(project,bundle.name,'wrapper.plug-in','Resources')
        summary[framework] = dict(version=dist, sha256=digest, manifest=hashlib.sha256((sdk/'PrivacyInfo.xcprivacy').read_bytes()).hexdigest())
    frameworks = ('GoogleMobileAds UserMessagingPlatform AdSupport AudioToolbox AVFoundation CFNetwork '
                  'CoreGraphics CoreMedia CoreTelephony CoreVideo Foundation JavaScriptCore MediaPlayer '
                  'MessageUI MobileCoreServices Network QuartzCore SafariServices Security StoreKit '
                  'SystemConfiguration UIKit WebKit').split()
    flags = '-ObjC -lsqlite3 -lz -lc++ -F$(PROJECT_DIR)/SDK ' + ' '.join('-framework '+f for f in frameworks)
    project, count = re.subn(r'OTHER_LDFLAGS = "([^"]*)";',lambda m:'OTHER_LDFLAGS = "' + m[1] + ' ' + flags + '";',project)
    assert count >= 2
    project = project.replace('"FRAMEWORK_SEARCH_PATHS[arch=*]" = (','"FRAMEWORK_SEARCH_PATHS[arch=*]" = (\n\t\t\t\t\t"$(PROJECT_DIR)/SDK",')
    # The template drops its optional Swift dummy if there are no .gdip plugins.
    project = re.sub(r'^\s*SWIFT_OBJC_BRIDGING_HEADER = .*dummy.h.*;$','',project,flags=re.M)
    project = re.sub(r'^\s*SWIFT_VERSION = .*;$','',project,flags=re.M)
    project = project.replace('buildSettings = {','buildSettings = {\n\t\t\t\tSWIFT_VERSION = 5.0;')
    path.write_text(project)
    (out/f'sdk-{base.name}.json').write_text(json.dumps(summary,indent=2))
    ids = json.loads((ROOT/'skadnetwork.json').read_text())
    assert 'cstr6suwn9.skadnetwork' in ids and len(set(ids))==len(ids)
    # These gates only open after matching the actual ASC catalog and
    # receiving the publisher's AdMob/UMP audience configuration.
    meta.update(GADApplicationIdentifier="ca-app-pub-3940256099942544~1458002511",
                GADDelayAppMeasurementInit=True, DLTestAdUnits=UNITS,
                DLVerifiedCatalog=False, DLTestAdsEnabled=False,
                SKAdNetworkItems=[dict(SKAdNetworkIdentifier=i) for i in ids])
    if not sim and not (meta["DLVerifiedCatalog"] and meta["DLTestAdsEnabled"]):
        raise RuntimeError("Distribution is disabled until the publisher confirms the product and consent setup")
