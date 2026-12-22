#!/bin/bash
# Build a local Mac app from the reviewed sources, with no network requests.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd -P)"
name="ArcLook Setup.app"
scratch=$(mktemp -d "$dest/.build.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
app="$scratch/$name"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res/branding"
cp assistant.py arclook.py arcbridge.py Arc-Recovery.html README.md GUIDE.md Setup-preview.png RELEASE.md LICENSE LICENSE-*.txt "$res/"
cp branding/ArcMenuName.m "$res/branding/"
/usr/bin/python3 -I -B - "$res" <<'PY'
import sys,shutil,plistlib
from pathlib import Path
sys.path.insert(0,str(Path.cwd()))
from arclook import SOURCES
res=Path(sys.argv[1])
for file in SOURCES:
    if Path(file).is_symlink(): sys.exit('Refusing linked source')
    shutil.copyfile(file,res/file)
metadata=dict(CFBundleName='ArcLook Setup',CFBundleExecutable='ArcLookSetup',
    CFBundleIdentifier='app.arclook.setup',CFBundleVersion='1',CFBundleShortVersionString='0.2.0',
    CFBundleIconFile='Setup.icns',CFBundlePackageType='APPL',LSMinimumSystemVersion='14.0',
    NSHighResolutionCapable=True,NSPrincipalClass='NSApplication')
(res.parent/'Info.plist').write_bytes(plistlib.dumps(metadata))
PY
cache="${SWIFT_MODULE_CACHE_PATH:-$scratch/cache}"
echo 'Building ArcLook Setup…'
xcrun swiftc -module-cache-path "$cache" -target arm64-apple-macosx14.0 -parse-as-library -O Setup.swift -o "$app/Contents/MacOS/ArcLookSetup"
xcrun swiftc -module-cache-path "$cache" -target arm64-apple-macosx14.0 SetupIcon.swift -o "$scratch/icon"
"$scratch/icon" "$res/Setup.icns"
# Ad hoc signing is for local builds only. Never ship it as a notarized release.
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
if [[ -e "$dest/$name" || -L "$dest/$name" ]]; then
    echo 'Another build is in this folder. Choose a new output directory.' >&2
    exit 1
fi
mv -n "$app" "$dest/$name"
test ! -e "$app"
printf 'Built %s\n' "$dest/$name"
