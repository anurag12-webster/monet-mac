#!/usr/bin/env bash
# Builds dist/Monet.app. Usage: scripts/build-app.sh [--debug]
#
# With Xcode installed this uses xcodebuild, which compiles MLX's Metal shaders.
# With only the Command Line Tools it uses SwiftPM and reuses a shader library
# compiled earlier, because the `metal` compiler ships with Xcode alone.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Monet.app"
CONTENTS="$APP/Contents"
SHADERS="$ROOT/dist/mlx-shaders/default.metallib"
METALLIB="Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
CONFIG=release
[[ "${1:-}" == "--debug" ]] && CONFIG=debug

# Keep the shader library outside the app, which is rebuilt below.
if [[ ! -f "$SHADERS" ]]; then
    for CANDIDATE in "$ROOT"/dist/*.app; do
        if [[ -f "$CANDIDATE/$METALLIB" ]]; then
            mkdir -p "$(dirname "$SHADERS")"
            cp "$CANDIDATE/$METALLIB" "$SHADERS"
            break
        fi
    done
fi

if [[ -d "${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}/Platforms" ]]; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
    DERIVED="$ROOT/.xcbuild"
    [[ "$CONFIG" == debug ]] && XC=Debug || XC=Release
    PRODUCTS="$DERIVED/Build/Products/$XC"
    mkdir -p "$DERIVED"
    xcodebuild -scheme Monet -configuration "$XC" \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
        -skipMacroValidation -skipPackagePluginValidation build > "$DERIVED/last-build.log" 2>&1 || {
            echo "xcodebuild failed; see $DERIVED/last-build.log" >&2
            tail -20 "$DERIVED/last-build.log" >&2
            exit 1
        }
    BUILT="$PRODUCTS/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
    if [[ -f "$BUILT" ]]; then mkdir -p "$(dirname "$SHADERS")"; cp "$BUILT" "$SHADERS"; fi
else
    if [[ ! -f "$SHADERS" ]]; then
        echo "MLX's shaders need Xcode to compile once. Install Xcode, or copy a default.metallib to $SHADERS" >&2
        exit 1
    fi
    swift build -c "$CONFIG" -j "${JOBS:-4}" --disable-sandbox --cache-path "$ROOT/.build/cache" --package-path "$ROOT" --product Monet
    PRODUCTS="$ROOT/.build/arm64-apple-macosx/$CONFIG"
fi

# Assemble beside the old app and swap at the end, so a failure leaves it alone.
STAGE="$ROOT/dist/.staging/Monet.app"
rm -rf "$ROOT/dist/.staging"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" "$STAGE/Contents/Frameworks"
cp "$PRODUCTS/Monet" "$STAGE/Contents/MacOS/Monet"
cp "$ROOT/Resources/Info.plist" "$STAGE/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$STAGE/Contents/Resources/"
cp "$ROOT/Vendor/TinyASR.xcframework/LICENSE" "$STAGE/Contents/Resources/TinyASR-LICENSE.txt"
ditto "$ROOT/Resources/Fonts" "$STAGE/Contents/Resources/Fonts"
ditto "$ROOT/Resources/Sounds" "$STAGE/Contents/Resources/Sounds"
for BUNDLE in "$PRODUCTS"/*.bundle; do
    # Monet has no bundle of its own; one here is left from an older build.
    [[ -e "$BUNDLE" && "$(basename "$BUNDLE")" != Monet_* ]] || continue
    ditto "$BUNDLE" "$STAGE/Contents/Resources/$(basename "$BUNDLE")"
done
mkdir -p "$(dirname "$STAGE/$METALLIB")"
cp "$SHADERS" "$STAGE/$METALLIB"

# Moonshine links statically today; copy the framework if a later version doesn't.
if [[ -d "$PRODUCTS/Moonshine.framework" ]]; then
    ditto "$PRODUCTS/Moonshine.framework" "$STAGE/Contents/Frameworks/Moonshine.framework"
fi

# A stable requirement keeps Accessibility approval valid across ad-hoc
# rebuilds. Public releases should use Developer ID signing.
codesign --force --deep --sign - \
    --requirements '=designated => identifier "com.oss.monet"' "$STAGE" 2>/dev/null
codesign --verify --deep "$STAGE"

rm -rf "$APP"
mv "$STAGE" "$APP"
rmdir "$ROOT/dist/.staging"
echo "$APP"
