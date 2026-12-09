#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
app_name=$(/usr/bin/plutil -extract CFBundleName raw -o - Info.plist)
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - Info.plist)
architecture=$(uname -m)
output="$PWD/build/release"
mkdir -p "$output"
stage=$(mktemp -d "$output/stage.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
chmod 755 "$stage"

/usr/bin/ditto --norsrc --noextattr --noacl "build/$app_name.app" "$stage/$app_name.app"
ln -s /Applications "$stage/Applications"
image="$app_name-$version-$architecture.dmg"
/usr/bin/hdiutil create -ov -fs HFS+ -format UDZO -volname "$app_name" \
  -srcfolder "$stage" "$output/$image"
(cd "$output" && shasum -a 256 "$image" > "$image.sha256")
printf 'Packaged %s\n' "$output/$image"
