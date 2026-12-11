#!/bin/sh
# Builds TinyFind.app in this folder. Drag it to /Applications and add it to Login Items to keep it running.
set -e
swift build -c release --product TinyFind
rm -rf TinyFind.app
mkdir -p TinyFind.app/Contents/MacOS TinyFind.app/Contents/Resources
cp .build/release/TinyFind TinyFind.app/Contents/MacOS/
cp Resources/Info.plist TinyFind.app/Contents/
cp Resources/AppIcon.icns TinyFind.app/Contents/Resources/
# A stable certificate keeps macOS's permission grants across rebuilds; ad hoc signing gets a new identity each build.
identity="TinyFind Local Signing"
security find-certificate -c "$identity" >/dev/null 2>&1 || identity=-
codesign --force --sign "$identity" TinyFind.app
echo "Built TinyFind.app"
