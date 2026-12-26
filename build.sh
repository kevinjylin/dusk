#!/bin/zsh
# Builds build/Dusk.app. Signs with your own certificate when there is one, so macOS remembers permissions across rebuilds.
set -e
cd "${0:A:h}"
rm -rf build/Dusk.app; mkdir -p build/Dusk.app/Contents/MacOS build/Dusk.app/Contents/Resources
cp Info.plist build/Dusk.app/Contents/
[[ -d Resources ]] && cp Resources/* build/Dusk.app/Contents/Resources/
swiftc -swift-version 5 -Osize -wmo -target arm64-apple-macosx14.0 -import-objc-header Sources/Private.h \
  -F /System/Library/PrivateFrameworks -framework DisplayServices -framework CoreBrightness -framework CoreDisplay -framework IOKit \
  Sources/*.swift -o build/Dusk.app/Contents/MacOS/Dusk
strip -x build/Dusk.app/Contents/MacOS/Dusk
id=$(security find-identity -v -p codesigning | awk '/[0-9]+\)/{print $2; exit}')
codesign --force --sign "${id:--}" build/Dusk.app
