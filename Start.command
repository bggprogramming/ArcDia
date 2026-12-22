#!/bin/bash
# Optional macOS launcher. No installer, downloads, preference writes or browser automation.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
fail() { printf '%s\n' "$1" >&2; exit 1; }
case "${1:-}" in
  ""|--check) ;;
  *) fail 'Use bash Start.command or bash Start.command --check.' ;;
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
while IFS= read -r pid; do
  [[ -n "$pid" ]] || continue
  running=$(ps -ww -p "$pid" -o comm=)
  [[ "$running" == "$app/Contents/MacOS/Dia" ]] || fail 'A different copy of Dia is running. See GUIDE.md before continuing.'
done < <(pgrep -x Dia || true)
printf 'Verified official Dia %s, hardened runtime and automatic update defaults.\n' "$(read_key CFBundleShortVersionString)"
printf 'Confirm Automatically update Dia in Settings → Advanced.\n'
if [[ "${1:-}" != --check ]]; then
  open -a "$app" "$PWD/ArcLook.html"
fi
