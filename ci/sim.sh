#!/bin/bash
set -euo pipefail
bash ci/sim_engine.sh
cat ci/offline.cpp >> "$WORK/sim/DonerLiman/dummy.cpp"
xcodebuild -project "$WORK/sim/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/sim-data" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" ARCHS=arm64 build > "$OUT/sim-build.log" 2>&1 || { tail -45 "$OUT/sim-build.log"; exit 1; }
app="$WORK/sim-data/Build/Products/Release-iphonesimulator/DonerLiman.app"
xcrun lipo "$app/DonerLiman" -verify_arch arm64
xcrun vtool -show-build "$app/DonerLiman" > "$OUT/sim-platform.txt"
grep -q IOSSIMULATOR "$OUT/sim-platform.txt"
ditto -c -k --keepParent "$app" "$OUT/DonerLiman-Simulator.zip"
python3 ci/simulator.py "$app" "$OUT"
