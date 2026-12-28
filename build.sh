#!/bin/bash
# Builds Specboard.app next to this script.
# For a separate test copy: OUT=/path/Test.app BUNDLE_ID=local.specboard.test ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
OUT="${OUT:-$(pwd)/Specboard.app}"
BUNDLE_ID="${BUNDLE_ID:-local.specboard}"
swift build -c release --product Specboard
swift build -c release --product specboard-mcp
BIN="$(swift build -c release --show-bin-path)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Specboard.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/en.lproj"
cp "$BIN/Specboard" "$BIN/specboard-mcp" "$APP/Contents/MacOS/"
ditto Resources/mermaid "$APP/Contents/Resources/mermaid"
swift scripts/icon.swift "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
echo '"CFBundleDisplayName" = "Specboard";' > "$APP/Contents/Resources/en.lproj/InfoPlist.strings"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Specboard</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Specboard</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.17</string>
  <key>CFBundleVersion</key><string>19</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - --identifier "$BUNDLE_ID.mcp" "$APP/Contents/MacOS/specboard-mcp"
codesign --force --sign - "$APP"
rm -rf "$OUT"
ditto "$APP" "$OUT"
echo "Built $OUT"
