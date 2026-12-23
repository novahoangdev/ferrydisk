#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 Ferrydisk contributors
# Builds "Ferrydisk.app" and "Ferrydisk.dmg" into build/.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.1.0}"
B="$ROOT/build"
APP="$B/Ferrydisk.app"
# Universal (Apple Silicon + Intel) engine; rebuild if missing or single-arch.
lipo "$B/engine/ntfs-3g" -verify_arch arm64 x86_64 2>/dev/null || "$ROOT/scripts/build-ntfs3g.sh"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> Compiling app"
swiftc -O -whole-module-optimization \
  -target arm64-apple-macos13.0 \
  -framework AppKit -framework DiskArbitration -framework ServiceManagement \
  -o "$B/.bin-arm64" "$ROOT"/app/*.swift
swiftc -O -whole-module-optimization \
  -target x86_64-apple-macos13.0 \
  -framework AppKit -framework DiskArbitration -framework ServiceManagement \
  -o "$B/.bin-x86_64" "$ROOT"/app/*.swift
lipo -create "$B/.bin-arm64" "$B/.bin-x86_64" -output "$APP/Contents/MacOS/Ferrydisk"
rm -f "$B"/.bin-*

cp "$B/engine/ntfs-3g" "$APP/Contents/MacOS/ntfs-3g"
cp "$ROOT/resources/ferrydisk-helper" "$ROOT/resources/install-system.sh" "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/Resources/"*.sh "$APP/Contents/Resources/ferrydisk-helper"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/"

echo "==> Icon"
ICONSET="$B/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift "$ROOT/scripts/make-icon.swift" "$B/icon-1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$B/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$B/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET" "$B/icon-1024.png"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Ferrydisk</string>
  <key>CFBundleDisplayName</key><string>Ferrydisk</string>
  <key>CFBundleIdentifier</key><string>io.github.novahoangdev.ferrydisk</string>
  <key>CFBundleExecutable</key><string>Ferrydisk</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>vi</string></array>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>Free software, GPL-2.0-or-later. Uses ntfs-3g and fuse-t (see THIRD_PARTY_NOTICES.md).</string>
</dict></plist>
PLIST

echo "==> Signing (ad-hoc)"
codesign --force --options runtime -s - "$APP/Contents/MacOS/ntfs-3g"
codesign --force --options runtime -s - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> DMG"
STAGE="$B/dmg"; rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$B/Ferrydisk.dmg"
hdiutil create -quiet -volname "Ferrydisk" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$B/Ferrydisk.dmg"
rm -rf "$STAGE"
ls -la "$B/Ferrydisk.dmg"
du -sh "$APP"
