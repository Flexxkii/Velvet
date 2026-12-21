#!/bin/bash
# Package the already-built, signed application, then verify both copies.
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/build/iNetflix.app"
info="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
cmp "$info" Packaging/Info.plist
codesign --verify --strict "$app"
base="iNetflix-$version"
work="$(mktemp -d "$PWD/.build/package-XXXXXXXX")"
mounted=0
cleanup() {
    if [[ $mounted == 1 ]]; then hdiutil detach "$work/mount" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/stage" "$work/mount" "$work/extract"
ditto "$app" "$work/stage/iNetflix.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname "iNetflix $version" -srcfolder "$work/stage" -fs HFS+ -format UDZO "$work/$base.dmg"
hdiutil verify -quiet "$work/$base.dmg"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/mount" "$work/$base.dmg"
mounted=1
[[ "$(readlink "$work/mount/Applications")" == /Applications ]]
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/$base.zip"
unzip -tq "$work/$base.zip"
ditto -x -k "$work/$base.zip" "$work/extract"
for source in mount extract; do
    copy="$work/$source/iNetflix.app"
    codesign --verify --strict --verbose=2 "$copy"
    diff -qr "$app" "$copy"
done
hdiutil detach -quiet "$work/mount"
mounted=0
for ext in dmg zip; do
    mv "$work/$base.$ext" build/
    shasum -a 256 "build/$base.$ext"
done
