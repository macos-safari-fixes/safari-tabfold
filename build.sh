#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
dest="${1:-$PWD/build}"
mkdir -p "$dest"
if [[ -e "$dest/TabFold.app" ]]; then
  echo "TabFold.app already exists. Choose another output folder or move that copy first." >&2
  exit 1
fi
cache="${SWIFT_MODULE_CACHE_PATH:-$tmp/Modules}"
app="$tmp/TabFold.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -module-cache-path "$cache" Artwork/Icon.swift -o "$tmp/icon"
"$tmp/icon" "$app/Contents/Resources/TabFold.icns"
target="$app/Contents/MacOS/TabFold"
compile_tabfold() {
  xcrun swiftc -swift-version 5 -warnings-as-errors -O -whole-module-optimization \
    -module-cache-path "$cache" -target "$1-apple-macos13.0" -module-name TabFold Sources/*.swift -o "$2"
}
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
  compile_tabfold arm64 "$tmp/arm64"
  compile_tabfold x86_64 "$tmp/x86_64"
  xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$target"
else
  compile_tabfold "$(uname -m)" "$target"
fi
cp LICENSE "$app/Contents/Resources/LICENSE"
codesign --force --sign - --timestamp=none --options runtime "$app"
codesign --verify --strict --verbose=2 "$app"
mv "$app" "$dest/"
echo "Built $dest/TabFold.app"
