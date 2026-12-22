#!/bin/bash
# Local build launcher. No network requests, browser patches, or account changes.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$(dirname "$0")"
if [[ $(uname -m) != arm64 || $(sw_vers -productVersion | cut -d. -f1) -lt 14 ]]; then
    echo 'The sidebar requires Apple silicon and macOS 14 or later. Open Arc-Recovery.html for bookmarks.'
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo 'Apple’s Command Line Tools are needed for the sidebar. The offline bookmark tool works without them.'
    read -r -p 'Request the installer from Apple? [y/N] ' reply
    case "$reply" in
        y|Y|yes) xcode-select --install; echo 'Open Start.command again after installation.' ;;
        *) echo 'No changes made.' ;;
    esac
    exit 0
fi
echo 'Building the setup window from local source. The first build may take a minute.'
mkdir -p build
destination="$(mktemp -d "$PWD/build/Setup.XXXXXXXX")"
bash ./build-setup.sh "$destination"
open "$destination/ArcLook Setup.app"
