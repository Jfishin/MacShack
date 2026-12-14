#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the Heroic kit into a new temporary folder and checks the zip: the required entries are there (the page and
# Heroic's public files at the root, where the backend looks for them), the backend bundle requires none of electron,
# electron-updater and child_process (the stand-ins replaced them), the page's bridge and MacShack's build of Heroic's
# preload are in macshack/ and the preload requires nothing and registers the <webview> stand-in, Heroic's license is
# the GPL text, the bundled npm packages' licenses are there (react's for the frontend, graceful-fs's for the backend),
# SOURCE names heroic-kit/'s git tree, legendary and filelock are in python/ with legendary's license and pycryptodomex
# is not (MacShack embeds it), and MacShack's strip is in the page (its first-open copy is there; the Stores page
# the sidebar opens lists Epic and Amazon and no Steam, and the sidebar has no Wine manager), MacShack Play's three settings cards are in the
# page, Console Mode's top bar keeps its buttons on screen, the page keeps clear of an iPhone's rounded corners and notch, and the backend offers MacShack Play (D3DMetal) among its Wines. Last, the zip's backend is started as MacShack
# starts it, with --jitless, against a fake host, and must ask for Heroic's page (test_start.sh), and Play pressed on a fake GOG
# Windows game and a fake GOG Mac game must reach MacShack's host_start_game as Play needs them (test_launch.sh). DIRTY_OK=1: a test may
# build from uncommitted changes (SOURCE then says it is not a release).
# Run: heroic-kit/test_build.sh (expect "heroic kit start ok", then "heroic kit build ok"; the build prints the zip's
# sha256 before them).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
DIRTY_OK=1 "$here/build.sh" --out "$tmp"
. "$here/VERSIONS"
zip=$tmp/heroic-kit-$KIT_VERSION.zip
[ -f "$zip" ] || { echo "FAIL: no $zip" >&2; exit 1; }
list=$(unzip -Z1 "$zip")
for e in index.html locales/en/translation.json icon.png backend/main.js macshack/heroic-bridge.js macshack/preload.js \
  python/macshack_run.py python/gogdl/cli.py python/legendary/cli.py python/legendary_gl-0.21.1.dist-info/METADATA \
  python/filelock/__init__.py LICENSES/legendary_gl-LICENSE python/nile/cli.py python/Crypto/__init__.py \
  python/zstandard.py python/google/protobuf/__init__.py python/json5/__init__.py python/platformdirs/__init__.py \
  LICENSES/nile-LICENSE \
  LICENSES/Heroic-COPYING LICENSES/npm/README VERSIONS SOURCE 'LICENSES/npm/react@[^/]*/LICENSE' \
  'LICENSES/npm/graceful-fs@[^/]*/LICENSE'; do
  grep -qx "$e" <<<"$list" || { echo "FAIL: the zip lacks $e" >&2; exit 1; }
done
! grep -q '^python/Cryptodome' <<<"$list" || { echo "FAIL: the zip carries python/Cryptodome" >&2; exit 1; }
unzip -q "$zip" backend/main.js macshack/heroic-bridge.js macshack/preload.js LICENSES/Heroic-COPYING SOURCE -d "$tmp/x"
grep -Eq '^Built from https://github.com/[^ ]+, folder heroic-kit/ with git tree [0-9a-f]{40} ' "$tmp/x/SOURCE" ||
  { echo "FAIL: SOURCE does not name heroic-kit/'s git tree" >&2; exit 1; }
for m in electron electron-updater child_process node:child_process; do
  n=$(grep -c "require(\"$m\")" "$tmp/x/backend/main.js" || true)
  [ "$n" = 0 ] || { echo "FAIL: backend/main.js still has $n require(\"$m\")" >&2; exit 1; }
done
# The preload is a plain page script: no require() left, Heroic's window.api exposed through the stand-in, its
# electron-store calls, and the <webview> stand-in on the bridge.
n=$(grep -c 'require(' "$tmp/x/macshack/preload.js" || true)
[ "$n" = 0 ] || { echo "FAIL: macshack/preload.js still calls require(" >&2; exit 1; }
for s in exposeInMainWorld storeGet __macshackIpc webview-event; do
  grep -q "$s" "$tmp/x/macshack/preload.js" || { echo "FAIL: macshack/preload.js lacks $s" >&2; exit 1; }
done
grep -q '__macshackDeliver' "$tmp/x/macshack/heroic-bridge.js" || { echo "FAIL: macshack/heroic-bridge.js is not the bridge" >&2; exit 1; }
# MacShack Play's two engines as Heroic's Wines (patches/heroic/0005-macshack-play-runner.patch).
for s in 'MacShack Play (D3DMetal)' /macshack/play/d3dm/wine; do
  grep -qF "$s" "$tmp/x/backend/main.js" || { echo "FAIL: backend/main.js lacks $s" >&2; exit 1; }
done
# Heroic's known fixes name winetricks packages, and MacShack has no winetricks
# (patches/heroic/0009-macshack-no-winetricks.patch): a log line instead of a spawn and its error box.
grep -qF "from Heroic's known fixes: MacShack Play has no winetricks" "$tmp/x/backend/main.js" ||
  { echo "FAIL: backend/main.js still runs winetricks for Heroic's known fixes" >&2; exit 1; }
# Amazon's sign-in data is redacted in Heroic's own log (patches/heroic/0010-macshack-amazon-log.patch).
for s in '<redacted by MacShack>' '["--code-verifier", "--serial", "--client-id"]'; do
  grep -qF "$s" "$tmp/x/backend/main.js" || { echo "FAIL: backend/main.js lacks $s (nile's sign-in data in Heroic's log)" >&2; exit 1; }
done
# MacShack's strip (patches/heroic/0004-macshack-strip.patch), as the minified page has it.
unzip -q "$zip" 'assets/*' index.html -d "$tmp/x"
copy='Heroic Games Launcher for Mac, packaged for iOS by MacShack. Unofficial: report problems to MacShack, not to the Heroic team.'
grep -rqF "$copy" "$tmp/x/assets" || { echo "FAIL: the page lacks MacShack's first-open copy" >&2; exit 1; }
# MacShack Play's settings in a Windows game's Advanced settings (patches/heroic/0006-macshack-play-settings.patch).
for s in 'MacShack Play: display' 'MacShack Play: compatibility' 'MacShack Play: controls'; do
  grep -rqF "$s" "$tmp/x/assets" || { echo "FAIL: the page lacks $s" >&2; exit 1; }
done
# Console Mode's top bar keeps every button on screen (patches/heroic/0007-console-top-bar-fits.patch): one-line labels,
# the filters' own row in a narrow window, where the buttons wrap as the last resort rather than run past the edge.
for s in 'font-size:1rem;white-space:nowrap' 'font-weight:var(--weight-semibold);white-space:nowrap;cursor' \
  'grid-template-areas:"logo actions" "filters filters"' '.consoleTopRight{grid-area:actions;flex-wrap:wrap;justify-content:flex-end}'; do
  grep -rqF "$s" "$tmp/x/assets" || { echo "FAIL: the page lacks Console Mode's $s" >&2; exit 1; }
done
# An iPhone's edges and MacShack's credit (patches/heroic/0008-iphone-edges-and-credit.patch): the page runs under the
# rounded corners and notch, the sidebar, the content and Console Mode keep clear of them by the insets divided by the
# page zoom, the resizer allows for the inset, and the credit has its style.
grep -qF 'viewport-fit=cover' "$tmp/x/index.html" || { echo "FAIL: the page's viewport lacks viewport-fit=cover" >&2; exit 1; }
for s in 'env(safe-area-inset-left, 0px) / var(--macshack-page-zoom, 1)' \
  '.App .Sidebar{width:calc(var(--sidebar-width) + var(--macshack-inset-left));padding-left:var(--macshack-inset-left)}' \
  '.App .content{padding-right:var(--macshack-inset-right)}' '.App .offline-message .retry-hint{right:var(--macshack-inset-right)}' \
  'padding-inline:var(--macshack-inset-left, 0px) var(--macshack-inset-right, 0px)' '.Sidebar .macshackCredit{display:block' \
  'className:"macshackCredit"' '?.paddingRight:'; do
  grep -rqF "$s" "$tmp/x/assets" || { echo "FAIL: the page lacks $s" >&2; exit 1; }
done
# The Stores page lists GOG, Epic and Amazon, and still no Zoom, Humble Bundle, itch.io or Steam.
for shown in 'storeRoute:"/store/epic"' 'storeRoute:"/store/amazon"'; do
  grep -rqF "$shown" "$tmp/x/assets" || { echo "FAIL: the page's Stores page lacks $shown" >&2; exit 1; }
done
for gone in 'storeRoute:"/store/zoom"' 'storeRoute:"/store/humble-bundle"' 'storeRoute:"/store/itchio"' 'storeRoute:"/store/steam"' 'url:"/wine-manager"'; do
  ! grep -rqF "$gone" "$tmp/x/assets" || { echo "FAIL: the page still has $gone" >&2; exit 1; }
done
head -1 "$tmp/x/LICENSES/Heroic-COPYING" | sed 's/^ *//' | grep -q '^GNU GENERAL PUBLIC LICENSE' ||
  { echo "FAIL: LICENSES/Heroic-COPYING is not the GPL" >&2; exit 1; }
"$here/test_start.sh" "$zip"
"$here/test_launch.sh" "$zip"
echo "heroic kit build ok"
