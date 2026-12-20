#!/bin/bash
# Build Glide.app: Rust core (static lib) + Swift/AppKit shell.
set -euo pipefail
cd "$(dirname "$0")"
CONFIG=${1:-release}

(cd core && cargo build --release)
(cd shell && swift build -c "$CONFIG")

APP=build/Glide.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "shell/.build/$CONFIG/Glide" "$APP/Contents/MacOS/Glide"
cp -R shell/Resources/providers "$APP/Contents/Resources/providers"
cp assets/glyph.svg "$APP/Contents/Resources/glyph.svg"
cp shell/Info.plist "$APP/Contents/Info.plist"

# App icon from the SVG logo.
ICONSET=build/Glide.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
swift scripts/render.swift assets/icon.svg build/icon-1024.png 1024
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); sips -z $d $d build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Glide.icns"

codesign --force --deep --sign - "$APP"
echo "Built $APP"
