#!/usr/bin/env bash
# Rebuilds Vendor/TinyASR.xcframework from source. Needs Rust 1.85 or newer.
# The built library is checked in, so this is only for updating it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
SRC="${TINYASR_SRC:-$ROOT/.build/tinyasr-src}"
if [[ ! -d "$SRC/.git" ]]; then
    # Leaves out the models, which make up most of the repo.
    git clone -q --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git "$SRC"
    git -C "$SRC" sparse-checkout set --no-cone '/*' '!/models' '!/web' '!/benchmark*'
fi
git -C "$SRC" checkout -q "$COMMIT"
(cd "$SRC" && MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api)
OUT="$ROOT/Vendor/TinyASR.xcframework"
# A folder of its own: Xcode copies every library's headers into one place, and
# two files called module.modulemap collide there.
rm -rf "$OUT/macos-arm64/Headers"
mkdir -p "$OUT/macos-arm64/Headers/TinyASR"
cp "$SRC/target/release/libtinyasr.a" "$OUT/macos-arm64/libtinyasr.a"
strip -S "$OUT/macos-arm64/libtinyasr.a"
cp "$SRC/include/tinyasr.h" "$OUT/macos-arm64/Headers/TinyASR/"
cp "$SRC/LICENSE" "$OUT/LICENSE"
printf 'module TinyASR {\n    header "tinyasr.h"\n    export *\n}\n' > "$OUT/macos-arm64/Headers/TinyASR/module.modulemap"
cat > "$OUT/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>AvailableLibraries</key><array><dict>
<key>BinaryPath</key><string>libtinyasr.a</string>
<key>HeadersPath</key><string>Headers</string>
<key>LibraryIdentifier</key><string>macos-arm64</string>
<key>LibraryPath</key><string>libtinyasr.a</string>
<key>SupportedArchitectures</key><array><string>arm64</string></array>
<key>SupportedPlatform</key><string>macos</string>
</dict></array>
<key>CFBundlePackageType</key><string>XFWK</string>
<key>XCFrameworkFormatVersion</key><string>1.0</string>
</dict></plist>
P
echo "$OUT"
