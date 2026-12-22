#!/bin/bash
# Run after installing ArcLook. Quit the browser first.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
fail() { echo "$*" >&2; exit 1; }

support="${DIAPATCH_HOME:-$HOME/Library/Application Support/DiaPatches}"
domain="${DIATWEAKS_DOMAIN:-com.diapatches}"
tool="$support/bin/diapatch"
case "${1:-}" in
    '') target=Arc ;;
    --undo) target=Dia ;;
    *) fail "Usage: ./arc-app.sh [--undo]" ;;
esac
[[ -x "$tool" && -f "$support/dia-app" && -d "$support/local/ArcLook" ]] ||
    fail "Install DiaTweaks and run python3 arclook.py install first."
app=$(cat "$support/dia-app")
destination="$(dirname "$app")/$target.app"
plist="$app/Contents/Info.plist"
read_key() { plutil -extract "$2" raw -o - "$1"; }
[[ "$app" = /* && ! -L "$app" && -f "$plist" &&
   "$(read_key "$plist" CFBundleIdentifier)" = company.thebrowser.dia &&
   "$(read_key "$plist" DiaPatches)" = true ]] || fail "Expected Dia patched by DiaTweaks at $app."
[[ "$app" = "$destination" || ( ! -e "$destination" && ! -L "$destination" ) ]] ||
    fail "Move $destination aside in Finder first. Nothing was replaced."
[[ -w "$(dirname "$app")" && -w "$support/dia-app" ]] || fail "Can't rename Dia or update its location."
[[ ! -e "$support/staged/Dia.app" && ! -e "$support/staged/DiaTweaks" ]] ||
    fail "Finish the pending DiaTweaks update first."
status=0
/usr/bin/pgrep -x Dia >/dev/null || status=$?
[[ "$status" = 1 ]] || fail "Check that $app is closed before continuing."
[[ ! -L "$support/dia-app" && ! -L "$support/local" && ! -L "$support/app-icons" ]] ||
    fail "Unexpected link in the installation directory."
if [[ "$target" = Arc ]]; then
    # Icons are personal, opt-in assets and never bundled with the source.
    assets="${ARCLOOK_ICONS:-$PWD/branding}"
    for name in AppIconArc.png AppIconArc.car; do
        [[ -s "$assets/$name" && ! -L "$assets/$name" ]] ||
            fail "Missing local $name. Set ARCLOOK_ICONS to a folder with both authorized assets."
    done
    [[ -f "$support/app-icons/icons.plist" && ! -L "$support/app-icons/icons.plist" ]] ||
        fail "DiaTweaks icon catalog is missing."
    level=0
    if [[ -f "$support/safe-mode.plist" ]]; then level=$(read_key "$support/safe-mode.plist" level); fi
    [[ ! -f "$support/paused" && "$level" = 0 ]] || fail "Resume DiaTweaks and leave safe mode first."
fi
export DIAPATCH_APP="$app"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
builder="$tool"

if [[ "$target" = Arc ]]; then
    # Set the display name before DiaTweaks signs its copy. Keep the executable,
    # bundle identifier and CFBundleName intact so Dia still finds its profiles.
    checkout=$(cat "$support/source-dir" 2>/dev/null || echo "$HOME/DiaTweaks")
    src="${DIATWEAKS_SRC:-$checkout}/src/diapatch"
    [[ -f "$src/main.m" ]] || fail "Set DIATWEAKS_SRC to your DiaTweaks checkout."
    cp -R "$src" "$tmp/src"
    sed -i '' '/info\[@"DiaPatches"\] = @YES;/a\
    info[@"CFBundleDisplayName"] = @"Arc";
' "$tmp/src/main.m"
    grep -Fq 'info[@"CFBundleDisplayName"] = @"Arc";' "$tmp/src/main.m" ||
        fail "This version of DiaTweaks uses a different app builder."
    builder="$tmp/diapatch"
    clang -arch arm64 -fobjc-arc -O2 -framework AppKit -framework CoreGraphics -framework Security \
        "$tmp"/src/*.m -o "$builder"

    icons="$support/app-icons"
    menu="$support/local/ArcMenuName.m"
    for file in "$menu" "$icons/AppIconArc.car" "$icons/AppIconArc.png"; do
        source="$assets/$(basename "$file")"
        if [[ "$file" == "$menu" ]]; then source=branding/ArcMenuName.m; fi
        [[ ! -L "$file" ]] || fail "Unexpected link at $file."
        if [[ -e "$file" || -L "$file" ]]; then
            cmp -s "$file" "$source" || fail "Move the different local copy of $file aside first."
        else
            cp "$source" "$file"
        fi
    done
    if ! plutil -p "$icons/icons.plist" | grep -F '"AppIconArc"' >/dev/null; then
        plutil -insert 0 -json '{"name":"AppIconArc","section":"Dia","title":"Arc"}' "$icons/icons.plist"
    fi
    "$tool" local build ArcMenuName
    icon=AppIconArc
    enabled=true
else
    icon=AppIcon
    enabled=false
fi

# DiaTweaks reads the icon selection at build time. Restore it if the build fails.
old_icon=$(defaults read "$domain" appIconChoice 2>/dev/null || echo AppIcon)
old_enabled=$(defaults read "$domain" appIcon 2>/dev/null || echo 0)
applied=no
renamed=no
cleanup() {
    if [[ "$applied" != yes ]]; then
        defaults write "$domain" appIconChoice -string "$old_icon"
        defaults write "$domain" appIcon -bool "$old_enabled"
        if [[ "$renamed" = yes && ! -e "$app" && -d "$destination" ]]; then
            mv -n "$destination" "$app"
            printf '%s' "$app" > "$support/dia-app"
        fi
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
defaults write "$domain" appIconChoice -string "$icon"
defaults write "$domain" appIcon -bool "$enabled"
"$builder" build
staged="$support/staged/Dia.app/Contents/Info.plist"
if [[ "$target" = Arc ]]; then
    [[ "$(read_key "$staged" CFBundleDisplayName)" = Arc &&
       "$(read_key "$staged" CFBundleIconName)" = DiaChosenIcon ]] ||
        fail "DiaTweaks couldn't prepare the Arc name and icon. Check safe mode and App Icon."
fi
if [[ "$app" != "$destination" ]]; then
    mv -n "$app" "$destination"
    [[ ! -e "$app" ]] || fail "Couldn't rename $app."
    renamed=yes
    printf '%s' "$destination" > "$support/dia-app"
fi
DIAPATCH_APP="$destination" "$tool" apply --dia
applied=yes
defaults write "$domain" arcMenuName -bool "$enabled"
echo "Open $destination"
