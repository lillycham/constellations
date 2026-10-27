#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/FocusProbe.app/Contents/MacOS
cp experiments/FocusProbe-Info.plist build/FocusProbe.app/Contents/Info.plist
nix shell nixpkgs#clang -c clang -fobjc-arc -framework AppKit -framework ApplicationServices -I Sources experiments/focus-probe.m Sources/WindowOrder.m Sources/Windows.m Sources/Spaces.m Sources/LayoutRecovery.m -o build/FocusProbe.app/Contents/MacOS/FocusProbe
for i in 0 1 2 3; do
  target="build/FocusWindow$i.app/Contents"
  mkdir -p "$target/MacOS"
  cp build/FocusProbe.app/Contents/MacOS/FocusProbe "$target/MacOS/FocusWindow"
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict>' \
    '<key>CFBundleExecutable</key><string>FocusWindow</string>' \
    "<key>CFBundleIdentifier</key><string>local.constellations.focus-window-$i</string>" \
    '<key>CFBundleName</key><string>Focus Test Window</string>' \
    '<key>CFBundlePackageType</key><string>APPL</string>' '</dict></plist>' > "$target/Info.plist"
done
