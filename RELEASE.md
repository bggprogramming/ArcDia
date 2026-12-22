# Native appearance checks

Tested with the official Dia for Mac on Apple silicon, December 22, 2026.

- Switched from a separate modified copy to the signed Dia 1.62.2. Two windows reopened in sidebar mode. The tab counts for six profiles in each window matched before and after the switch.
- Installed 1.63.0 using Dia’s own updater. Checked the vendor signature, macOS assessment, hardened runtime and automatic update setting. Confirmed the expected sidebar, top insertion, toolbar color, Peek and emoji settings after the update.
- Confirmed the Light appearance and hidden bookmarks bar, then checked profile color intensity in the native dial.
- The offline matcher handled two saved gradients and two unthemed spaces. Tested widths from 320 to 1440 pixels in Chromium. No HTTP requests were made. The colors are estimates and can look different on other displays.

On a Mac with Dia, run `bash Start.command --check` to inspect the app without opening the preview. This checks local signing and update defaults. Confirm the active switch in **Settings → Advanced**. A successful check does not guarantee a future update.

For contributors with Node and jsdom, run the two offline test suites.

```sh
node tests/appearance.test.cjs
node tests/recovery.test.cjs
```

The preset uses the English menu names in Dia 1.63.0. Other languages, a clean second Mac and future versions have not been verified.
