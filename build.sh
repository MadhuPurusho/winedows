#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="$PWD/build"
app="$output/Wine Translator.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$output/ModuleCache"
cp Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
xcrun swiftc -swift-version 6 -O -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$output/ModuleCache" \
  Sources/*.swift -o "$app/Contents/MacOS/WineTranslator"
codesign --force --sign "${WINE_TRANSLATOR_SIGNING_IDENTITY:--}" "$app"
printf 'Built %s\n' "$app"
