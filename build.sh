#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="$PWD/build"
app="$output/Wine Translator.app"
mkdir -p "$app/Contents/MacOS" "$output/ModuleCache"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -swift-version 6 -O -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$output/ModuleCache" \
  Sources/*.swift -o "$app/Contents/MacOS/WineTranslator"
codesign --force --sign - "$app"
printf 'Built %s\n' "$app"
