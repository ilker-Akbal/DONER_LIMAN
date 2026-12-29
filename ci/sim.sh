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
  dev="$sdk/Developer/Library/Frameworks"
  platform="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer/Library/Frameworks"
  # Simulator SDKs may ship only a link stub. The matching binary then comes
  # from the iOS runtime, just as in the preceding XCTest target.
  testkit=""
  for dir in "$dev" "$platform"; do
    if [[ -d "$dir/StoreKitTest.framework" ]]; then
      ls -1 "$dir/StoreKitTest.framework"
      if [[ -f "$dir/StoreKitTest.framework/StoreKitTest" ]]; then
        testkit="$dir/StoreKitTest.framework"
      fi
    fi
  done
  extra=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DL_REVIEW'
         'ENABLE_TESTING_SEARCH_PATHS=YES'
         "FRAMEWORK_SEARCH_PATHS=\$(inherited) $dev $platform"
         "LD_RUNPATH_SEARCH_PATHS=\$(inherited) @executable_path/Frameworks /Developer/Library/Frameworks $platform $platform/../PrivateFrameworks $platform/../../usr/lib")
fi
xcodebuild -project "$WORK/sim/DonerLiman.xcodeproj" -scheme DonerLiman \
  -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK/sim-data" CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" ARCHS="$arch" ${extra[@]+"${extra[@]}"} build > "$OUT/sim-build.log" 2>&1 || { tail -45 "$OUT/sim-build.log"; exit 1; }
app="$WORK/sim-data/Build/Products/Release-iphonesimulator/DonerLiman.app"
if [[ "${REVIEW_SESSION:-false}" == true ]]; then
  mkdir -p "$app/Frameworks"
  if [[ -n "$testkit" ]]; then
    ditto "$testkit" "$app/Frameworks/StoreKitTest.framework"
  fi
  # StoreKitTest from the iOS 18 runtime links @rpath/XCTest. simctl launch
  # lacks the framework paths injected by xcodebuild test. Keep the runtime
  # dependencies in this disposable simulator only, never the uploaded ZIP.
  support="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer"
  for part in "$support"/Library/{Frameworks,PrivateFrameworks}/XC*.framework \
              "$support"/Library/{Frameworks,PrivateFrameworks}/Testing.framework \
              "$support"/usr/lib/libXCTest*.dylib; do
    [[ -e "$part" ]] || continue
    ditto "$part" "$app/Frameworks/$(basename "$part")"
  done
  test -f "$app/Frameworks/XCTest.framework/XCTest" || { echo 'Missing iOS XCTest runtime'; exit 1; }
  xcrun lipo "$app/Frameworks/XCTest.framework/XCTest" -verify_arch "$arch"
  cp ci/ios/DLProducts.storekit "$app/DLProducts.storekit"
  xcrun otool -L "$app/DonerLiman" > "$OUT/test-frameworks.txt"
  xcrun otool -L "$app/Frameworks/XCTest.framework/XCTest" >> "$OUT/test-frameworks.txt"
  ls -1 "$app/Frameworks" >> "$OUT/test-frameworks.txt"
  grep 'StoreKitTest.framework' "$OUT/test-frameworks.txt" || { echo 'Review target did not link StoreKitTest'; exit 1; }
fi
xcrun lipo "$app/DonerLiman" -verify_arch "$arch"
xcrun vtool -show-build "$app/DonerLiman" > "$OUT/sim-platform.txt"
grep -q IOSSIMULATOR "$OUT/sim-platform.txt"
if [[ "${REVIEW_SESSION:-false}" == true ]]; then exit 0; fi
ditto -c -k --keepParent "$app" "$OUT/DonerLiman-Simulator.zip"
shasum -a 256 "$OUT/DonerLiman-Simulator.zip" | cut -d " " -f1 > "$OUT/simulator.sha256"
