#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/SelectCopy.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
exe="$app/Contents/MacOS/SelectCopy"
if [ "${1:-}" = --universal ]; then
    for arch in arm64 x86_64; do
        swiftc -O -target "$arch-apple-macosx13.0" SelectCopy.swift -o "build/$arch"
    done
    lipo -create build/arm64 build/x86_64 -output "$exe"
else
    swiftc -O -target "$(uname -m)-apple-macosx13.0" SelectCopy.swift -o "$exe"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$exe" --test
