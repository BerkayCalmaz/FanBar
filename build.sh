#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

app_bundle=build/FanBar.app
rm -rf build
mkdir -p "$app_bundle/Contents/MacOS"

clang -O2 -Wall -Wextra -arch arm64 -mmacosx-version-min=13.0 -framework IOKit \
  Sources/smcfan/smcfan.c -o build/smcfan

swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  Sources/FanBar/*.swift \
  -o "$app_bundle/Contents/MacOS/FanBar"

cp Info.plist "$app_bundle/Contents/Info.plist"
codesign --force --sign - "$app_bundle"
echo "Built $PWD/$app_bundle and $PWD/build/smcfan"
