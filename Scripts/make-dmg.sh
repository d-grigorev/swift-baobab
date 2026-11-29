#!/bin/bash
# Builds a distributable DMG: the signed app plus an Applications symlink
# (the standard drag-to-install layout).
#
#   ./Scripts/make-dmg.sh        # → build/swift-baobab-<version>.dmg
#
# The image is verified after creation: it is mounted read-only and the
# bundle inside must exist and pass `codesign --verify --deep --strict`.
set -euo pipefail

cd "$(dirname "$0")/.."

# 1. Build + sign the app first so the DMG never wraps a stale/unsigned bundle.
./Scripts/make-app.sh

VERSION="$(plutil -extract CFBundleShortVersionString raw Packaging/Info.plist)"
APP="Disk Usage Analyzer.app"
VOLUME="Disk Usage Analyzer"
STAGE="build/dmg-stage"
MOUNT="build/dmg-mount"
OUT="build/swift-baobab-${VERSION}.dmg"

rm -rf "$STAGE" "$MOUNT" "$OUT"
mkdir -p "$STAGE"
cp -R "build/$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# 2. Compressed image from the staging folder (UDZO = zlib, HFS+ for compat).
hdiutil create \
    -volname "$VOLUME" \
    -srcfolder "$STAGE" \
    -ov \
    -format UDZO \
    -fs HFS+ \
    "$OUT" > /dev/null

# 3. Verify: mount read-only at a known point, check app + signature inside.
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$OUT" > /dev/null
detach() { hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; }
trap detach EXIT

if [ ! -d "$MOUNT/$APP" ]; then
    echo "error: $APP is missing inside the DMG" >&2
    exit 1
fi
codesign --verify --deep --strict "$MOUNT/$APP"
echo "signature inside the mounted DMG: valid"

detach
trap - EXIT
rm -rf "$STAGE" "$MOUNT"

SIZE="$(du -h "$OUT" | awk '{print $1}')"
echo "Built: $OUT ($SIZE)"
echo "Run with: open \"$OUT\""
