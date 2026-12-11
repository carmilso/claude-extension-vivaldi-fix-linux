# claude-vivaldi

Make the official **Claude in Chrome** extension work in **Vivaldi**'s side panel.

> [!IMPORTANT]
> This project is based on [federicomameli1/claude-extension-vivaldi-fix](https://github.com/federicomameli1/claude-extension-vivaldi-fix), which itself forks the original [bigbrojake/claude-extension-vivaldi-fix](https://github.com/bigbrojake/claude-extension-vivaldi-fix). The full commit history of both is preserved here. This repository adds support for extension **1.0.112**, a tested Linux installer and an updated Windows installer.

> [!NOTE]
> This is a community patch, not affiliated with Anthropic or Vivaldi. The scripts patch a local copy of the extension you already installed from the Chrome Web Store. No Anthropic code is distributed by this repository.

## Compatibility

| Platform | Vivaldi | Extension | Status |
|----------|---------|-----------|--------|
| Linux (Arch) | 8.3.4191.52 | 1.0.112 | Tested: the panel loads and shows the Claude UI |
| Windows 11 | 8.3.4191.44 | 1.0.100 | Tested upstream; `install.ps1` was updated for 1.0.112 but not re-tested |
| macOS | — | — | Untested; `install.sh` should work. Please open an issue with your output |

## Install

### 1. Install the extension from the Chrome Web Store

Install [Claude](https://chromewebstore.google.com/detail/claude/fcoeoabgfenejglbffodgkkbkcdhcgfn) in Vivaldi as usual. The scripts copy it from your Vivaldi profile.

### 2. Run the patch script

**Linux / macOS** (requires `jq` and `python3`):

```bash
git clone https://github.com/carmilso/claude-vivaldi.git
cd claude-vivaldi
./scripts/install.sh                      # writes ~/claude-extension-vivaldi-patched
./scripts/install.sh ~/some/other/folder  # or choose the destination
```

**Windows** (PowerShell):

```powershell
git clone https://github.com/carmilso/claude-vivaldi.git
cd claude-vivaldi
.\scripts\install.ps1                     # writes %LOCALAPPDATA%\claude-extension-vivaldi-patched
.\scripts\install.ps1 -Destination C:\tools\claude-patched -Force
```

The script finds the newest copy of the extension in your Vivaldi profiles, copies it to the destination and patches it. It never modifies the original. At the end it prints the destination folder.

> [!TIP]
> Keep the destination folder somewhere permanent. Vivaldi loads the extension from it every time it starts.

### 3. Load the patched copy in Vivaldi

1. Open `vivaldi://extensions`.
2. **Disable** (do not remove) the **Claude** extension from the Chrome Web Store.
3. Turn on **Developer mode** (top right).
4. Click **Load unpacked** and select the folder the script printed.
5. Pin **Claude (Vivaldi-patched)** to the toolbar and click it. Accept the welcome screen and sign in.

Both copies share the same extension ID, so Vivaldi replaces the store copy with the patched one, and the native-messaging registration still matches.

## Usage notes

- **One tab per panel.** The panel binds to the tab that is active when you open it. To work on another tab, close and reopen the panel. If the bound tab closes, the panel rebinds to the active tab.
- **Tab groups are emulated.** Vivaldi 8.3's `chrome.tabs.group()` doesn't work, so the groups Claude uses to track its tabs are emulated and don't appear in Vivaldi's UI.

## Updating

Loading the patched copy makes Vivaldi delete the store copy's files, so the script has nothing to copy from on a second run. To update to a new extension version:

1. Remove **Claude (Vivaldi-patched)** at `vivaldi://extensions`.
2. Reinstall Claude from the Chrome Web Store.
3. Run the script again and load the new folder.

If a new version changes the extension's code, the script stops with `extension layout changed` instead of producing a broken copy. Please open an issue with the extension version.

## What the patch changes

The extension assumes Chrome's side panel. Vivaldi implements the side panel API differently, and each difference breaks the extension.

### Blank panel: no static `side_panel.default_path`

The service worker sets the panel page at runtime with `chrome.sidePanel.setOptions({ path })`. Vivaldi ignores `setOptions()` (Vivaldi bug VB-120826), so the panel opens blank. The script adds a static path to `manifest.json`:

```json
"side_panel": { "default_path": "sidepanel.html" }
```

It also removes `update_url`, so Vivaldi doesn't replace the copy with the store version, and renames the extension to **Claude (Vivaldi-patched)**. The `key` field is kept, so the extension ID (`fcoeoabgfenejglbffodgkkbkcdhcgfn`) and the native-messaging registration still match.

### 1.0.94+: "Can't reach the Claude extension"

Since 1.0.94 the panel embeds claude.ai. Vivaldi hosts side panels inside a hidden tab, which breaks two assumptions:

1. **`tabId` binding.** The service worker opens `sidepanel.html?tabId=N` through `setOptions()`, which Vivaldi ignores. Without `tabId` the panel never connects to the service worker. The script adds `vivaldi-tabid.js`, which binds the panel to the active tab on load. It never changes the panel URL, because Vivaldi 8.3 resets the panel on any URL change, even `history.replaceState`. It passes the parameters through `window.__vivaldiSearch` instead, and the extension code reads them from there.
2. **Sender checks.** The service worker treats a sender as the side panel only when `sender.tab` is undefined. In Vivaldi the panel and its claude.ai frame both have a `tab`, so every request fails with `sender is not an extension page`. The script makes these checks compare the sender URL with the extension's own pages, which still rejects content scripts and web pages.

### 1.0.112+: "Claude isn't available on this page"

1.0.112 refuses to run when `chrome.tabs.getCurrent()` returns a tab that `chrome.tabs.query()` doesn't list, unless `chrome.runtime.getContexts()` reports a `SIDE_PANEL` context. Vivaldi's panel tab is unlisted and reports no context. The script treats an unlisted tab as the side panel.

### Vivaldi 8.3+: "anchor tab group not established"

In Vivaldi 8.3, `chrome.tabs.group()` returns a group id but groups nothing: `tab.groupId` stays `-1` and `chrome.tabGroups.get()` fails. The extension tracks the tabs Claude controls with tab groups, so every browser tool fails. The script loads [`vivaldi-groups-shim.js`](scripts/vivaldi-groups-shim.js) before the service worker and the panel. It emulates `chrome.tabs.group/ungroup`, `chrome.tabGroups.get/query/update`, `groupId` on tabs and `chrome.tabs.query({groupId})`, and keeps the groups in `chrome.storage.session`.

## Troubleshooting

### "Claude extension not found in any Vivaldi profile"
Either the extension isn't installed from the Chrome Web Store, or you already loaded a patched copy and Vivaldi deleted the store copy's files. See [Updating](#updating).

### "Duplicate extension ID" when loading
The store copy is still enabled. Disable it at `vivaldi://extensions` first.

### The panel is blank or shows an error
Open `vivaldi://extensions` → **Claude (Vivaldi-patched)** → **service worker** and check the console. To inspect the panel itself, right-click inside it and choose **Inspect**. Open an issue with the errors, your Vivaldi version and the extension version.

### Harmless console warnings
These also appear in Chrome and don't affect the extension:

- `Executing inline script violates ... Content Security Policy` on `sidepanel.html`.
- `Loading the script 'https://cdn.segment.com/...'` blocked by the extension's own CSP.
- `net::ERR_BLOCKED_BY_CLIENT` for analytics requests blocked by Vivaldi's tracker blocker.

### Claude Code or Claude Desktop can't reach the extension
Desktop integrations talk to the extension through a native-messaging host, which is registered per browser. The scripts only check for it:

- **Windows:** `reg query "HKCU\Software\Vivaldi\NativeMessagingHosts\com.anthropic.claude_browser_extension"`
- **Linux:** `~/.config/vivaldi/NativeMessagingHosts/`
- **macOS:** `~/Library/Application Support/Vivaldi/NativeMessagingHosts/`

If the host is registered for Chrome but not for Vivaldi, copy its JSON manifest from Chrome's `NativeMessagingHosts` folder to Vivaldi's. [stolot0mt0m/claude-chromium-native-messaging](https://github.com/stolot0mt0m/claude-chromium-native-messaging) automates this for Chromium-based browsers.

Only one browser can be paired at a time. If tools still target Chrome, quit Chrome completely, open the Claude panel in Vivaldi and restart the desktop app.

## Credits

- [bigbrojake/claude-extension-vivaldi-fix](https://github.com/bigbrojake/claude-extension-vivaldi-fix): original project, root-cause analysis and the `side_panel.default_path` fix.
- [federicomameli1/claude-extension-vivaldi-fix](https://github.com/federicomameli1/claude-extension-vivaldi-fix): fixes for extension 1.0.94+ and Vivaldi 8.3 (tab binding, sender checks, tab group emulation). This repository is a clone of it.
- [stolot0mt0m/claude-chromium-native-messaging](https://github.com/stolot0mt0m/claude-chromium-native-messaging): native-messaging setup for Chromium-based browsers.
- Vivaldi forum threads: [Claude extension not working in Vivaldi](https://forum.vivaldi.net/topic/111283/bug-report-claude-extension-for-chrome-not-working-in-vivaldi-browser), [`setOptions` is not effective](https://forum.vivaldi.net/topic/109300/chrome.sidepanel.setoptions-is-not-effective-in-vivaldi.), [blank side panel with the `sidePanel` permission](https://forum.vivaldi.net/topic/114345/extensions-open-a-blank-sidepanel-when-declaring-the-sidepanel-permission).

If Anthropic ships a version that works in Vivaldi, or Vivaldi fixes its side panel API, this repository becomes unnecessary. Please open an issue so a notice can be added.

## License

[MIT](LICENSE). Original copyright notices are preserved.
