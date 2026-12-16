#!/bin/bash
set -eu
cd "$(dirname "$0")"
plutil -lint EdgeRide/Info.plist
plutil -lint EdgeRide.xcodeproj/project.pbxproj
xcodebuild -version
out="$(mktemp -d "${TMPDIR:-/tmp}/edgeride.XXXXXX")"
xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" EdgeRide/Packet.swift Tests/main.swift -o "$out/check"
"$out/check"
xcodebuild -project EdgeRide.xcodeproj -target EdgeRide -configuration Debug -sdk iphoneos CODE_SIGNING_ALLOWED=NO SYMROOT="$out/products" OBJROOT="$out/objects" build
echo "Unsigned build OK. Use Xcode to select your Team and run on iPhone."
