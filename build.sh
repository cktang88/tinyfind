#!/bin/sh
# Builds TinyFind.app in this folder. Drag it to /Applications and add it to Login Items to keep it running.
set -e
swift build -c release --product TinyFind
rm -rf TinyFind.app
mkdir -p TinyFind.app/Contents/MacOS
cp .build/release/TinyFind TinyFind.app/Contents/MacOS/
cp Resources/Info.plist TinyFind.app/Contents/
codesign --force --sign - TinyFind.app
echo "Built TinyFind.app"
