#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh testapp
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/shifang-ui.XXXXXXXX")"
echo "Screenshots in $ROOT"
SHELF_TEST_ROOT="$ROOT" "${BUILD_DIR:-$PWD/.build}/拾放测试.app/Contents/MacOS/DropShelf"
