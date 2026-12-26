#!/bin/bash
# Package the already-built, signed application, then verify both copies.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# -gt 0 && "$1" != --release ) ]]; then
    echo "Usage: ./package.sh [--release]" >&2
    exit 1
fi
app="$PWD/build/Velvet.app"
info="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info")"
cmp "$info" Packaging/Info.plist
codesign --verify --strict "$app"
base="Velvet-$version"
work="$(mktemp -d "$PWD/.build/package-XXXXXXXX")"
mounted=0
cleanup() {
    if [[ $mounted == 1 ]]; then hdiutil detach "$work/mount" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
swiftc -swift-version 6 -parse-as-library Packaging/SignUpdate.swift Sources/Velvet/UpdateFeed.swift -o "$work/sign-update"
if [[ "${1:-}" == --release ]]; then
    [[ "$(lipo -archs "$app/Contents/MacOS/Velvet")" == arm64 ]]
    # Stage before tagging the candidate. Only stable release tags are baselines.
    previous_tag="$(git tag --list 'v*' --sort=-version:refname | awk '/^v[0-9]+[.][0-9]+[.][0-9]+$/ && !seen++ {print}')"
    if [[ -z "$previous_tag" ]]; then
        echo "Fetch the previous stable release tags before staging an update." >&2
        exit 1
    fi
    git show "refs/tags/$previous_tag:Packaging/Info.plist" > "$work/previous.plist"
    [[ "v$(plutil -extract CFBundleShortVersionString raw "$work/previous.plist")" == "$previous_tag" ]]
    "$work/sign-update" --check "$work/previous.plist"
else
    "$work/sign-update" --check
fi
mkdir "$work/mount" "$work/extract"
if ! command -v rsvg-convert >/dev/null; then
    echo "Install librsvg to render the disk image background." >&2
    exit 1
fi
rsvg-convert Packaging/Background.svg -o "$work/Background.png"
rsvg-convert -z 2 Packaging/Background.svg -o "$work/Background@2x.png"
tiffutil -cathidpicheck "$work/Background.png" "$work/Background@2x.png" -out "$work/Background.tiff"
python3 -c 'import sys; sys.version_info >= (3, 11) or sys.exit("Packaging requires Python 3.11 or newer.")'
python3 -m venv "$work/venv"
python="$work/venv/bin/python3"
"$python" -m pip install --quiet --disable-pip-version-check --only-binary=:all: \
    --require-hashes -r Packaging/requirements.txt
"$python" Packaging/dmg.py build "$work/$base.dmg" "$app" "$work/Background.tiff"
hdiutil verify -quiet "$work/$base.dmg"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/mount" "$work/$base.dmg"
mounted=1
[[ "$(readlink "$work/mount/Applications")" == /Applications ]]
cmp "$work/Background.tiff" "$work/mount/.background.tiff"
cmp Packaging/AppIcon.icns "$work/mount/.VolumeIcon.icns"
[[ "$(GetFileInfo -aC "$work/mount")" == 1 ]]
"$python" Packaging/dmg.py verify "$work/mount"
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/$base.zip"
unzip -tq "$work/$base.zip"
ditto -x -k "$work/$base.zip" "$work/extract"
for source in mount extract; do
    copy="$work/$source/Velvet.app"
    codesign --verify --strict --verbose=2 "$copy"
    diff -qr "$app" "$copy"
done
hdiutil detach -quiet "$work/mount"
mounted=0
for ext in dmg zip; do
    mv "$work/$base.$ext" build/
    shasum -a 256 "build/$base.$ext"
done

# Local packages need no release credentials. Stage a matching pair for GitHub
# only after the image has passed all layout, signature and contents checks.
if [[ "${1:-}" == --release ]]; then
    release_dir="build/release-$version"
    image="$base-arm64-unnotarized.dmg"
    cp "build/$base.dmg" "$work/$image"
    "$work/sign-update" --release "$work/previous.plist" "$work/$image" "$work/velvet-update.json"
    mkdir -p "$release_dir"
    mv "$work/$image" "$work/velvet-update.json" "$release_dir/"
    shasum -a 256 "$release_dir/$image" "$release_dir/velvet-update.json"
fi
