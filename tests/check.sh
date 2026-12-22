#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dp="${DIATWEAKS_SRC:-$HOME/DiaTweaks}/src/dylib"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
clang -fobjc-arc -O2 -I. -I"$dp" -framework AppKit -framework QuartzCore -framework Carbon -framework ImageIO -lsqlite3 \
    -x objective-c tests/Checks.inc "$dp/StdPatch/Views.m" "$dp/StdPatch/Hook.m" \
    Button.m tests/CommandBarChecks.m Folder.m -o "$build/checks"
"$build/checks"
