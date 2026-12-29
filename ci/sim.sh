#!/bin/bash
set -euo pipefail
arch="$(uname -m)"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
triple="$arch-apple-ios15.0-simulator"
xcrun swiftc -typecheck -swift-version 5 -target "$triple" -sdk "$sdk" ci/ios/DLStore.swift
xcrun clang -fsyntax-only -fobjc-arc -fmodules -target "$triple" -isysroot "$sdk" -F"$WORK/sim/SDK" ci/ios/DLBridge.m
if [[ "${FAST_INTEL:-false}" == true ]]; then
  [[ "$arch" == x86_64 ]]
  lib="$WORK/sim/DonerLiman.xcframework/ios-arm64_x86_64-simulator/libgodot.a"
  echo "70eb90ffd6dc850d3724a81e73368476cdcf5f8a98735f8306f20dbfd0951b5b  $lib" | shasum -a 256 -c
  python3 ci/apple_arch.py "$WORK/sim" "$OUT"
else
  bash ci/sim_engine.sh
fi
extra=()
if [[ "${REVIEW_SESSION:-false}" == true ]]; then
  dev="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer/Library/Frameworks"
  testkit="$dev/StoreKitTest.framework"
  test -f "$testkit/StoreKitTest"
  extra=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DL_REVIEW'
         "OTHER_SWIFT_FLAGS=\$(inherited) -F$dev"
         'LD_RUNPATH_SEARCH_PATHS=$(inherited) @executable_path/Frameworks')
fi
xcodebuild -project "$WORK/sim/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/sim-data" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" ARCHS="$arch" ${extra[@]+"${extra[@]}"} build > "$OUT/sim-build.log" 2>&1 || { tail -45 "$OUT/sim-build.log"; exit 1; }
app="$WORK/sim-data/Build/Products/Release-iphonesimulator/DonerLiman.app"
if [[ "${REVIEW_SESSION:-false}" == true ]]; then
  mkdir -p "$app/Frameworks"
  ditto "$testkit" "$app/Frameworks/StoreKitTest.framework"
  cp ci/ios/DLProducts.storekit "$app/DLProducts.storekit"
  xcrun otool -L "$app/DonerLiman" > "$OUT/test-frameworks.txt"
  grep -q 'StoreKitTest.framework' "$OUT/test-frameworks.txt"
fi
xcrun lipo "$app/DonerLiman" -verify_arch "$arch"
xcrun vtool -show-build "$app/DonerLiman" > "$OUT/sim-platform.txt"
grep -q IOSSIMULATOR "$OUT/sim-platform.txt"
if [[ "${REVIEW_SESSION:-false}" == true ]]; then exit 0; fi
ditto -c -k --keepParent "$app" "$OUT/DonerLiman-Simulator.zip"
shasum -a 256 "$OUT/DonerLiman-Simulator.zip" | cut -d " " -f1 > "$OUT/simulator.sha256"
