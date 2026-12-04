#!/bin/sh
# Builds FileSearch.app in this folder. Drag it to /Applications and add it to Login Items to keep it running.
set -e
swift build -c release --product FileSearch
rm -rf FileSearch.app
mkdir -p FileSearch.app/Contents/MacOS
cp .build/release/FileSearch FileSearch.app/Contents/MacOS/
cp Resources/Info.plist FileSearch.app/Contents/
codesign --force --sign - FileSearch.app
echo "Built FileSearch.app"
