#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export MONET_HOME="$(mktemp -d)" MONET_DEFAULTS="com.oss.monet.tests"
trap 'rm -rf "$MONET_HOME"; defaults delete "$MONET_DEFAULTS" >/dev/null 2>&1 || true' EXIT
FLAGS=()
# The Command Line Tools keep Testing.framework outside the default search path.
CLT=/Library/Developer/CommandLineTools/Library/Developer
if [[ ! -d /Applications/Xcode.app && -d "$CLT/Frameworks/Testing.framework" ]]; then
    FLAGS=(-Xswiftc -F -Xswiftc "$CLT/Frameworks" -Xlinker -F -Xlinker "$CLT/Frameworks"
        -Xlinker -rpath -Xlinker "$CLT/Frameworks" -Xlinker -rpath -Xlinker "$CLT/usr/lib")
fi
swift test -j "${JOBS:-4}" --package-path "$ROOT" --disable-sandbox --cache-path "$ROOT/.build/cache" \
       --disable-xctest ${FLAGS[@]+"${FLAGS[@]}"} "$@"
