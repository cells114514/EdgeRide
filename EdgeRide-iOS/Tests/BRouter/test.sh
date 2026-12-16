set -eu
mkdir -p build/brouter
xcrun --sdk macosx swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" -import-objc-header Native/EdgeRouter.h EdgeRide/Roads.swift EdgeRide/BRouter.swift Tests/BRouter/main.swift Native/target/release/libedge_brouter.a -o build/brouter/test
/usr/bin/time -l build/brouter/test
clang++ -std=c++17 -ITests/BRouter -I../EdgeBoard/src Tests/BRouter/check.cpp -o build/brouter/verify
build/brouter/verify build/brouter/*.emap
