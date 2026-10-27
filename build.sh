#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build/Constellations.app/Contents/MacOS
cp Info.plist build/Constellations.app/Contents/Info.plist
nix shell nixpkgs#clang -c clang -Wall -Wextra -Wno-unused-parameter -fobjc-arc \
  -framework AppKit -framework ApplicationServices -framework Carbon \
  Sources/*.m -o build/Constellations.app/Contents/MacOS/Constellations
