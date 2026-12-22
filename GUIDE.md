# ArcLook for Dia on Mac

Use the current [official Dia app](https://www.diabrowser.com/download). ArcLook is a set of native appearance settings and an offline color matcher. The HTML file previews choices. Apply them in Dia yourself or ask an agent with access to your Mac’s menus.

## Switch from the old version

If you used the earlier ArcLook patch, opening this page alone will not remove it. Quit the modified browser first. Save work and close private tabs when ready.

- If your modified browser was a separate copy, open the official **Dia** in Applications. Check that the Dock and default web browser point there. Keep the modified copy closed.
- If the installed Dia itself was patched, use **Restore a previous setup → Restore official Dia** in your previous Setup app, or follow the [DiaTweaks removal guide](https://github.com/JaceThings/DiaTweaks#uninstall). Back up your profile first. The signing certificate and support files can remain after restoration.
- Check **Dia → Settings → Advanced → Automatically update Dia** and use **Dia → Check for Updates**. The menu may say **Install Update** when an update is ready.

## Apply the preset

Use **⌘,** for Settings. Record the original values so you can undo the changes. Use the tabs and profiles already present. If you need to migrate, [Dia’s built-in importer](https://resources.arc.net/hc/en-us/articles/44413129117591-Move-from-Arc-to-Dia) can bring over Arc spaces, pins and folders. Skip this if they’re already there.

| Where | Setting | ArcLook |
| --- | --- | --- |
| View → Appearance | Window appearance | Light, or Dark for dark spaces |
| View | Show Tabs in Sidebar | On |
| View | Auto-Hide Tabs | Off |
| View → Show Bookmarks Bar | Visibility | Never |
| Settings → Tabs | Add new tabs to the top | On |
| Settings → Tabs | Extend website color into tab bar | Off |
| Settings → Tabs | Add emoji to new tab groups | Off |

Keep the existing URL display and security preferences. If the sidebar is hidden, show it with the toolbar button. Use the sidebar’s inner edge to adjust its width. Drag favorites to the icon row above the pins if you want to rearrange them.

### Match a space

Open **ArcLook.html** locally. Choose a swatch or select your own **StorableSidebar.json** in the color matcher. In **Settings → Profiles**, select the matching profile, choose its **Theme Color**, then click the selected color again for the intensity dial. The first swatch is neutral. Dia has eight swatches, so multi-color Arc gradients are approximations. Appearance is shared across windows. Each profile has its own tint.

## For agents

1. Verify the active application is the official vendor-signed Dia, with the hardened runtime and native updater intact. The optional `bash Start.command --check` checks the local app without opening it. Stop if the running app is a modified copy or identity is unclear.
2. Apply the table through visible controls. Read the current state before clicking a toggle. Leave any unavailable control alone. For colors, follow explicit profile choices from the user or matcher. Otherwise preserve existing profile colors.
3. Use only the permissions already available. Do not install tools, edit preference files, request system privileges, read browser databases, or import data. Keep tabs, profiles, bookmarks, privacy and update preferences unchanged.
4. Verify the final settings and report the original values for undo. Check that **Automatically update Dia** is on. If it’s off, tell the user where to enable it.

## Undo

Return each setting in the table to its previous value. Choose **View → Appearance → Automatic** to follow macOS. Use **View → Show Bookmarks Bar → On New Tab Only** if that was your previous choice. Reset any changed profile colors and intensity in Profiles. Removing the downloaded files has no effect on Dia.

## Limits and privacy

Dia draws its own toolbar, address field, search results, tab icons and window frame. ArcLook cannot move the address field into the sidebar or change search ranking. It installs no background service and needs no extension, automation grant or developer account. The matcher processes the file you select in memory. It sends no requests and does not store your data. Its copy button copies only fixed instructions and color choices, never names or URLs.

**Arc-Recovery.html** is the separate offline tool for bookmark or archive exports. Keep downloaded exports private. For release checks see [RELEASE.md](RELEASE.md).
