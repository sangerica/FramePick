#!/bin/bash
# Builds FramePick.app as a universal binary (Intel + Apple Silicon).
set -euo pipefail
cd "$(dirname "$0")"
echo "▸ arm64…";  swift build -c release --triple arm64-apple-macosx13.0
echo "▸ x86_64…"; swift build -c release --triple x86_64-apple-macosx13.0
APP="build/FramePick.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64-apple-macosx/release/FramePick .build/x86_64-apple-macosx/release/FramePick -output "$APP/Contents/MacOS/FramePick"
cp Info.plist "$APP/Contents/"
cp -R Resources/* "$APP/Contents/Resources/"
codesign --force --deep -s - "$APP"
lipo -info "$APP/Contents/MacOS/FramePick"
echo "✓ $APP"
