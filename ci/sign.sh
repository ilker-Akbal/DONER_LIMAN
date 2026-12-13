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
  rm -f "$installed" "$tmp/import.p12" "$tmp/leaf-id" "$tmp/WWDR.cer" "$tmp/doner.keychain-db" "$tmp/ExportOptions.plist"
  rmdir "$tmp" 2>/dev/null || true
}
trap cleanup EXIT
mkdir -p "$profileDir"
: "${PROFILE_B64:?missing profile}" "${P12_B64:?missing distribution key}" "${P12_PASS:?missing passphrase}"
kcpass=$(openssl rand -hex 24)
security create-keychain -p "$kcpass" "$keychain"
security set-keychain-settings -lut 1800 "$keychain"
security unlock-keychain -p "$kcpass" "$keychain"
security list-keychains -d user -s "$keychain" "$old"
python3 -B ci/import_identity.py "$keychain" "$installed"
unset P12_PASS P12_B64 PROFILE_B64
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpass" "$keychain" >/dev/null
unset kcpass
match_identity() {
  security find-identity -v -p codesigning "$keychain" | grep -F "$(cat "$tmp/leaf-id")" | grep 'Apple Distribution:' | grep -F '4WNJT722WH' >/dev/null
}
if ! match_identity; then
  # Some runner images omit the public WWDR G3 intermediate.
  curl -fsSL --retry 3 https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer -o "$tmp/WWDR.cer"
  echo "dcf21878c77f4198e4b4614f03d696d89c66c66008d4244e1b99161aac91601f  $tmp/WWDR.cer" | shasum -a 256 -c
  security add-certificates -k "$keychain" "$tmp/WWDR.cer"
  match_identity || { echo 'Distribution identity is not trusted'; exit 1; }
fi
echo "Verified Apple Distribution identity and keychain trust"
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
  CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=4WNJT722WH "CODE_SIGN_IDENTITY=Apple Distribution" \
  "PROVISIONING_PROFILE_SPECIFIER=Doner Liman App Store" \
  -derivedDataPath "$WORK/device-data" archive > "$OUT/archive.log" 2>&1 || { tail -50 "$OUT/archive.log"; exit 1; }
xcodebuild -exportArchive -archivePath "$WORK/DonerLiman.xcarchive" \
  -exportOptionsPlist "$tmp/ExportOptions.plist" -exportPath "$WORK/export" > "$OUT/ipa-export.log" 2>&1 || { tail -30 "$OUT/ipa-export.log"; exit 1; }
ipa=("$WORK/export/"*.ipa)
[[ ${#ipa[@]} -eq 1 && -f "${ipa[0]}" ]]
cp "${ipa[0]}" "$OUT/DonerLiman.ipa"
