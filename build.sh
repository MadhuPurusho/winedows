#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="$PWD/build"
app_name=$(/usr/bin/plutil -extract CFBundleName raw -o - Info.plist)
executable=$(/usr/bin/plutil -extract CFBundleExecutable raw -o - Info.plist)
app="$output/$app_name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$output/ModuleCache"
cp Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
xcrun swiftc -swift-version 6 -O -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$output/ModuleCache" \
  Sources/*.swift -o "$app/Contents/MacOS/$executable"
codesign --force --sign "${WINEDOWS_SIGNING_IDENTITY:-${WINE_TRANSLATOR_SIGNING_IDENTITY:--}}" "$app"
printf 'Built %s\n' "$app"
