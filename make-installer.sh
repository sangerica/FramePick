#!/bin/bash
# Builds FramePick.app (universal) and packs it into a drag-to-Applications DMG.
# The DMG never contains Resources/References (your own reference photos).
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
./build.sh
STAGE="build/dmg"
rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R build/FramePick.app "$STAGE/"
rm -rf "$STAGE/FramePick.app/Contents/Resources/References"
mkdir -p "$STAGE/FramePick.app/Contents/Resources/References"
cp THIRD-PARTY.md "$STAGE/FramePick.app/Contents/Resources/"
codesign --force --deep -s - "$STAGE/FramePick.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Cum instalezi.txt" <<'TXT'
1. Trage FramePick în folderul Applications.
2. Prima pornire: click dreapta pe FramePick > Deschide > Deschide.
   Dacă macOS tot nu o lasă: Setări sistem > Confidențialitate și securitate >
   jos, la FramePick, apasă „Deschide oricum”.
   (Aplicația nu e semnată cu un certificat Apple plătit, de aceea întreabă.)
3. Ghidul complet: https://github.com/sangerica/FramePick/blob/main/CITESTE.md
TXT
DMG="build/FramePick-$VERSION.dmg"
rm -f "$DMG"
hdiutil create -volname "FramePick $VERSION" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
shasum -a 256 "$DMG"
echo "✓ $DMG"
