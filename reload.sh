#!/bin/bash
# Checks and builds ArcLook, then restarts Dia with it. Needs DiaTweaks (the `diatweaks` command).
# Usage: ./reload.sh [seconds to wait after Dia opens]
set -euo pipefail
cd "$(dirname "$0")" || exit 1
command -v diatweaks >/dev/null || { echo "Install DiaTweaks first: https://github.com/JaceThings/DiaTweaks" >&2; exit 1; }
SUPPORT="${DIAPATCH_HOME:-$HOME/Library/Application Support/DiaPatches}"
APP=$(cat "$SUPPORT/dia-app")
if [[ ! -x "$APP/Contents/MacOS/Dia" || "$(plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist")" != company.thebrowser.dia ]]; then
    echo "Can't find Dia at $APP. Check diatweaks status." >&2
    exit 1
fi
HEADERS="$(ls -dt ~/Library/Caches/DiaPatches/local/headers/*/ 2>/dev/null | head -1 || true)"
if [ -n "$HEADERS" ]; then
    for f in *.m; do
        clang -fsyntax-only -fobjc-arc -I"$HEADERS" "$f" || { echo "$f doesn't compile. Dia was left alone." >&2; exit 1; }
    done
fi

# Arc's site list, used to rank suggestions. It is copied from your own Arc app.
for original in /Applications/Arc.app /Applications/Arcold.app; do
    DOMAINS="$original/Contents/Resources/ARC_TopDomains.bundle/Contents/Resources/TopDomains.json"
    if [[ ! -f "$SUPPORT/arc-top-domains.json" && -f "$DOMAINS" ]]; then
        cp "$DOMAINS" "$SUPPORT/arc-top-domains.json"
    fi
done

mkdir -p "$SUPPORT/local/ArcLook"
rsync -a --delete --include='*.m' --include='*.h' --exclude='*' ./ "$SUPPORT/local/ArcLook/"
diatweaks local build

dia_running() { ps -ax -o comm= | grep -Fx "$APP/Contents/MacOS/Dia" >/dev/null; }
if dia_running; then
    osascript -e 'tell application id "company.thebrowser.dia" to quit'
    for _ in {1..30}; do dia_running || break; sleep 1; done
    if dia_running; then echo "Quit $APP before reloading." >&2; exit 1; fi
fi
open "$APP"
sleep "${1:-10}"
dia_running || { echo "Check that $APP opened successfully." >&2; exit 1; }
diatweaks status 2>&1 | grep -a "Safe mode"
