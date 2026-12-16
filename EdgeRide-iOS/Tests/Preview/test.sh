set -eu
mkdir -p build/preview16
echo 'import SwiftUI' >build/preview16/Slice.swift
sed -n '/^private struct RoadSlice {/,/^}/p' EdgeRide/Navigation.swift | sed 's/private struct RoadSlice/struct RoadSlice/' >>build/preview16/Slice.swift
xcrun --sdk macosx swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" EdgeRide/Roads.swift build/preview16/Slice.swift Tests/Preview/main.swift -o build/preview16/test
build/preview16/test
