#!/bin/bash
# Only this step receives the private inputs. Never enable shell tracing.
set -euo pipefail
set +x
umask 077
tmp=$(mktemp -d "$RUNNER_TEMP/doner-sign.XXXXXXXX")
keychain="$tmp/doner.keychain-db"
profileDir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
uuid=4f670edd-7932-4744-b626-3cca937fada6
installed="$profileDir/$uuid.mobileprovision"
old=$(security default-keychain -d user | tr -d '" ' )
[[ ! -e "$installed" ]]
cleanup() {
  set +e
  security list-keychains -d user -s "$old"
  security delete-keychain "$keychain" >/dev/null 2>&1
  rm -f "$installed" "$tmp/input.p12" "$tmp/doner.keychain-db" "$tmp/ExportOptions.plist"
  rmdir "$tmp" 2>/dev/null || true
}
trap cleanup EXIT
mkdir -p "$profileDir"
: "${PROFILE_B64:?missing profile}" "${P12_B64:?missing distribution key}" "${P12_PASS:?missing passphrase}"
printf %s "$PROFILE_B64" | /usr/bin/base64 -D > "$installed"
printf %s "$P12_B64" | /usr/bin/base64 -D > "$tmp/input.p12"
unset PROFILE_B64 P12_B64
kcpass=$(openssl rand -hex 24)
security create-keychain -p "$kcpass" "$keychain"
security set-keychain-settings -lut 1800 "$keychain"
security unlock-keychain -p "$kcpass" "$keychain"
security list-keychains -d user -s "$keychain" "$old"
security import "$tmp/input.p12" -k "$keychain" -P "$P12_PASS" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
unset P12_PASS
rm -f "$tmp/input.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpass" "$keychain" >/dev/null
unset kcpass
security find-identity -v -p codesigning "$keychain" | grep 'Apple Distribution:' | grep -q '4WNJT722WH'
security cms -D -i "$installed" | python3 -c '
import hashlib, plistlib, sys
p=plistlib.load(sys.stdin.buffer) if sys.stdin.seekable() else plistlib.loads(sys.stdin.buffer.read())
assert p["UUID"]=="4f670edd-7932-4744-b626-3cca937fada6"
assert p["Entitlements"]["application-identifier"]=="4WNJT722WH.com.donerliman.oyun"
assert hashlib.sha256(p["DeveloperCertificates"][0]).hexdigest()=="9ce56284e011bddf99a87baf36365e18066b105a5fa0d2b4da9ff9ca43770f90"
'
python3 - "$tmp/ExportOptions.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1],"wb") as f:
    plistlib.dump(dict(method="app-store-connect",destination="export",teamID="4WNJT722WH",
        signingStyle="manual",signingCertificate="Apple Distribution",stripSwiftSymbols=True,
        manageAppVersionAndBuildNumber=False,uploadSymbols=False,
        provisioningProfiles={"com.donerliman.oyun":"Doner Liman App Store"}),f)
PY
echo "Archiving release for iPhoneOS"
xcodebuild -project "$WORK/device/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -destination 'generic/platform=iOS' -archivePath "$WORK/DonerLiman.xcarchive" \
  -derivedDataPath "$WORK/device-data" archive > "$OUT/archive.log" 2>&1 || { tail -50 "$OUT/archive.log"; exit 1; }
xcodebuild -exportArchive -archivePath "$WORK/DonerLiman.xcarchive" \
  -exportOptionsPlist "$tmp/ExportOptions.plist" -exportPath "$WORK/export" > "$OUT/ipa-export.log" 2>&1 || { tail -30 "$OUT/ipa-export.log"; exit 1; }
cp "$WORK/export/DonerLiman.ipa" "$OUT/DonerLiman.ipa"
