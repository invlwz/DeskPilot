#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/DeskPilot.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp ThirdPartyNotices.txt "$app/Contents/Resources/"
cp macOS/Info.plist "$app/Contents/"
cp Assets/{MenuBarTemplate.svg,Header.svg,DeskPilot.icns} "$app/Contents/Resources/"
(cd Link && GOARCH=arm64 GOOS=darwin go build -trimpath -buildvcs=false -ldflags="-s -w" -o ../"$app/Contents/MacOS/DeskPilotLink" .)
clang -target arm64-apple-macos14 -fobjc-arc -O2 -c macOS/Sources/Virtual.m -o build/Virtual.o
swiftc -swift-version 5 -target arm64-apple-macos14 -O -import-objc-header macOS/Sources/Virtual.h macOS/Sources/*.swift build/Virtual.o -o "$app/Contents/MacOS/DeskPilot"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app/Contents/MacOS/DeskPilotLink"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose "$app"
