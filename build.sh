#!/bin/bash
set -eu
cd "$(dirname "$0")"
blood="${BLOOD:-$PWD/.toolchain/blood}"
if [[ ! -x "$blood" ]]; then blood="$(command -v blood)"; fi
app="$PWD/dist/Ink.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
sparkle="$PWD/.toolchain/sparkle"
if [[ ! -d "$sparkle/Sparkle.framework" ]]; then
  mkdir -p "$sparkle"
  archive="$PWD/.toolchain/Sparkle-2.11.2.tar.xz"
  curl -fLsS https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-2.11.2.tar.xz -o "$archive"
  printf '5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528  %s\n' "$archive" | shasum -a 256 -c -
  tar -xf "$archive" -C "$sparkle"
fi
mkdir -p "$bin/lib" ink/lib "$resources" dist/Ink.iconset
swift Icon.swift
iconutil -c icns dist/Ink.iconset -o "$resources/InkBubble.icns"
cp notices/* "$resources/"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$resources/Sparkle-LICENSE"
cp Info.plist "$bin/../Info.plist"
swiftc -O -emit-library Bridge.swift Selection.swift Settings.swift -o ink/lib/libInkBridge.dylib \
  -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -install_name -Xlinker @executable_path/lib/libInkBridge.dylib
cp ink/lib/libInkBridge.dylib "$bin/lib/"
cd ink
"$blood" build -o "$bin/Ink"
identity="${INK_SIGN_IDENTITY:--}"
codesign --force --sign "$identity" "$bin/lib/libInkBridge.dylib"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
