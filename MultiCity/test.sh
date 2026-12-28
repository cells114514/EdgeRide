#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/paint.inc" "$work/check"; rmdir "$work"' EXIT
sed -n '/^static int paint(/,/^}/p' EdgeBoard/src/nav/CityMap.h > "$work/paint.inc"
c++ -std=c++17 -I"$work" -IGuangzhou/tests MultiCity/test.cpp -o "$work/check"
"$work/check"
