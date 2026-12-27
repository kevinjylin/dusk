#!/bin/zsh
set -eu
setopt extendedglob
cd "${0:A:h:h}"
mkdir -p build
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -import-objc-header Sources/Private.h \
  -F /System/Library/PrivateFrameworks -framework DisplayServices -framework CoreBrightness -framework CoreDisplay -framework IOKit \
  Sources/*.swift~Sources/main.swift Tests/*.swift -o build/ColourTests
build/ColourTests
