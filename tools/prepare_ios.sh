#!/usr/bin/env bash
# Run on macOS before flutter build ios --release --no-codesign.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
work="$root/build/ios-native"
vendor="$root/packages/bass_player/ios/Vendor"
tag="$root/packages/taglib_tagger"
mkdir -p "$work" "$vendor" "$tag/ios/Libraries"

# Fetch directly from Un4seen. Never silently accept a replaced upstream SDK.
fetch_bass() {
  local module="$1" sha="$2" path="${3:-}"
  local zip="$work/$module.zip"
  if ! echo "$sha  $zip" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 15 --max-time 90 \
      "https://www.un4seen.com/files/${path}${module}24-ios.zip" -o "$zip"
    echo "$sha  $zip" | shasum -a 256 -c -
  fi
  unzip -oq "$zip" "$module.xcframework/ios-arm64_arm*/$module.framework/*" \
    "$module.h" "$module.txt" -d "$vendor"
  # The upstream bundles also contain legacy armv7/armv7s slices. Stage a
  # single device framework that both the plugin and Runner can link/embed.
  ditto --arch arm64 "$vendor/$module.xcframework"/ios-arm64_arm*/"$module.framework" \
    "$vendor/$module.framework"
  lipo -verify_arch arm64 "$vendor/$module.framework/$module"
}

fetch_bass bass     087bdb8aec6735a8b8de21253e07270f647cfb7bb3e1f276efa7ba979d46836e
fetch_bass bass_fx  a27530682afcc87a288252e38b2345a865ea93bdbd18f38fecc756181a72ced0 z/0/
fetch_bass bassflac 57dd543278b63e75e6ecd236ee0b9afaf5d79e8ad0880a81d565d5d2ed4aed50
fetch_bass bassape  21bedf9e4b70bf3a2ac25f1ce93d46ef1a5a4691cc262742dc9dbcaa55527cc7
fetch_bass bassopus 1bf0c20ab0655e06e52789b521a1e6d3f0f9618a83baf40d76b83e3e31b4915e
fetch_bass basswv   a517de1f0adc13b811a077408770d1fb297a7b66fb4f3ce3cadb639a685ec058
fetch_bass bassdsd  0a515018478e54a295a22b1999ce785e48440f273611f0d388c0e16b4033efc8

# Build only the device library. CocoaPods compiles our FFI bridge into
# taglib_tagger.framework so the exported C entry points survive Release.
cmake -S "$tag/src" -B "$work/taglib" \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_ARCHIVE_OUTPUT_DIRECTORY="$tag/ios/Libraries" \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY
cmake --build "$work/taglib" --target tag --parallel "$(sysctl -n hw.ncpu)"
cp "$work/taglib/taglib/config.h" "$tag/ios/Libraries/"
test -s "$tag/ios/Libraries/libtag.a"
