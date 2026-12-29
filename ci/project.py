"""Validate the exported Xcode source before starting a build."""
from integrate import install
import json, plistlib, re, struct, sys
from pathlib import Path

base, out = (Path(p) for p in sys.argv[1:])
target = base.name
app = base/'DonerLiman'
pbx = (base/'DonerLiman.xcodeproj/project.pbxproj').read_text()
# Resolve the target from the generated project. The 4.7.2 shared scheme
# contains a stale blueprint ID on all four build references.
targets = re.findall(r'([0-9A-F]{24}) /\* DonerLiman \*/ = \{\s*isa = PBXNativeTarget;',pbx)
assert len(targets)==1
scheme = base/'DonerLiman.xcodeproj/xcshareddata/xcschemes/DonerLiman.xcscheme'
text, n = re.subn(r'BlueprintIdentifier\s*=\s*"[0-9A-F]{24}"',
                  'BlueprintIdentifier = "'+targets[0]+'"',scheme.read_text())
assert n==4
scheme.write_text(text)
for setting in ['MARKETING_VERSION = 1.0.0;', 'CURRENT_PROJECT_VERSION = 10;',
                'PROVISIONING_PROFILE_SPECIFIER = "Doner Liman App Store";',
                'DEVELOPMENT_TEAM = 4WNJT722WH;', 'PRODUCT_BUNDLE_IDENTIFIER = com.donerliman.oyun;',
                'IPHONEOS_DEPLOYMENT_TARGET = 15.0;', 'PrivacyInfo.xcprivacy in Resources']:
    assert setting in pbx, setting
pck = (base/'DonerLiman.pck').read_bytes()
assert b'native_bridge.gd' not in pck
assert (b'ios_scenario.gd' in pck) == (target == 'sim')
manifest = plistlib.loads((base/'PrivacyInfo.xcprivacy').read_bytes())
assert not manifest['NSPrivacyTracking'] and not manifest.get('NSPrivacyCollectedDataTypes')
assert {i["NSPrivacyAccessedAPIType"].split("Category")[-1]:i["NSPrivacyAccessedAPITypeReasons"]
        for i in manifest["NSPrivacyAccessedAPITypes"]} == {
            'FileTimestamp':['C617.1'],'SystemBootTime':['35F9.1'],'DiskSpace':['E174.1']}
info = app/'DonerLiman-Info.plist'
meta = plistlib.loads(info.read_bytes())
# Godot includes three empty placeholders even when no such module is linked.
for key in ('NSCameraUsageDescription','NSPhotoLibraryUsageDescription','NSMicrophoneUsageDescription'):
    assert not meta.pop(key, None)
assert not any(k.endswith('UsageDescription') for k in meta)
for key in ('CFBundleIcons','CFBundleIcons~ipad'):
    if meta.get(key)=={}:
        del meta[key]  # actool supplies the compiled asset catalog entries.
for key in ('UISupportedInterfaceOrientations','UISupportedInterfaceOrientations~ipad'):
    assert meta[key] == ['UIInterfaceOrientationPortrait']
channel = install(base, meta, out)
info.write_bytes(plistlib.dumps(meta))
icon = app/'Images.xcassets/AppIcon.appiconset/Icon-1024.png'
assert struct.unpack('>II',icon.read_bytes()[16:24]) == (1024,1024)
print('Verified', target, 'Xcode project, identity, orientation, icon, privacy and isolation')
(out/f'project-{target}.json').write_text(json.dumps(
    {'target':target,'privacy':manifest,'orientation':'portrait','appIcon':icon.name,
     'permissionPrompts':[], 'testHarness':target=='sim','nativeBridge':True,
     'adChannel':channel,'testAdUnitsOnly':channel!='production'}, indent=2))
