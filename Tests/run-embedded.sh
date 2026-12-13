#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fixture="$tmp/Accessory.app/Contents"
mkdir -p "$fixture/MacOS"
identifier="local.shifang.fixture.$(uuidgen)"
cat > "$fixture/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleExecutable</key><string>Accessory</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>ShifangTestFixture</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macosx14.0 Tests/Accessory.swift -o "$fixture/MacOS/Accessory"
codesign --force --sign - --timestamp=none "$tmp/Accessory.app"
files=()
for f in Sources/*.swift; do
    if [[ "$f" != Sources/Main.swift ]]; then files+=("$f"); fi
done
swiftc -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macosx14.0 "${files[@]}" Tests/EmbeddedTests.swift -o "$tmp/embedded"
"$tmp/embedded" "$tmp" "$identifier"
