#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# SwiftPM can use the deployment target as the linked SDK, which opts out
# of newer native window and toolbar styles. Keep the two versions distinct.
minimum="$(plutil -extract LSMinimumSystemVersion raw Packaging/Info.plist)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
swift build -c release --product iNetflix \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk_version"
bin_dir="$(swift build -c release --show-bin-path)"
bundle="$PWD/build/iNetflix.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 644 Packaging/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
install -m 755 "$bin_dir/iNetflix" "$bundle/Contents/MacOS/iNetflix"
install -m 644 Packaging/Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements Packaging/iNetflix.entitlements "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
