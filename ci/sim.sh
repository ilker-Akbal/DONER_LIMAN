#!/bin/bash
set -euo pipefail
cat ci/offline.cpp >> "$WORK/sim/DonerLiman/dummy.cpp"
xcodebuild -project "$WORK/sim/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/sim-data" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" ARCHS=arm64 build > "$OUT/sim-build.log" 2>&1 || { tail -45 "$OUT/sim-build.log"; exit 1; }
app="$WORK/sim-data/Build/Products/Release-iphonesimulator/DonerLiman.app"
ditto -c -k --keepParent "$app" "$OUT/DonerLiman-Simulator.zip"
python3 ci/simulator.py "$app" "$OUT"
