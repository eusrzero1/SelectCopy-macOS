#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/SelectCopy.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
swiftc -O -target "$(uname -m)-apple-macosx13.0" SelectCopy.swift -o "$app/Contents/MacOS/SelectCopy"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/SelectCopy" --test
