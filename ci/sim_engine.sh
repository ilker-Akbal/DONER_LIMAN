#!/bin/bash
# Build the offline QA engine for the native simulator CPU in the disposable export.
set -euo pipefail
SRC="$WORK/godot-4.7.2"
ENGINE=ed1daf0bf001b61586d9930840f2f1394092c079
lib="$WORK/sim/DonerLiman.xcframework/ios-arm64_x86_64-simulator/libgodot.a"
arch=$(uname -m)
[[ "$arch" == arm64 || "$arch" == x86_64 ]]
orig=$(xcrun lipo -archs "$lib")
echo "Shipped simulator architectures: $orig" | tee "$OUT/engine.log"
[[ "$orig" == x86_64 ]]
echo "70eb90ffd6dc850d3724a81e73368476cdcf5f8a98735f8306f20dbfd0951b5b  $lib" | shasum -a 256 -c
mkdir -p "$SRC" "$WORK/scons"
cd "$WORK"
curl -fsSL --retry 3 "https://codeload.github.com/godotengine/godot/tar.gz/$ENGINE" -o source.tar.gz
echo "e607e9985e1c201bc9cdc1aec8a120f0c3f53b9603f1f828e2b748534a2471ef  source.tar.gz" | shasum -a 256 -c
tar -xzf source.tar.gz --strip-components=1 -C "$SRC"
python3 "$GITHUB_WORKSPACE/ci/sim_offline.py" "$SRC"
curl -fsSL --retry 3 'https://files.pythonhosted.org/packages/ce/bf/931fb9fbb87234c32b8b1b1c15fba23472a10777c12043336675633809a7/scons-4.10.1-py3-none-any.whl' -o scons.whl
echo 'bd9d1c52f908d874eba92a8c0c0a8dcf2ed9f3b88ab956d0fce1da479c4e7126  scons.whl' | shasum -a 256 -c
unzip -q scons.whl -d scons
python_arch=arm64
if [[ "$arch" == x86_64 ]]; then python_arch=x64; fi
py="$RUNNER_TOOL_CACHE/Python/3.12.10/$python_arch/bin/python3"
if [[ ! -x "$py" ]]; then py=/usr/bin/python3; fi
export PYTHONPATH="$WORK/scons"
export GODOT_VERSION_STATUS=stable
export BUILD_NAME=limansim
cd "$SRC"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
jobs=$(sysctl -n hw.logicalcpu)
echo "Godot 4.7.2 $ENGINE / simulator=$arch / $jobs jobs" | tee -a "$OUT/engine.log"
"$py" --version | tee -a "$OUT/engine.log"
"$py" -m SCons --version | tee -a "$OUT/engine.log"
# GDScript, the GLES3 driver, text, fonts, image codecs and 2D features used
# by this title. The App Store target keeps the original release template.
args=(platform=ios target=template_release arch="$arch" simulator=yes
  "APPLE_SDK_PATH=$sdk" "APPLE_TOOLCHAIN_PATH=$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain"
  opengl3=yes metal=no vulkan=no lto=none optimize=none debug_symbols=no
  disable_3d=yes modules_enabled_by_default=no module_gdscript_enabled=yes
  module_freetype_enabled=yes module_text_server_adv_enabled=yes module_webp_enabled=yes
  module_regex_enabled=yes module_godot_physics_2d_enabled=yes module_mbedtls_enabled=yes
  module_jpg_enabled=yes module_svg_enabled=yes module_msdfgen_enabled=yes
  module_navigation_2d_enabled=yes)
"$py" -m SCons -j"$jobs" "${args[@]}" 2>&1 | tee -a "$OUT/engine.log" |
    awk 'NR % 100 == 0 || /error:|scons:|Building for platform/ { print; fflush() }' ||
    { tail -55 "$OUT/engine.log"; exit 1; }
native="bin/libgodot.ios.template_release.$arch.simulator.a"
xcrun lipo "$native" -verify_arch "$arch"
if [[ "$arch" == arm64 ]]; then
  xcrun lipo -create "$lib" "$native" -output "$WORK/universal.a"
  native="$WORK/universal.a"
fi
cp "$native" "$lib"
python3 "$GITHUB_WORKSPACE/ci/apple_arch.py" "$WORK/sim" "$OUT"
