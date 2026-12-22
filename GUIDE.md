# ArcLook guide

[Quick setup](README.md#install) · [Shortcuts](#keyboard-guide) · [Undo](#roll-back) · [Recover tabs](#recover-tabs) · [Troubleshooting](#troubleshooting)

## Start here

| What you want | Where to start |
| --- | --- |
| Move to Dia and keep its normal protections | [Use Dia’s own importer](#move-to-dia) |
| Add ArcLook’s sidebar, keyboard controls and Library | [Open ArcLook Setup](#install) |
| Save links without installing anything | [Open the offline recovery tool](#recover-tabs) |

> **Read before installing**  The optional sidebar uses DiaTweaks. It re-signs Dia, removes the macOS hardened runtime, loads local code inside the browser and can add a signing identity to your login Keychain. Other software running as you could alter the browser or access browsing data. DiaTweaks replaces Dia’s updater. Security updates can be delayed. Installation can clear download quarantine flags on patched files and reset Dia’s screen recording permission. [Read the trade-offs](https://github.com/JaceThings/DiaTweaks#faq).

### Using a coding agent

Run `bash Start.command` from the project folder to open Setup. This builds a local app. Opening it leaves Dia unchanged. If you only want your tabs, choose **Import tabs without modifying Dia**.

If the agent says it is waiting for approval, finish in Setup. For the sidebar, choose **Review sidebar setup**, back up your profile, quit Dia, and select **Review changes**. Only click **Install ArcLook** if you accept the changes. You can close Setup before installing to leave Dia alone.

For an existing install, `/usr/bin/python3 -IB assistant.py status` checks the local state without changing it. The `activation` value is `ready` when the build needs a fresh launch and `loaded` when DiaTweaks has loaded it. A missing value means Setup cannot confirm a complete installation. A running Setup window alone does not mean the sidebar is installed.

## Move to Dia

If your Arc spaces already appear in Dia, skip the import to avoid duplicates.

1. Download [official Dia](https://www.diabrowser.com/download), open it and sign in. Choose **Arc** during onboarding. Already using Dia? Choose **Dia → Import from Another Browser… → Arc** in the menu bar.
2. Choose **Import as new profile** if prompted. Replacing an existing profile can overwrite its data. Verify your sites, pinned tabs, favorites, extensions and history.
3. Your spaces become Dia profiles. Folders become pinned tab groups. Dia can flatten nested folders. Use the offline exporter below to preserve that hierarchy separately. Easels, Boosts, payment methods and autofill need separate attention.

You can stop here. This path keeps the official app intact. [Arc’s migration guide](https://resources.arc.net/hc/en-us/articles/44413129117591-Move-from-Arc-to-Dia) explains the details and [sunset dates](https://resources.arc.net/hc/en-us/articles/44412972248471-Arc-Sunset-Key-Dates-and-What-to-Expect).

## Install

You build Setup on your Mac with Apple’s Command Line Tools. You don’t need an Apple Developer account. Building and opening Setup leaves Dia unchanged. Only install the sidebar after reading the [security warning](#start-here).

1. [Download the source ZIP](https://github.com/bggprogramming/ArcDia/archive/refs/heads/main.zip), unzip it and review the project.
2. Open **Start.command** in the extracted folder. You can also open Terminal in that folder and run `bash Start.command`. If prompted, install Apple’s Command Line Tools and run the launcher again. The first build can take a few minutes. If macOS blocks a download, leave its security settings in place.
3. Select **Review sidebar setup**. If you already have DiaTweaks, choose **Set up the sidebar** or **Review or reapply ArcLook**. Finish any import, make a private backup of your Dia profile and quit Dia with **⌘Q**.
4. Optionally match your Arc space colors and icons. Keep space names unique and consistent. The three color dots in the illustration are only a preview.
5. Review the security changes. Choose **Install ArcLook** if you accept them. Setup checks prerequisites, creates a recovery point, builds six features and verifies their registration. It leaves your default browser and original Arc app alone.
6. Choose **Open Dia**. Try **⌘T** and type **@**. Check **Settings → Patches → Local Tweaks** and **Settings → Tabs → Add new tabs to the top** if needed.

![Example of ArcLook Setup on a Mac](Setup-preview.png)

### What gets installed

On a fresh Mac, Setup checks Dia’s bundle identity, vendor signature and macOS assessment, downloads [DiaTweaks 1.2.5](https://github.com/JaceThings/DiaTweaks/releases/tag/v1.2.5) from GitHub and verifies the pinned SHA-256 in [assistant.py](assistant.py) before extracting it. DiaTweaks retains a copy of official Dia and patches the installed app. Setup uses existing DiaTweaks tools when present, so proceed only if you trust those files. It stops on a partial installation or pending update.

Setup enables local tweaks, adjusts toolbar preferences and turns off the conflicting command bar. It never needs your browser password. Review macOS prompts directly on your Mac. The preset backup covers ArcLook sources and preferences plus optional theme changes. It is separate from a profile backup.

**Updates**  Check **Settings → Home → Software Update** regularly. Quit and reopen Dia to apply updates. A source-built DiaTweaks installation may need a manual update. If an update breaks the sidebar, restore official Dia and check its version before continuing to browse.

<details>
<summary>Terminal setup for people who already have DiaTweaks</summary>

From the root of this checkout, with Dia closed, run the following commands. The plan lists proposed preference changes. Save the recovery point printed by the installer.

```sh
python3 arclook.py doctor
python3 arclook.py plan
python3 arclook.py install
```

Optional `python3 arcbridge.py --install-themes` saves the previous theme in a separate backup. The standalone preset command does not fetch or install DiaTweaks.

</details>

## Keyboard guide

Type **@** in the command bar. Use ↑ or ↓ and press Tab or Return to choose a filter. You can also type a prefix **followed by a space**. The prefix stays local even when no rows match.

| Type | Result |
| --- | --- |
| `@tabs design` | Switch between open tabs, including tabs that share a URL |
| `@here design` | Limit results to this window. Use `@tabs personal design` to search across windows by space name and title |
| `@bookmarks docs` | Only saved bookmarks |
| `@history invoice` | Matching pages from local history |
| `> downloads` | Browser menu commands |
| `= (24 + 6) × 15%` | Calculate locally. Press Return to copy 4.5 |
| ⇧⌘C | Copy the highlighted destination without opening it |
| ⌘T / ⌘L | New tab / edit the current address |
| ↑ / ↓ / Return | Move through matches and choose one |
| Tab / Esc | Accept inline completion / dismiss the bar |
| ⌘Z / ⇧⌘Z | Reopen a closed tab / close it again |

**Library** shows recent files and downloads. Hover to preview, click to browse, drag files out, or Command-click to reveal a file in Finder. Right-click Library to enable **Show Screenshots**. Turn off **Preview Files on Hover** to hide hover previews and thumbnail badges during screen sharing.

## Roll back

Quit Dia and open **ArcLook Setup → Restore a previous setup**.

- **Restore ArcLook settings** lets you choose a dated recovery point. The installer checks the saved file hashes, preserves your current settings and restores earlier sources, preferences and any captured theme. DiaTweaks stays installed.
- **Restore official Dia** verifies the saved official app and uses DiaTweaks to put it back. This disables all DiaTweaks customizations. Support files and the local signing certificate can remain. See the [DiaTweaks removal notes](https://github.com/JaceThings/DiaTweaks#uninstall).

For a manual preset rollback, run `python3 arclook.py restore RECOVERY_POINT`. Recovery points live under `~/Library/Application Support/DiaPatches/ArcLook-backups`. Separate theme backups live beside `arc-themes.json`.

## Recover tabs

**In Setup**, choose **Save sidebar** or **Save archive**. Finder reveals a private folder under `~/Library/Application Support/ArcLook Setup/Recovery`. These buttons export links only.

**Prefer a single file?** Download [Arc-Recovery.html](Arc-Recovery.html) using GitHub’s **Download raw file** button and open it in a browser. Choose **Try a sample** or drop your sidebar onto the page. Select spaces, preview links and save bookmarks. The single file works offline without Dia, Python, or DiaTweaks.

Check individual links or use **Exclude matches** to remove search results from a group.

**Prefer Terminal?** From this checkout, run a read-only inventory first.

```sh
python3 arcbridge.py
python3 arcbridge.py --export "$HOME/Arc-Recovery"
```

The export requires a new folder. Keep it private.

| File | Contents |
| --- | --- |
| `Arc-Bookmarks.html` | Importable bookmarks with favorites, spaces, pinned and open tabs, nested folders, and split views as folders |
| `arc-themes.json` | Space names, emoji, supported gradients and semantic colors |
| `counts.json` | Counts of spaces, links and any skipped or unresolved records |

Use `--sidebar "/path/to/StorableSidebar.json"` for a backup. A repeated URL in two tabs survives as two bookmarks. Broken references are counted. The exporter skips non-web links, embedded credentials and common sign-in query parameters. It cannot detect every private link. Never attach your export to a bug report.

**For a full move**, use Dia’s built-in Arc import first. Compare your spaces, pins, favorites, folders and history with Arc before renaming anything. Import the HTML only to recover missing links or you may create duplicates. The HTML does not transfer sessions, extensions, history, passwords, split geometry, or native archive state. Leave your original Arc data in place.

Sidebar recovery uses your main Arc spaces. It skips temporary Little Arc windows when Arc marks them separately. If you already imported into Dia, check for missing links before adding any bookmarks.

## Recover archived tabs

Open **StorableArchiveItems.json** from the same folder as the sidebar. Choose individual links or entire months and save **Arc-Archive.html** separately. Month folders use UTC. Unknown dates appear under **Undated**. An archive can contain years of private browsing activity. Review your selection before importing or sharing.

```sh
python3 arcbridge.py --archive
python3 arcbridge.py --archive --export "$HOME/Arc-Archive"
```

## Privacy

- Open Incognito with **⇧⌘N**. Private windows use Dia’s own address field, sidebar and shortcuts. ArcLook keeps its Library and command bar in regular windows and excludes private tabs from tab search and undo.
- ArcLook keeps suggestions local as you type. Pressing Return on a normal search still sends it to your configured engine. The default fallback is Google. Dia itself and installed extensions have their own network behavior.
- The command bar reads local tabs, bookmarks, search preferences, history and favicons. History and bookmarks use Dia’s last-used profile. Open tabs can span windows with space switchers, so check before screen sharing.
- The command bar and sidebar share site icons. ArcLook keeps native sidebar icons and fills gaps with saved artwork from Dia and Arc. A colored initial appears while an icon loads or when none is saved. Lookups use only the site origin and make no network requests.
- Library reads local download records. Screenshot folders and Spotlight screenshot queries are opt-in. Disabling the toggle stops the watchers and clears the thumbnail cache.
- Neither recovery nor installation needs a copy of your passwords. Never share Keychain prompts, cookies, full URLs, local exports or browser databases.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| Search shows globes for every site | Fully quit Dia with ⌘Q and reopen it to load the new build. Sites without saved icons show a colored initial. |
| Dia is still running | Quit with ⌘Q and choose Check again. Closing the window may leave Dia open. |
| Official app could not be verified | Reinstall Dia from its official site. Keep macOS verification enabled. |
| DiaTweaks could not download or verify | Check the connection to GitHub. A checksum mismatch stops installation. Keep the pinned digest intact. |
| Colors did not import | Uncheck colors and try again. Match the profile names or use a supported gradient. |
| Sidebar looks wrong after a Dia update | Restore official Dia or choose an earlier recovery point. |

## Test

```sh
python3 -m unittest discover -s tests -v
bash build-setup.sh "$(mktemp -d)"
DIATWEAKS_SRC="$HOME/DiaTweaks" bash tests/check.sh
# Optional DOM tests if Node and jsdom are installed
node tests/recovery.test.cjs
```

Python tests use synthetic sidebars and disposable install directories. AppKit checks include 5,000 simulated tabs, 632 sidebar widths and states, repeated URLs, Peek, undo, files and menu labels. See [test results and remaining checks](RELEASE.md) for version details.

Known limits include undo for folder edits, visibility of the active tab in a collapsed folder, and fallback styling for unsupported themes. A clean install and full rollback on a second Mac are still unverified.

## Development and licenses

ArcLook is available under the [MIT license](LICENSE). Graham Goodhart develops the Mac setup app, local tab search, and offline recovery tools.

Command sources adapt [DayPatch](https://github.com/ejthbit/daypatch) under its [MIT license](LICENSE-DayPatch.txt). Arrow and magnifier shapes credit [Feather](https://github.com/feathericons/feather) under its [MIT license](LICENSE-Feather.txt). Keep both third-party notices with copies of the code. DiaTweaks is a separate project. The ArcLook license covers neither the browsers nor their branding.
