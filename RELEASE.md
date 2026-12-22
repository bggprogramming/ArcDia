# ArcLook preview checks

This repository distributes source for Apple silicon Macs. It includes a sample setup preview and the standalone offline recovery tool. Personal browser icons, real sidebar files, profiles and compiled applications are excluded.

## What was tested

On an Apple silicon Mac running macOS 26.6, we tested the [source installation](README.md#install) and the optional browser changes separately.

- **Build and recovery.** The source launcher built and opened Setup. The 28 Python tests, JavaScript recovery tests and native AppKit checks passed. Offline Chromium exported the sample bookmarks, selected links, themes and an archive without making HTTP requests.
- **Incognito and icons.** Offscreen tests checked that private windows kept their native controls and badge. ArcLook excluded the simulated private window from tab snapshots, search and undo without reading its tabs. Offscreen checks rendered selected and unselected tab and history icons in light and dark search results.
- **Installation and rollback.** Setup’s helper verified the pinned DiaTweaks 1.2.5 download, then built and registered six features on disposable copies of Dia 1.62.2 and 1.63.0. Reapplying and restoring the preset preserved unrelated settings. The restored official apps passed signature and macOS assessment checks.
- **Updates.** The patcher staged and applied the update from Dia 1.62.2 to 1.63.0 in an isolated folder and restored official Dia 1.63.0.

The isolated tests used separate preferences, ad hoc signing and a simulated browser-closed check. They did not launch the patched copies, change a real profile or exercise Keychain prompts. An earlier personal build launched on Dia 1.62.2 with a modified DiaTweaks build. Live testing of these changes on a clean second Mac remains open.

See the [test commands](GUIDE.md#test) and [installation warning](GUIDE.md#start-here). The repository ships source under the [MIT license](LICENSE). Setup builds locally without Developer ID signing or Apple notarization.

## Remaining checks on a disposable Mac account

| Scenario | Expected result |
| --- | --- |
| Recover with Arc closed | Counts reconcile, tabs stay in order and HTML imports into a blank profile |
| Install over existing settings | Doctor reports prerequisites. Setup prints a recovery point. Unrelated switches remain unchanged |
| Newly opened Dia | No safe mode. Address bar is in the sidebar. Only one command bar opens |
| Switch spaces | Light and dark themes stay legible. Reduce Motion suppresses space animations |
| Open Incognito | The private indicator and native controls stay visible. Private tabs never enter regular search or undo. |
| Filter tabs | Two tabs at the same URL stay independently selectable. A missing match never launches a web search |
| Go offline | Tab, command, history and bookmark filters still work |
| Close and undo | Reopening a tab does not steal focus from an unrelated window |
| Add a malformed theme | The default palette appears without an exception |
| Restore the recovery point | Original settings and source files are back after relaunch |
| Update Dia | Confirm the patched copy launches and the official backup is intact |

Record actual results and versions before making compatibility claims. Report only counts and sanitized reproduction steps.
