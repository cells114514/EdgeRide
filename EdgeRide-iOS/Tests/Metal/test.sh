#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
xcrun --sdk macosx swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" -O EdgeRide/{Roads,MapIndex,RoadRenderer}.swift Tests/Metal/check.swift -o build/check-metal
build/check-metal
