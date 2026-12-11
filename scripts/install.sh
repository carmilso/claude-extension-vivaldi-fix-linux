#!/usr/bin/env bash
# Patch the Claude for Chrome extension so it renders correctly in Vivaldi.
#
# Tested on Linux. macOS is untested: please open an issue with your output.
#
# Copies the installed Claude extension from your Vivaldi profile to a separate
# folder, patches it (see README) and prints instructions for loading the patched
# copy as an unpacked extension.
#
# Usage: ./scripts/install.sh [destination]   (default: ~/claude-extension-vivaldi-patched)

set -euo pipefail

EXT_ID="fcoeoabgfenejglbffodgkkbkcdhcgfn"
DEST="${1:-${HOME}/claude-extension-vivaldi-patched}"

cyan()   { printf '\033[36m%s\033[0m\n' "$*"; }
green()  { printf '\033[32m%s\033[0m\n' "$*"; }
yellow() { printf '\033[33m%s\033[0m\n' "$*"; }
red()    { printf '\033[31m%s\033[0m\n' "$*"; }

step() { cyan "==> $*"; }
ok()   { green "    $*"; }
warn() { yellow "    $*"; }
err()  { red   "    $*"; }

require_cmd() {
    command -v "$1" >/dev/null 2>&1 || { err "Missing required command: $1"; exit 1; }
}

require_cmd jq
require_cmd python3
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Detect Vivaldi user data dir --------------------------------------------
case "$(uname -s)" in
    Darwin)  VIVALDI_DATA="${HOME}/Library/Application Support/Vivaldi" ;;
    Linux)
        if   [[ -d "${HOME}/.config/vivaldi"        ]]; then VIVALDI_DATA="${HOME}/.config/vivaldi"
        elif [[ -d "${HOME}/.config/vivaldi-stable" ]]; then VIVALDI_DATA="${HOME}/.config/vivaldi-stable"
        elif [[ -d "${HOME}/.config/vivaldi-snapshot" ]]; then VIVALDI_DATA="${HOME}/.config/vivaldi-snapshot"
        else err "Vivaldi config dir not found under ~/.config/"; exit 1
        fi
        ;;
    *) err "Unsupported OS: $(uname -s)"; exit 1 ;;
esac

[[ -d "$VIVALDI_DATA" ]] || { err "Vivaldi data not found: $VIVALDI_DATA"; exit 1; }

# --- Find the extension (newest version across all profiles) -----------------
step "Locating Vivaldi's installed Claude extension"
# Newest version folder (e.g. 1.0.112_0) across all profiles.
LATEST="$(find "$VIVALDI_DATA" -mindepth 4 -maxdepth 4 -type d -path "*/Extensions/${EXT_ID}/*" 2>/dev/null \
    | awk -F/ '{print $NF"\t"$0}' | sort -V | tail -n 1 | cut -f2-)"

if [[ -z "$LATEST" ]]; then
    err "Claude extension ($EXT_ID) not found in any Vivaldi profile."
    err "Install it from the Chrome Web Store in Vivaldi first, then re-run."
    err "Already loaded a patched copy? Vivaldi deletes the store copy's files (same ID):"
    err "remove the patched copy, reinstall from the store, then re-run."
    exit 1
fi

ok "Found: $LATEST"

# --- Destination -------------------------------------------------------------
step "Preparing destination: $DEST"
if [[ -d "$DEST" ]]; then
    read -r -p "Destination exists. Overwrite? (y/N) " reply
    [[ "$reply" =~ ^[yY]$ ]] || { echo "Aborted."; exit 0; }
    rm -rf "$DEST"
fi
mkdir -p "$DEST"

# --- Copy (skip _metadata CRX signature dir) ---------------------------------
step "Copying extension files"
(cd "$LATEST" && find . -mindepth 1 -maxdepth 1 ! -name '_metadata' \
    -exec cp -R {} "$DEST"/ \;)
ok "Copied to $DEST"

# --- Patch manifest.json -----------------------------------------------------
step "Patching manifest.json"
MANIFEST="$DEST/manifest.json"
tmp="$(mktemp)"
jq '
    .side_panel = { default_path: "sidepanel.html" }
    | del(.update_url)
    | .name = "Claude (Vivaldi-patched)"
' "$MANIFEST" > "$tmp"
mv "$tmp" "$MANIFEST"
ok "Added side_panel.default_path, removed update_url"

# --- Extension 1.0.94+ / Vivaldi 8.3 patches (see README) ---------------------
# tabId loader, URL-based sender checks and tab group emulation; same as install.ps1.
step "Patching panel loader, sender checks and tab groups"
cp "$SCRIPT_DIR/vivaldi-groups-shim.js" "$DEST/"
python3 -I - "$DEST" <<'EOF'
import glob, os, re, sys
dest = sys.argv[1]
def rd(p): return open(p, encoding='utf-8').read()
def wr(p, s): open(p, 'w', encoding='utf-8').write(s)
def die(m): sys.exit('    ' + m + '; extension layout changed.')

# The service worker opens sidepanel.html?tabId=N via setOptions(), which Vivaldi ignores.
# Bind the panel to the active tab instead, without touching the URL (Vivaldi 8.3 resets
# the panel on any URL change): the params go through window.__vivaldiSearch.
# shortcut: binds to the tab active when the panel opens; reopen the panel to rebind.
LOADER = r"""(function () {
  var q = new URLSearchParams(location.search);
  function boot() {
    var s = document.createElement('script');
    s.type = 'module'; s.crossOrigin = ''; s.src = '__SRC__';
    document.head.appendChild(s);
  }
  // Active tab of a normal window, never the panel's own tab (Vivaldi hosts it in a tab).
  function activeTab(cb) {
    chrome.tabs.getCurrent(function (self) {
      chrome.tabs.query({ active: true, lastFocusedWindow: true, windowType: 'normal' }, function (tabs) {
        cb(tabs.filter(function (t) {
          var u = t.url || t.pendingUrl || '';
          return (!self || t.id !== self.id) && u && !u.startsWith(location.origin);
        })[0]);
      });
    });
  }
  if (q.get('mode') === 'window') return boot();
  activeTab(function (active) {
    if (active) { q.set('tabId', active.id); window.__vivaldiSearch = '?' + q; }
    boot();
    chrome.tabs.onRemoved.addListener(function (id) {
      if (String(id) === q.get('tabId')) location.reload(); // reload rebinds to the active tab
    });
  });
})();
"""
html_p = os.path.join(dest, 'sidepanel.html')
html = rd(html_p)
m = re.search(r'<script type="module" crossorigin src="(/assets/sidepanel-[^"]+\.js)"></script>', html) or die('sidepanel module tag not found')
wr(os.path.join(dest, 'vivaldi-tabid.js'), LOADER.replace('__SRC__', m[1]))
wr(html_p, html.replace(m[0], '<script src="/vivaldi-groups-shim.js"></script><script src="/vivaldi-tabid.js"></script>'))

# Vivaldi hosts the panel (and claude.ai framed in it) in a tab, so checks for
# `sender.tab === undefined` reject it. Check the sender URL instead: still excludes
# content scripts and web pages.
in_panel = r'(void 0===\2.tab||(\2.tab.url||"").startsWith(chrome.runtime.getURL("sidepanel.html")))'
subs = {
    'search': (r'new URLSearchParams\((?:window\.)?location\.search\)', 'new URLSearchParams(globalThis.__vivaldiSearch??location.search)'),
    'sender': (r'void 0===(\w)\.tab&&(?=\1\.id===chrome\.runtime\.id)', r'(\1.url||"").startsWith(chrome.runtime.getURL(""))&&'),
    'host_info': (r'("get_sidepanel_host_info"===\w\.type\)try\{const \w=)void 0===(\w)\.tab', r'\1' + in_panel),
    'external': (r'(\(\w+\.includes\(\w\.type\)\)\{if\()void 0!==(\w)\.tab', r'\1!' + in_panel),
    # 1.0.112+: the panel refuses to run in a tab that tabs.query() doesn't list unless
    # getContexts() reports SIDE_PANEL. Vivaldi's panel tab is unlisted and reports nothing.
    'unlisted': (r'(\w)=(\w)\?"no_handover":"unlisted_not_side_panel"', r'if(!\2)return{kind:"sidePanel"};\1="no_handover"'),
    # Surface the real cause instead of a generic message when the anchor group fails.
    'anchor': (r'catch\(t\)\{return\{ok:!1,error:"anchor tab-group initialization failed"\}\}', 'catch(t){return{ok:!1,error:"anchor tab-group initialization failed: "+(t&&t.message||t)}}'),
}
hits = dict.fromkeys(subs, 0)
for f in glob.glob(os.path.join(dest, 'assets', '*.js')):
    s = orig = rd(f)
    for k, (pat, to) in subs.items():
        s, n = re.subn(pat, to, s)
        hits[k] += n
    if s != orig: wr(f, s)
print('    patched:', hits)
for k in ('search', 'sender'):
    if not hits[k]: die(k + ' pattern not found')
if not (hits['host_info'] and hits['external']):
    print('    WARNING: external sender checks not fully patched; extension layout changed.')

# Vivaldi 8.3: chrome.tabs.group() groups nothing; load the emulation shim first.
lp = os.path.join(dest, 'service-worker-loader.js')
wr(lp, "import './vivaldi-groups-shim.js';\n" + rd(lp))
EOF
ok "Added vivaldi-tabid.js loader, URL-based sender checks and tab group shim"

# --- Native messaging check (best-effort) ------------------------------------
step "Checking native-messaging host registration for Vivaldi"
case "$(uname -s)" in
    Darwin)
        NM_PATH="${HOME}/Library/Application Support/Vivaldi/NativeMessagingHosts/com.anthropic.claude_browser_extension.json"
        ;;
    Linux)
        NM_PATH="${VIVALDI_DATA}/NativeMessagingHosts/com.anthropic.claude_browser_extension.json"
        ;;
esac

if [[ -f "$NM_PATH" ]]; then
    ok "Manifest present: $NM_PATH"
else
    warn "Native-messaging host NOT registered for Vivaldi at:"
    warn "  $NM_PATH"
    warn "Claude Desktop's MCP browser tools will not reach the Vivaldi extension."
    warn "See https://github.com/stolot0mt0m/claude-chromium-native-messaging for setup."
fi

# --- Next steps --------------------------------------------------------------
echo
cyan "Done. Manual steps in Vivaldi:"
echo "  1. Open vivaldi://extensions"
echo "  2. Disable (do not remove) the existing 'Claude' extension"
echo "  3. Toggle Developer mode ON (top-right)"
echo "  4. Click 'Load unpacked' and select:"
yellow "       $DEST"
echo "  5. Pin the new 'Claude (Vivaldi-patched)' icon and click it"
