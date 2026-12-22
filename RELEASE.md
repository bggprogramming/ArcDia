# ArcLook preview checks

This repository distributes source for Apple silicon Macs. It includes a sample setup preview and the standalone offline recovery tool. Personal browser icons, real sidebar files, profiles and compiled applications are excluded.

## Tested locally

- On macOS 26.6, a personal build based on Dia 1.62.2 and DiaTweaks 1.2.5 loaded the six ArcLook features and opened four profiles in sidebar mode. This run used a separate, locally signed browser copy and a modified DiaTweaks build that preserved quarantine flags and screen recording permissions.
- The standard Setup path uses the installed DiaTweaks tools or the pinned upstream release. It can modify the installed Dia application. The personal build test does not establish that a first install and full restore will work on a clean Mac.
- The Python, JavaScript and native test suites exercise link filtering, recovery, settings snapshots, rollback, sidebar layout and tab search. Setup tests use temporary directories and simulated preferences. See the [test commands](README.md#test).
- The setup app has no Developer ID signature or Apple notarization. Read the [installation warning](README.md#start-here) before using the optional browser modifications.

## Before distributing a packaged app

- [ ] Confirm distribution terms and choose a repository-wide license. Retain all applicable third-party notices.
- [ ] Build on a clean Mac, sign with Developer ID, notarize the setup app and test the downloaded ZIP on another Mac.
- [ ] Verify the pinned download and the official app restore path, including its updater.

## On a disposable Mac account

| Scenario | Expected result |
| --- | --- |
| Recover with Arc closed | Counts reconcile, tabs stay in order and HTML imports into a blank profile |
| Install over existing settings | Doctor reports prerequisites. Setup prints a recovery point. Unrelated switches remain unchanged |
| Newly opened Dia | No safe mode. Address bar is in the sidebar. Only one command bar opens |
| Switch spaces | Light and dark themes stay legible. Reduce Motion suppresses space animations |
| Filter tabs | Two tabs at the same URL stay independently selectable. A missing match never launches a web search |
| Go offline | Tab, command, history and bookmark filters still work |
| Close and undo | Reopening a tab does not steal focus from an unrelated window |
| Add a malformed theme | The default palette appears without an exception |
| Restore the recovery point | Original settings and source files are back after relaunch |
| Update Dia | Confirm the patched copy launches and the official backup is intact |

Record actual results and versions before making compatibility claims. Report only counts and sanitized reproduction steps.
