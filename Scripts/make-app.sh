#!/bin/bash
# Assembles a minimal .app bundle around the SwiftPM executable so the app gets
# a bundle identifier (needed for notifications and a Dock icon) and can be
# launched from Finder.
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/Disk Usage Analyzer.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/baobab" "$APP/Contents/MacOS/baobab"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "Built: $APP"
echo "Run with: open \"$APP\""
