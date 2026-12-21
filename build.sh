#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product iNetflix
bin_dir="$(swift build -c release --show-bin-path)"
bundle="$PWD/build/iNetflix.app"
mkdir -p "$bundle/Contents/MacOS"
install -m 755 "$bin_dir/iNetflix" "$bundle/Contents/MacOS/iNetflix"
install -m 644 Packaging/Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements Packaging/iNetflix.entitlements "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
