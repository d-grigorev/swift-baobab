#!/bin/bash
# Assembles a minimal .app bundle around the SwiftPM executable, then signs it
# with a code-signing identity from the login keychain.
#
#   ./Scripts/make-app.sh                              # auto-detect first identity
#   SIGN_IDENTITY="Apple Development: you (TEAMID)" ./Scripts/make-app.sh
#
# The bundle is signed last (any file change invalidates a signature) and
# verified immediately. No entitlements are used, so no provisioning profile
# is needed; hardened runtime/notarization can be added later for distribution.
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

# --- code signing -----------------------------------------------------------
if [ -z "${SIGN_IDENTITY:-}" ]; then
    # First valid identity in the login keychain, e.g.
    # "Apple Development: Your Name (TEAMID)".
    SIGN_IDENTITY="$(security find-identity -v -p codesigning \
        | sed -n 's/.*"\(.*\)".*/\1/p' | head -n1)"
fi

if [ -n "$SIGN_IDENTITY" ]; then
    echo "Signing as: $SIGN_IDENTITY"
    codesign --force --sign "$SIGN_IDENTITY" "$APP"
    echo "Verifying signature…"
    codesign --verify --deep --strict --verbose=2 "$APP"
else
    echo "warning: no code-signing identity found; bundle left unsigned" >&2
fi

echo "Built: $APP"
echo "Run with: open \"$APP\""
