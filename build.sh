#!/bin/zsh
# Builds build/Dusk.app. Signs with your own certificate when there is one, so macOS remembers permissions across rebuilds.
set -e
cd "${0:A:h}"
rm -rf build/Dusk.app; mkdir -p build/Dusk.app/Contents/MacOS build/Dusk.app/Contents/Resources
cp Info.plist build/Dusk.app/Contents/
[[ -d Resources ]] && cp Resources/* build/Dusk.app/Contents/Resources/
# Xcode 26+ builds the layered icon. The bundled ICNS also works with older Xcode.
if xcrun --find ictool >/dev/null 2>&1; then
  xcrun actool design/Dusk.icon --compile build/Dusk.app/Contents/Resources \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --app-icon Dusk --output-partial-info-plist build/icon.plist --output-format human-readable-text
fi
swiftc -swift-version 5 -Osize -wmo -target arm64-apple-macosx14.0 -import-objc-header Sources/Private.h \
  -F /System/Library/PrivateFrameworks -framework DisplayServices -framework CoreBrightness -framework CoreDisplay -framework IOKit \
  Sources/*.swift -o build/Dusk.app/Contents/MacOS/Dusk
strip -x build/Dusk.app/Contents/MacOS/Dusk
id=$(security find-identity -v -p codesigning | awk '/[0-9]+\)/{print $2; exit}')
codesign --force --sign "${id:--}" build/Dusk.app
