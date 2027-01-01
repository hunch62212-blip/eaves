#!/bin/sh
# Builds a universal DynoNotch.app (macOS 14+) and a DMG in ~/Library/Caches/dynonotch-build.
# Built outside iCloud so file attributes don't break the signature.
set -e
cd "$(dirname "$0")"
VERSION=1.2.0
OUT="$HOME/Library/Caches/dynonotch-build"
APP="$OUT/DynoNotch.app"
rm -rf "$OUT"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/icon.iconset" "$OUT/dmg"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macosx14.0 Sources/*.swift -o "$OUT/$arch" &
done
wait
lipo -create "$OUT/arm64" "$OUT/x86_64" -output "$APP/Contents/MacOS/DynoNotch"
swiftc -swift-version 5 icon.swift -o "$OUT/mkicon"
"$OUT/mkicon" "$OUT/icon.iconset"
iconutil -c icns "$OUT/icon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
sed "s/VERSION/$VERSION/g" Info.plist > "$APP/Contents/Info.plist"
xattr -cr "$APP"
"$APP/Contents/MacOS/DynoNotch" --check
codesign --force -s - "$APP"
codesign --verify --deep --strict "$APP"
ditto "$APP" "$OUT/dmg/DynoNotch.app"
ln -s /Applications "$OUT/dmg/Applications"
hdiutil create -volname DynoNotch -srcfolder "$OUT/dmg" -ov -format UDZO -quiet "$OUT/DynoNotch.dmg"
echo "Built $OUT/DynoNotch.dmg"
