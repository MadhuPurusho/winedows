#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - Info.plist)
architecture=$(uname -m)
output="$PWD/build/release"
mkdir -p "$output"
stage=$(mktemp -d "$output/stage.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
chmod 755 "$stage"

/usr/bin/ditto --norsrc --noextattr --noacl 'build/Wine Translator.app' "$stage/Wine Translator.app"
ln -s /Applications "$stage/Applications"
image="Wine-Translator-$version-$architecture.dmg"
/usr/bin/hdiutil create -ov -fs HFS+ -format UDZO -volname 'Wine Translator' \
  -srcfolder "$stage" "$output/$image"
(cd "$output" && shasum -a 256 "$image" > "$image.sha256")
printf 'Packaged %s\n' "$output/$image"
