#!/bin/bash
set -euo pipefail
arch="$(uname -m)"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
triple="$arch-apple-ios15.0-simulator"
xcrun swiftc -typecheck -swift-version 5 -target "$triple" -sdk "$sdk" ci/ios/DLStore.swift
xcrun clang -fsyntax-only -fobjc-arc -fmodules -target "$triple" -isysroot "$sdk" -F"$WORK/sim/SDK" ci/ios/DLBridge.m
bash ci/sim_engine.sh
xcodebuild -project "$WORK/sim/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/sim-data" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" ARCHS="$arch" build > "$OUT/sim-build.log" 2>&1 || { tail -45 "$OUT/sim-build.log"; exit 1; }
app="$WORK/sim-data/Build/Products/Release-iphonesimulator/DonerLiman.app"
xcrun lipo "$app/DonerLiman" -verify_arch "$arch"
xcrun vtool -show-build "$app/DonerLiman" > "$OUT/sim-platform.txt"
grep -q IOSSIMULATOR "$OUT/sim-platform.txt"
ditto -c -k --keepParent "$app" "$OUT/DonerLiman-Simulator.zip"
shasum -a 256 "$OUT/DonerLiman-Simulator.zip" | cut -d " " -f1 > "$OUT/simulator.sha256"
