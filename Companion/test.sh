#!/bin/bash
# Run without arguments to exercise the views with synthetic data only.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/arclook-tests.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -target arm64-apple-macosx14.0 -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$scratch/modules}" \
  -parse-as-library Bridge.swift Palette.swift Views.swift Shortcuts.swift Controller.swift Checks.swift -o "$scratch/checks"
"$scratch/checks" "$@"
