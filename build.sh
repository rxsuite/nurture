#!/bin/sh
# Builds dist/Nurture.app and signs it with your Apple Development identity (keeps permissions across rebuilds).
set -e
cd "$(dirname "$0")"
swift build -c release
APP=dist/Nurture.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Nurture "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/Nurture.icns "$APP/Contents/Resources/"
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
codesign --force --options runtime --entitlements Resources/Nurture.entitlements --sign "${ID:--}" "$APP"
echo "Built $APP"
