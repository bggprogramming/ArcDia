#!/bin/bash
# Verify the official Dia, then build a separate menu bar app locally.
umask 077
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
fail() { printf '%s\n' "$1" >&2; exit 1; }
case "${1:-}" in
  ""|--check|--preset|--build-only) ;;
  *) fail 'Use bash Start.command [--check | --build-only | --preset].' ;;
esac
app=/Applications/Dia.app
if [[ ! -d "$app" ]]; then app="$HOME/Applications/Dia.app"; fi
plist="$app/Contents/Info.plist"
[[ -f "$plist" && ! -L "$app" ]] || fail 'Install official Dia from https://www.diabrowser.com/download or open ArcLook.html offline.'
[[ -x "$app/Contents/MacOS/Dia" ]] || fail 'Dia is missing its executable.'
requirement='anchor apple generic and identifier "company.thebrowser.dia" and certificate leaf[subject.OU] = "S6N382Y83G"'
codesign --verify --strict -R="$requirement" "$app" || fail 'Cannot verify the official Dia signature. Follow the restore instructions in GUIDE.md.'
signature=$(codesign -dv --verbose=4 "$app" 2>&1)
[[ "$signature" == *"(runtime)"* ]] || fail 'Cannot verify the hardened runtime.'
spctl --assess --type execute "$app" || fail 'macOS could not validate this copy of Dia.'
read_key() { plutil -extract "$1" raw -o - "$plist"; }
[[ "$(read_key SUEnableAutomaticChecks)" == true && "$(read_key SUAutomaticallyUpdate)" == true ]] || fail 'Cannot confirm the official update defaults.'
if plutil -extract DiaPatches raw -o - "$plist" >/dev/null 2>&1; then fail 'See GUIDE.md to restore official Dia.'; fi
# macOS can route a new window to an already-running copy with the same bundle ID.
is_running=false
while IFS= read -r pid; do
  [[ -n "$pid" ]] || continue
  is_running=true
  running=$(ps -ww -p "$pid" -o comm=)
  [[ "$running" == "$app/Contents/MacOS/Dia" ]] || fail 'A different copy of Dia is running. See GUIDE.md before continuing.'
done < <(pgrep -x Dia || true)
printf 'Verified official Dia %s, hardened runtime and automatic update defaults.\n' "$(read_key CFBundleShortVersionString)"
printf 'Confirm Automatically update Dia in Settings → Advanced.\n'
if [[ "${1:-}" == --preset ]]; then
  open -a "$app" "$PWD/ArcLook.html"
  exit 0
fi
[[ "$app" == /Applications/Dia.app ]] || fail 'The companion requires Dia in /Applications.'
grep -q '<property name="isFavorite"' "$app/Contents/Resources/Dia.sdef" || fail 'Update Dia first. The companion requires its tab scripting interface.'
[[ "$(uname -m)" == arm64 && "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]] || fail 'Use an Apple silicon Mac with macOS 14 or newer.'
xcode-select -p >/dev/null 2>&1 && xcrun -f swiftc >/dev/null 2>&1 || fail 'Install Apple’s Command Line Tools first, or use ArcLook.html for colors only.'
if [[ "${1:-}" == --check ]]; then exit 0; fi
if [[ "${1:-}" != --build-only && "$is_running" != true ]]; then
  fail 'Open Dia in Applications and show its sidebar in a regular window first.'
fi
# Build in a fresh directory so a downloaded or stale binary cannot be launched.
[[ ! -L build ]] || fail 'Choose a fresh source folder.'
mkdir -p build
destination=$(mktemp -d "$PWD/build/Companion.XXXXXXXX")
bash Companion/build.sh "$destination"
if [[ "${1:-}" != --build-only ]]; then
  printf 'Next time, reopen the ArcLook.app above. You can keep it in your Applications folder.\n'
  open "$destination/ArcLook.app"
fi
