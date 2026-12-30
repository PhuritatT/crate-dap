#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release -j 2
bin=$(swift build -c release --show-bin-path)
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
app="$stage/Crate.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X "$bin/Crate" "$app/Contents/MacOS/Crate"
cp -X Packaging/Info.plist "$app/Contents/"
cp -X Resources/Crate.icns Resources/CrateMark.svg LICENSE "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --sign - "$app"
codesign --verify --strict --verbose "$app"
printf '%s\n' "$app"
