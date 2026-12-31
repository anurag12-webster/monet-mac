#!/usr/bin/env bash
# Builds dist/Monet.dmg, the file people download. Usage: scripts/make-dmg.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build-app.sh"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$ROOT/dist/Monet.app" "$STAGE/Monet.app"
ln -s /Applications "$STAGE/Applications"

# Leave local build paths out of what gets shipped.
strip -S "$STAGE/Monet.app/Contents/MacOS/Monet"
# Sign again without the development build's identifier-only requirement, which
# would let any app using this identifier inherit Monet's permissions. Set
# SIGN_IDENTITY to a Developer ID to sign for notarization.
codesign --force --deep --options runtime --entitlements "$ROOT/Resources/Monet.entitlements" \
    --sign "${SIGN_IDENTITY:--}" "$STAGE/Monet.app"
codesign --verify --deep --strict "$STAGE/Monet.app"

hdiutil create -quiet -volname Monet -srcfolder "$STAGE" -format UDZO -ov "$ROOT/dist/Monet.dmg"
echo "$ROOT/dist/Monet.dmg"
