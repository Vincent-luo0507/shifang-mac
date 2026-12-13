#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode="${1:-release}"
out="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$out"
app="$out/拾放.app"
flags=(-parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macosx14.0)
sources=(Sources/*.swift)
pack_icon() {
    swift Tools/PackIcon.swift Resources/Artwork.png "$out/Pocket.iconset"
    iconutil -c icns "$out/Pocket.iconset" -o "$out/ShelfPocket.icns"
}
case "$mode" in
    release) flags+=(-O -whole-module-optimization) ;;
    testapp) app="$out/拾放测试.app"; flags+=(-D TESTING -Onone -g); sources+=(Tests/TestDriver.swift) ;;
    test)
        swiftc "${flags[@]}" -O Sources/{Ownership,Model,Transfer,Files}.swift Tests/StoreTests.swift -o "$out/store-tests"
        "$out/store-tests"
        Tests/run-embedded.sh
        exit 0 ;;
    bench)
        swiftc "${flags[@]}" -O Sources/{Model,Ownership}.swift Tests/Benchmark.swift -o "$out/benchmark"
        "$out/benchmark"
        exit 0 ;;
    icon) pack_icon; exit 0 ;;
    module) exec Tools/build-module.sh "$out" ;;
    *) printf '%s\n' '支持的参数为 release、test、bench、module、icon 和 testapp。' >&2; exit 1 ;;
esac
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc "${flags[@]}" -module-name DropShelf "${sources[@]}" -o "$out/DropShelf-new"
mv "$out/DropShelf-new" "$app/Contents/MacOS/DropShelf"
pack_icon
cp "$out/ShelfPocket.icns" "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ "$mode" == testapp ]]; then
    meta="$app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string local.shifang.DropShelf.Debug "$meta"
    plutil -replace CFBundleName -string '拾放测试' "$meta"
    plutil -remove NSServices "$meta"
    plutil -remove CFBundleDocumentTypes "$meta"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose "$app"
printf '%s\n' "$app"
