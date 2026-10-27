#!/bin/sh
# Builds the two things the demo needs:
#   build/ConstellationsDemo.app  the app with its own bundle ID, so it has its own
#                                 empty saved groups and never touches the real ones
#   build/overlay                 the keypress caption helper
set -eu
cd "$(dirname "$0")/.."

sh build.sh

rm -rf build/ConstellationsDemo.app
cp -R build/Constellations.app build/ConstellationsDemo.app
plutil -replace CFBundleIdentifier -string local.constellations.demo build/ConstellationsDemo.app/Contents/Info.plist

nix shell nixpkgs#clang -c clang -Wall -Wextra -fobjc-arc -framework AppKit demo/overlay.m -o build/overlay
