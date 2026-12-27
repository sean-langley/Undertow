#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=build/Undertow.app
mkdir -p "$app/Contents/MacOS" build/cache
cp Info.plist "$app/Contents/"
ditto Resources "$app/Contents/Resources"
for arch in x86_64 arm64; do
    xcrun swiftc -O -module-cache-path build/cache -target "$arch-apple-macosx13.0" main.swift -o "build/$arch"
done
xcrun lipo -create build/x86_64 build/arm64 -output "$app/Contents/MacOS/Undertow"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --keepParent "$app" build/Undertow-1.0.1-macOS.zip
