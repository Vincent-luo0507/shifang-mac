#!/bin/bash
# 宿主在自己的构建目录中生成模块。此脚本不访问网络，也不启动应用。
set -euo pipefail
out="${1:?Specify a build directory for ShifangKit.}"
if [[ "$out" != /* ]]; then out="$PWD/$out"; fi
mkdir -p "$out"
cd "$(dirname "$0")/.."
files=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/Main.swift ]]; then files+=("$file"); fi
done
swiftc -parse-as-library -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -O -whole-module-optimization -target arm64-apple-macosx14.0 \
    -module-name ShifangKit -emit-module -emit-module-path "$out/ShifangKit.swiftmodule" \
    -emit-library -static "${files[@]}" -o "$out/libShifangKit.a"
