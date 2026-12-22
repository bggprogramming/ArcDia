#!/bin/bash
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
out="${1:-$PWD/../build}"
mkdir -p "$out"
scratch="$(mktemp -d "$out/.building.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/ArcLook.app"
[[ ! -e "$out/ArcLook.app" && ! -L "$out/ArcLook.app" ]] || { echo "Choose an empty output folder." >&2;exit 1; }
[[ -f /Applications/Dia.app/Contents/Resources/Dia.sdef ]] || { echo "Install official Dia in Applications first." >&2; exit 1; }
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
osacompile -o "$app/Contents/Resources/Dia.scpt" Dia.applescript
xcrun swiftc -target arm64-apple-macosx14.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" -O Bridge.swift Palette.swift Views.swift Shortcuts.swift Controller.swift main.swift -o "$app/Contents/MacOS/ArcLook"
codesign --force --sign - --options runtime --entitlements ArcLook.entitlements "$app"
codesign --verify --strict "$app"
mv -n "$app" "$out/ArcLook.app"
test ! -e "$app"
echo "Built $out/ArcLook.app"
