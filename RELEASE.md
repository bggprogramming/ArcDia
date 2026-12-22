# Companion preview

Tested on Apple silicon with Dia 1.63.0 on December 22, 2026. The companion is built locally, signed ad hoc with the hardened runtime and run outside Dia. It has no updater or login item.

Run these checks from the repository root on a Mac with Dia and Apple Command Line Tools.

```sh
bash Start.command --check
bash Start.command --build-only
bash Companion/test.sh
```

The Swift tests use sample tabs without connecting to Dia. They cover lookup, host and profile matches, URL handling, view rendering at two widths and message encoding.

Live checks on the development Mac included connecting a regular window, reading favorites and pins, opening **New Tab**, seeing site icons, switching to a matching tab with Return and returning to the original tab. Opening a local test page and closing only that new tab left the original tab IDs and selection unchanged. Requests with a mismatched window ID or a stale tab ID were rejected.

For a manual check, try ⌘T, Escape, the compact address field, resizing and switching windows. Quit ArcLook and verify that the native sidebar and shortcuts are available. Recheck **Settings → Advanced → Automatically update Dia**. Full screen, private windows, multiple displays, a clean second Mac and future Dia versions are unverified.

## Earlier native appearance checks

Tested with the official Dia for Mac on Apple silicon, December 22, 2026.

- Switched from a separate modified copy to the signed Dia 1.62.2. Two windows reopened in sidebar mode. The tab counts for six profiles in each window matched before and after the switch.
- Installed 1.63.0 using Dia’s own updater. Checked the vendor signature, macOS assessment, hardened runtime and automatic update setting. Confirmed the expected sidebar, top insertion, toolbar color, Peek and emoji settings after the update.
- Confirmed the Light appearance and hidden bookmarks bar, then checked profile color intensity in the native dial.
- The offline matcher handled two saved gradients and two unthemed spaces. Tested widths from 320 to 1440 pixels in Chromium. No HTTP requests were made. The colors are estimates and can look different on other displays.

The signature check verifies update defaults. The active switch must be checked in Dia. A successful check cannot guarantee future updates.

For contributors with Node and jsdom, run the two offline test suites.

```sh
node tests/appearance.test.cjs
node tests/recovery.test.cjs
```

The preset uses the English menu names in Dia 1.63.0. Other languages, a clean second Mac and future versions have not been verified.
