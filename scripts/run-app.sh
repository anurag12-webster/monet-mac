#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -x "$ROOT/dist/Monet.app/Contents/MacOS/Monet" ]]; then
    "$ROOT/scripts/build-app.sh"
fi
open "$ROOT/dist/Monet.app"
