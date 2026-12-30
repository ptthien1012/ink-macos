#!/bin/bash
set -eu
cd "$(dirname "$0")"
blood="${BLOOD:-$PWD/.toolchain/blood}"
if [[ ! -x "$blood" ]]; then blood="$(command -v blood)"; fi
app="$PWD/dist/Ink.app"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$bin/lib" ink/lib "$resources" dist/Ink.iconset
swift Icon.swift
iconutil -c icns dist/Ink.iconset -o "$resources/Ink.icns"
cp notices/* "$resources/"
cp Info.plist "$bin/../Info.plist"
swiftc -O -emit-library Bridge.swift Selection.swift Settings.swift -o ink/lib/libInkBridge.dylib \
  -Xlinker -install_name -Xlinker @executable_path/lib/libInkBridge.dylib
cp ink/lib/libInkBridge.dylib "$bin/lib/"
cd ink
"$blood" build -o "$bin/Ink"
codesign --force --sign - "$bin/lib/libInkBridge.dylib"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
