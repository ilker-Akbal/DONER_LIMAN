#!/bin/bash
set -euo pipefail
mkdir -p "$OUT" "$WORK"/{sim,device}
{
  sw_vers
  uname -m
  xcodebuild -version
  xcrun --sdk iphoneos --show-sdk-version
  xcrun --sdk iphonesimulator --show-sdk-version
  python3 --version
  echo "$GITHUB_SHA"
  echo "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
} | tee "$OUT/toolchain.txt"
[[ "$(uname -m)" == "${EXPORT_HOST_ARCH:-${SIM_ARCH:-arm64}}" ]]
sdk=27.2
if [[ "${FALLBACK_SDK:-false}" == true && "$1" == device ]]; then sdk=26.5; fi
if [[ "${FAST_INTEL:-false}" == true && "$1" == sim ]]; then sdk=26.5; fi
toolchain=$sdk
if [[ "${REVIEW_SESSION:-false}" == true ]]; then
  [[ "$1" == sim && "${FAST_INTEL:-false}" == true && -z "${DL_PUBLISHER_FILE:-}" ]]
  sdk=18.5
  toolchain=16.4
fi
if [[ "${FALLBACK_SDK:-false}" == true && "$1" == device ]]; then toolchain=26.6; fi
[[ "$(xcodebuild -version | head -1)" == "Xcode $toolchain" ]]
[[ "$(xcrun --sdk iphoneos --show-sdk-version)" == "$sdk" ]]
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]
git diff --exit-code
cd "$WORK"
base=https://github.com/godotengine/godot-builds/releases/download/4.7.2-stable/Godot_v4.7.2-stable
curl -fsSL --retry 3 "$base"_macos.universal.zip -o editor.zip
curl -fsSL --retry 3 "$base"_export_templates.tpz -o templates.tpz
shasum -a 256 -c <<'HASH'
c58a24e31d720be9d62f60cb5627c4e695fb72f21b0cfe1bc9ccaa9a3b3ba63e  editor.zip
f298490b8d44d934be425a5a65a51bf15f422428b229a06a6e11d9ffea248011  templates.tpz
HASH
ditto -xk editor.zip .
templates="$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable"
mkdir -p "$templates"
unzip -p templates.tpz templates/ios.zip > "$templates/ios.zip"
echo "fd3280d10dc75356dded006f6f8813f40a5aebd32d128592b781256d8ffbdff4  $templates/ios.zip" | shasum -a 256 -c
editor="$WORK/Godot.app/Contents/MacOS/Godot"
"$editor" --version | tee -a "$OUT/toolchain.txt"
grep -q '4.7.2.stable.official.ed1daf0bf' "$OUT/toolchain.txt"
target="${1:?target required}"
[[ "$target" == sim || "$target" == device ]]
export_project() {
  src="$WORK/src-$target"
  mkdir "$src"
  git -C "$GITHUB_WORKSPACE" archive "$GITHUB_SHA" project.godot export_presets.cfg main.gd main.gd.uid main.tscn assets core i18n levels ui | tar -xf - -C "$src"
  if [[ "$target" == sim ]]; then
    cp "$GITHUB_WORKSPACE/tests/ios_scenario.gd" "$src/ios_scenario.gd"
    printf '\n[autoload]\nIOSScenario="*res://ios_scenario.gd"\n' >> "$src/project.godot"
    sed -i '' '/^\[preset\.2\]$/,$s/^custom_features=""/custom_features="ios_qa"/' "$src/export_presets.cfg"
  fi
  "$editor" --headless --path "$src" --import > "$OUT/import-$target.log" 2>&1 || { tail -60 "$OUT/import-$target.log"; exit 1; }
  "$editor" --headless --path "$src" --export-release iOS "$WORK/$target/DonerLiman.ipa" > "$OUT/export-$target.log" 2>&1 || { tail -80 "$OUT/export-$target.log"; exit 1; }
  if grep -E 'SCRIPT ERROR:|^ERROR:' "$OUT/"{import,export}-$target.log; then exit 1; fi
  python3 "$GITHUB_WORKSPACE/ci/project.py" "$WORK/$target" "$OUT"
}
export_project
