# ArcLook 0.6.1

Tested on Apple silicon with Dia 1.63.0 on December 22, 2026. The companion is built locally, signed ad hoc with the hardened runtime and run outside Dia. It has no updater or login item.

## Sidebar address preview

Hovering the profile row requests a fresh reading of the selected tab. The row shows a web host and optional port, with an HTTP prefix for plain HTTP. It omits credentials, paths, queries and fragments. Moving the pointer away restores the profile name. Clicking opens the address editor. The browser’s own toolbar remains visible.

- Verified the installed build with two regular Dia windows connected. Clicking the profile name opened the current page’s URL. Escape returned to the site preview, and leaving the header restored the profile name in the same position.
- The Swift tests cover pointer events, click targets, stale replies, a pending tab change, URL handling and layout stability. Checked the rendered sidebar at 185 and 354 points wide.
- Dia 1.63.0 provided a 1,028-pixel page area in a 1,080-pixel window on the test Mac. In an offline Chromium fixture of that size, translating the page up 52 pixels made its first row unreachable and left the page area unchanged. A separate AppKit test constrained the proposed window top to the visible screen edge. No changes to Dia or page scripts were installed.

## Windowed sidebar in 0.6.0

This version retires the per-page fullscreen bookmark. The sidebar and command bar work in an ordinary window. Dia keeps the address field and site controls at the top.

- On the development Mac, two temporary local tabs opened through ArcLook. Repeated sidebar clicks and a burst of five clicks selected the intended final tab. The existing tabs stayed in place. A click highlights the target immediately while Dia confirms the change.
- Tested pairing two regular windows with the same profiles. A request with a mismatched window ID was rejected. The first visit to the second window loaded its own tab list. Later switches reused the cached layout. An initial test lost the panel during bookmark cleanup. After adding retries, opening and closing Bookmarks, toggling the bookmarks bar and switching windows kept the sidebar available.
- Checked the calendar tile, local site icons and current-address panel. Closed temporary tabs and restored the prior windows and bookmarks bar setting.
- Offline tests exercise 60 focus and ordering changes, a redirected pin, folder and scroll restoration, two separate window states, transient read errors and isolated favicon databases. Exact-page selection, fallback to Arc, site-wide ranking and origin isolation use generated fixtures.

## Companion checks

Run these checks from the repository root on a Mac with Dia and Apple Command Line Tools.

```sh
bash Start.command --check
bash Start.command --build-only
bash Companion/test.sh
```

The Swift tests use sample tabs without connecting to Dia. They exercise registration and release of both shortcuts, dispatch command events inside the test process, and check the empty and URL-prefilled search modes, Return, arrows, Escape, host and profile matches, URL handling, rendering at two widths and message encoding.

A live test navigated a temporary local tab to a second URL without changing its ID. It rejected a different tab ID and a file URL. Closing the test tab left the original IDs and selection intact. Dia’s View menu has Auto-Hide Tabs, which controls tabs, and no separate command for hiding the navigation bar. The sidebar starts with favorites in normal view.

Live checks on the development Mac included connecting a regular window, reading favorites and pins, opening **New Tab**, seeing site icons, switching to a matching tab with Return and returning to the original tab. Opening a local test page and closing only that new tab left the original tab IDs and selection unchanged. Requests with a mismatched window ID or a stale tab ID were rejected.

The installed companion showed the current URL through the magnifying glass and an empty panel through **New Tab**. Escape dismissed each. Directly sending a key to Dia opened Dia’s own prompt. App-targeted input does not demonstrate system shortcut routing.

For a manual check with a regular web page in front, verify ⌘T starts empty and ⌘L selects the URL in the same panel. Try Escape, repeat each shortcut, resize and switch windows. Quit ArcLook and verify that the native sidebar and shortcuts are available. Recheck **Settings → Advanced → Automatically update Dia**. Private windows, multiple displays, a clean second Mac and future Dia versions are unverified.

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
