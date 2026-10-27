#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build/Constellations.app/Contents/MacOS
cp Info.plist build/Constellations.app/Contents/Info.plist
nix shell nixpkgs#clang -c clang -fobjc-arc -framework AppKit -framework ApplicationServices -framework Carbon main.m -o build/Constellations.app/Contents/MacOS/Constellations
