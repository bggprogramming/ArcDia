# ArcLook for Dia on Mac

## Set up the companion

1. Open the current [official Dia](https://www.diabrowser.com/download) from **Applications**. Use a regular window. In **View**, turn **Show Tabs in Sidebar** on and **Auto-Hide Tabs** off. Leave the sidebar visible.
2. On Apple silicon with macOS 14 or later, open Terminal in the extracted project folder. Run `bash Start.command`. The script checks Dia, then uses [Apple’s Command Line Tools](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) to build and locally sign ArcLook. There is no prebuilt installer.
3. Review the local artwork option, choose **Connect to Dia** and allow Automation if you want tab control. Drag the right edge of ArcLook to cover the width of the native sidebar.
4. Keep the resulting **ArcLook.app**. Terminal prints its location under `build`. Open that same app next time. A new build can require new macOS permission.

## Arc View

Arc View uses page fullscreen to hide Dia’s toolbar. ArcLook shows the site address above your favorites. This works one page at a time.

1. Open **ArcView.html** from the extracted folder. It runs offline. Review the script and click **Copy bookmark address**.
2. Bookmark a regular web page in Dia. Name the new bookmark **Arc View** and save it in **Bookmarks Bar**. In **Bookmarks → Manage Bookmarks**, right-click the new bookmark, choose **Edit Address**, paste and press Return. Paste only in the bookmark editor.
3. In the connected window, open a page you trust at 100% zoom. Press **⇧⌘B** if the bookmarks bar is hidden. Click **Arc View** on that bar. Using the Bookmarks menu instead can open a blank tab. Wait for Dia’s fullscreen notice to clear.
4. Click the address or press **⌘L** to edit the full URL. The link icon copies it. **Escape** closes an open panel, then **Escape** exits fullscreen. Press **⇧⌘B** again to hide the bookmarks bar.

The bookmark adjusts page spacing and temporarily prefixes the page title with `[Arc View]`. It makes no network requests. ArcLook reads the URL from Dia. A page can change its own title or draw a fake address, so **exit fullscreen to verify the site and its permissions in Dia**.

Navigation or a tab switch can end Arc View. Click the bookmark again to restart it. Some sites block scripts, change the title or use layouts that overlap the sidebar. Press Escape if the layout looks wrong. Ordinary Mac fullscreen and fullscreen video do not activate Arc View.

## Controls

- **⌘T** or **New Tab** opens a blank command bar. Type a title, site or profile to switch tabs. Select the last row to open a website or Google search in a new tab.
- **⌘L** or the magnifying glass beside the profile selects the current web address in the same command bar. Copy with **⌘C** or type a new address or search and press Return to navigate the current tab. The link icon copies the current URL.
- Use ↑ and ↓ to pick a result. **⌘Return** submits the address or search directly. Escape or the same shortcut again closes the panel.
- In normal view Dia shows the address, site details and permissions. The sidebar address appears only in Arc View.
- Click a favorite, pin, folder or tab. Hover an ordinary tab for its close button. The dots along the bottom switch profiles. Use Dia itself to rearrange tabs and edit pins.
- ArcLook floats over one window and hides when you leave it. To change windows or reconnect after restarting Dia, use the sidebar icon in the Mac menu bar → **Connect front Dia window**. The same menu can give ⌘T or ⌘L back to Dia individually. Shortcuts apply while the connected window is in front.

## Privacy and limits

The companion uses Dia’s AppleScript interface. macOS Automation grants control of Dia. ArcLook requests tab titles, addresses and profile names, switches tabs and profiles, navigates the selected tab, and opens or closes tabs. Search includes profiles in the connected window. Use a regular window only. ArcLook cannot reliably identify private windows.

The optional local artwork setting reads Arc’s **StorableSidebar.json** for gradients and pinned folder paths, and looks for icons in Dia’s local **Favicons** databases across profiles. Matching uses space names and pinned URLs. Missing icons get a colored initial. Disable this option at launch to skip those reads.

Typing filters tabs locally. Submitting a web search sends the query to Google through Dia. This leaves Dia’s preferred search engine unchanged. ArcLook uses window positions to place the panel. It needs no Accessibility, Screen Recording, extension, custom updater or changes to Dia’s signature.

This is a recreation. In normal view Dia draws the window frame, toolbar and security indicators. Arc’s history suggestions, Library, drag and drop and exact animations are outside this preview. If the panel overlaps a page, drag its right edge or quit from the menu bar. Future changes to Dia can affect compatibility.

## For agents

1. Read the source and run `bash Start.command --check`. If checks fail, explain the failure. Keep the official app, its updater and macOS protections intact. Use the recovery section below for an old patch.
2. Check the sidebar settings above. Preserve existing profiles, open tabs, colors and privacy settings. Do not import data or install a login item. Confirm **Automatically update Dia** in **Settings → Advanced**.
3. Run `bash Start.command` once. Give the user the path to the built app. Leave the connection options and system prompt to them. Verify **⌘T** opens an empty panel and **⌘L** selects the current web address. Press Escape after each check. Keep personal tab titles and URLs out of reports.
4. For Arc View, add the bookmark from the local file to the current regular profile. Preserve existing bookmarks. Test on a trusted page, check the address above favorites and use Escape to restore the toolbar. Restore the bookmarks bar setting. Leave developer mode and browser protections alone.

## Switch from the old version

If you used the earlier ArcLook patch, opening this page alone will not remove it. Quit the modified browser first. Save work and close private tabs when ready.

- If your modified browser was a separate copy, open the official **Dia** in Applications. Check that the Dock and default web browser point there. Keep the modified copy closed.
- If the installed Dia itself was patched, use **Restore a previous setup → Restore official Dia** in your previous Setup app, or follow the [DiaTweaks removal guide](https://github.com/JaceThings/DiaTweaks#uninstall). Back up your profile first. The signing certificate and support files can remain after restoration.
- Check **Dia → Settings → Advanced → Automatically update Dia** and use **Dia → Check for Updates**. The menu may say **Install Update** when an update is ready.

## Optional colors only

Open **ArcLook.html** to preview a theme without installing the companion or granting Automation. You can use this preset independently.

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

## Undo

Exit fullscreen and delete the **Arc View** bookmark if you added it. Choose **Quit ArcLook** from the menu bar to reveal Dia’s own sidebar and restore its shortcuts. Remove the built app if you no longer want it. You can revoke access in **System Settings → Privacy & Security → Automation**. Restore any sidebar or optional color settings you changed.

**Arc-Recovery.html** is a separate offline tool for bookmark or archive exports. Keep downloaded exports private. See [release checks](RELEASE.md).
