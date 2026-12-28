#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
out=$(mktemp -d build/dual-test.XXXXXX)
xcrun --sdk macosx swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" -import-objc-header Native/EdgeRouter.h EdgeRide/{Roads,BRouter,MapIndex,PlaceImport}.swift Tests/DualCity/main.swift Native/target/release/libedge_brouter.a -o "$out/test"
"$out/test" "$out"
clang++ -std=c++17 -ITests/BRouter -I../EdgeBoard/src Tests/BRouter/check.cpp -o "$out/verify"
"$out/verify" "$out"/*.emap
