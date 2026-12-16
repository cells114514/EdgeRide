#!/bin/bash
set -eu
cd "$(dirname "$0")"
export IPHONEOS_DEPLOYMENT_TARGET=16.0
cargo build --release --locked --target aarch64-apple-ios
mkdir -p iphoneos iphonesimulator
cp target/aarch64-apple-ios/release/libedge_brouter.a iphoneos/
if [[ "${1:-}" = "sim" ]]; then
  cargo build --release --locked --target x86_64-apple-ios
  cargo build --release --locked --target aarch64-apple-ios-sim
  lipo -create target/{x86_64-apple-ios,aarch64-apple-ios-sim}/release/libedge_brouter.a -output iphonesimulator/libedge_brouter.a
fi
