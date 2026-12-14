#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The Heroic kit, from its public sources (VERSIONS) to one zip, which MacShack downloads separately (it is GPL-3.0 and
# never rides in the app):
#   heroic-kit/build.sh [--out DIR]   ->   DIR/heroic-kit-<KIT_VERSION>.zip (DIR defaults to build/heroic-kit)
# Heroic Games Launcher is cloned at its pinned tag into build/heroic-kit/src and built by its own package build with
# MacShack's changes (patches/heroic/), so electron and child_process resolve to MacShack's stand-ins (shell/), each
# build lists the npm files it bundled, and the preload is built for MacShack's web view. Commit first: SOURCE names the committed heroic-kit/ folder; DIRTY_OK=1 builds
# from uncommitted changes for a try, never a release. The zip holds:
#   the root    Heroic's renderer build (index.html, assets, and the public files: locales, icons, presets), where
#               Heroic's backend looks for the public files when packaged: the folder above backend/
#   backend/    main.js, Heroic's backend and its dependencies as one CommonJS file
#   macshack/   what MacShack's host injects into Heroic's page at document start, in this order: heroic-bridge.js (the
#               IPC bridge, shell/bridge/) and preload.js (Heroic's preload with MacShack's <webview> stand-in)
#   python/     the stand-ins of python/ with gogdl, nile, legendary and their pure-Python dependencies
#               (python/fetch_tools.sh); legendary's and nile's native pycryptodomex is not here: MacShack embeds it
#               in the app (python/Crypto stands in for it under PyCrypto's name, for nile)
#   LICENSES/   Heroic's COPYING, gogdl's and nile's LICENSE, Node's LICENSE, legendary's and the Python dependencies' license
#               files (from their wheels' .dist-info), and in npm/ those of every npm package bundled into backend/ and
#               frontend/ (npm_licenses.js)
#   VERSIONS    the pins it was built from
#   SOURCE      where the kit's complete source is: heroic-kit/'s git tree id in MacShack's repository, and every pin
# Builds with the pinned Node (prep/node/fetch_node.sh) and the pnpm Heroic names, through that Node's corepack;
# never the Mac's own node. Prints the zip's sha256 last.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
work=$root/build/heroic-kit
out=$work
while [ $# -gt 0 ]; do
  case $1 in
    --out) out=${2:?--out needs a folder}; shift 2 ;;
    *) echo "usage: heroic-kit/build.sh [--out DIR]" >&2; exit 2 ;;
  esac
done
mkdir -p "$out"
out=$(cd "$out" && pwd)
. "$here/VERSIONS"
dirty=$(git -C "$here" status --porcelain -- .)
[ -z "$dirty" ] || [ -n "${DIRTY_OK:-}" ] || { echo "==> heroic-kit/ has uncommitted changes: commit first" >&2; exit 1; }
kit_tree=$(git -C "$here" rev-parse HEAD:./)
[ -n "$kit_tree" ] || { echo "==> no commit for heroic-kit/ (commit first)" >&2; exit 1; }

# gogdl's, nile's, legendary's and Node's pins live in the scripts that fetch them: they must be the ones VERSIONS names.
grep -qx "GOGDL_TAG=$GOGDL_TAG" "$here/python/fetch_tools.sh" && grep -qx "GOGDL_COMMIT=$GOGDL_COMMIT" "$here/python/fetch_tools.sh" ||
  { echo "==> python/fetch_tools.sh does not pin gogdl $GOGDL_TAG ($GOGDL_COMMIT) as VERSIONS does" >&2; exit 1; }
grep -qx "NILE_URL=$NILE_URL" "$here/python/fetch_tools.sh" &&
  grep -qx "NILE_TAG=$NILE_TAG" "$here/python/fetch_tools.sh" &&
  grep -qx "NILE_COMMIT=$NILE_COMMIT" "$here/python/fetch_tools.sh" ||
  { echo "==> python/fetch_tools.sh does not pin nile $NILE_TAG ($NILE_COMMIT) as VERSIONS does" >&2; exit 1; }
grep -qx "LEGENDARY_URL=$LEGENDARY_URL" "$here/python/fetch_tools.sh" &&
  grep -qx "LEGENDARY_TAG=$LEGENDARY_TAG" "$here/python/fetch_tools.sh" &&
  grep -qx "LEGENDARY_COMMIT=$LEGENDARY_COMMIT" "$here/python/fetch_tools.sh" ||
  { echo "==> python/fetch_tools.sh does not pin legendary $LEGENDARY_TAG ($LEGENDARY_COMMIT) as VERSIONS does" >&2; exit 1; }
grep -qx "V=$NODE_VERSION" "$root/prep/node/fetch_node.sh" && grep -qx "SHA=$NODE_SHA256" "$root/prep/node/fetch_node.sh" ||
  { echo "==> prep/node/fetch_node.sh does not pin Node $NODE_VERSION as VERSIONS does" >&2; exit 1; }
"$root/prep/node/fetch_node.sh"
"$here/python/fetch_tools.sh"

# node and pnpm first on PATH: the pinned node, and corepack's pnpm shim, which fetches the pnpm version Heroic's
# package.json names (packageManager) into build/heroic-kit/corepack.
mkdir -p "$work/bin"
ln -sf "$root/build/node/node" "$work/bin/node"
ln -sf "$root/build/node-corepack/dist/pnpm.js" "$work/bin/pnpm"
export PATH=$work/bin:$PATH COREPACK_HOME=$work/corepack COREPACK_ENABLE_DOWNLOAD_PROMPT=0 npm_config_update_notifier=false

# Heroic at its pin, back to the tag's files each run (node_modules and build output, ignored by git, stay), then
# MacShack's patches and stand-ins.
src=$work/src
if [ "$(git -C "$src" rev-parse HEAD 2>/dev/null)" != "$HEROIC_COMMIT" ]; then
  rm -rf "$src"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$HEROIC_TAG" "$HEROIC_URL" "$src"
  [ "$(git -C "$src" rev-parse HEAD)" = "$HEROIC_COMMIT" ] || { echo "==> $HEROIC_TAG is not the pinned commit" >&2; exit 1; }
fi
git -C "$src" reset -q --hard
git -C "$src" clean -qfd
for p in "$here"/patches/heroic/*.patch; do git -C "$src" apply "$p"; done
mkdir -p "$src/macshack"
cp -R "$here/shell/electron" "$here/shell/child_process" "$here/shell/renderer" "$here/shell/webview" "$here/shell/channel.ts" \
  "$here/shell/early.ts" "$here/shell/fetch.ts" "$here/shell/wine.ts" "$here/shell/play-options.ts" \
  "$here/shell/vite.alias.ts" "$here/shell/vite.modules.ts" "$here/shell/vite.preload.ts" "$src/macshack/"
echo "==> Heroic $HEROIC_TAG ($HEROIC_COMMIT), patched"

# --ignore-scripts: no package's install script runs (Electron's would download Electron; Heroic's prepare installs git
# hooks). The build itself is Heroic's: package.json's build script, electron-vite.
(cd "$src" && pnpm install --frozen-lockfile --ignore-scripts && pnpm run build)

kit=$work/kit
rm -rf "$kit"
mkdir -p "$kit/backend" "$kit/macshack" "$kit/python" "$kit/LICENSES"
# The renderer's output is build/ itself, and it goes at the root: packaged Heroic finds its public files (locales,
# icons, presets) in the folder above its main.js (constants/paths.ts, publicDir), as in Heroic's own build/. main/
# and preload/ are the Electron processes' builds (the preload goes to macshack/), and bin/ holds Heroic's Linux helper
# programs, which cannot run on iOS.
rsync -a --exclude /main --exclude /preload --exclude /bin "$src/build/" "$kit/"
cp "$src/build/main/main.js" "$kit/backend/main.js"
cp "$here/shell/bridge/heroic-bridge.js" "$kit/macshack/heroic-bridge.js"
cp "$src/build/preload/preload.js" "$kit/macshack/preload.js"
cp "$here"/python/*.py "$kit/python/"
rsync -a --exclude __pycache__ "$here/python/Crypto" "$kit/python/"   # nile's stand-in package
rsync -a --exclude __pycache__ --exclude '*.pins' --exclude '*.commit' --exclude gogdl.LICENSE --exclude nile.LICENSE \
  "$work/python/" "$kit/python/"
cp "$src/COPYING" "$kit/LICENSES/Heroic-COPYING"
cp "$work/python/gogdl.LICENSE" "$kit/LICENSES/gogdl-LICENSE"
cp "$work/python/nile.LICENSE" "$kit/LICENSES/nile-LICENSE"
cp "$root/build/node/LICENSE" "$kit/LICENSES/Node-LICENSE"
node "$here/npm_licenses.js" "$kit/LICENSES/npm" "$src/macshack/modules-main.txt" "$src/macshack/modules-renderer.txt"
for f in "$work"/python/*.dist-info/licenses/*; do   # requests-2.34.2.dist-info/licenses/NOTICE -> requests-NOTICE
  d=$(basename "$(dirname "$(dirname "$f")")")
  cp "$f" "$kit/LICENSES/${d%%-*}-$(basename "$f")"
done
for f in "$work"/python/*.dist-info/LICENSE*; do   # protobuf-7.37.0.dist-info/LICENSE -> protobuf-LICENSE (when not copied above)
  [ -f "$f" ] || continue
  d=$(basename "$(dirname "$f")")
  [ -e "$kit/LICENSES/${d%%-*}-$(basename "$f")" ] || cp "$f" "$kit/LICENSES/${d%%-*}-$(basename "$f")"
done
cp "$here/VERSIONS" "$kit/VERSIONS"
cat > "$kit/SOURCE" <<EOF
MacShack Heroic kit $KIT_VERSION
Built from https://github.com/Jfishin/MacShack, folder heroic-kit/ with git tree $kit_tree (git rev-parse <commit>:heroic-kit; the release heroic-kit-$KIT_VERSION points at such a commit)${dirty:+, with uncommitted changes: not a release}, with:
  Heroic Games Launcher $HEROIC_TAG ($HEROIC_COMMIT), $HEROIC_URL,
    with heroic-kit/patches/heroic/ applied and heroic-kit/shell/ as macshack/, built by its package.json build script
  the npm packages Heroic's pnpm-lock.yaml pins at that commit (LICENSES/npm/README lists the bundled ones)
  heroic-gogdl $GOGDL_TAG ($GOGDL_COMMIT), $GOGDL_URL
  nile $NILE_TAG ($NILE_COMMIT), $NILE_URL
  legendary $LEGENDARY_TAG ($LEGENDARY_COMMIT), $LEGENDARY_URL,
    as its wheel legendary_gl-$LEGENDARY_TAG-py3-none-any.whl, which heroic-kit/python/fetch_tools.sh pins by hash and
    checks against that commit
  filelock, requests, urllib3, idna, charset-normalizer, certifi, protobuf, json5 and platformdirs, the wheels heroic-kit/python/fetch_tools.sh pins
    by hash
  Node.js $NODE_VERSION (node-v$NODE_VERSION-darwin-arm64.tar.gz, sha256 $NODE_SHA256) and the pnpm Heroic's
    package.json names, through that Node's corepack
EOF

files=$(cd "$kit" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
for f in index.html locales/en/translation.json icon.png backend/main.js macshack/heroic-bridge.js macshack/preload.js \
  python/macshack_run.py python/gogdl/cli.py python/legendary/cli.py python/nile/cli.py LICENSES/nile-LICENSE LICENSES/Heroic-COPYING LICENSES/npm/README \
  VERSIONS SOURCE; do
  [ -s "$kit/$f" ] || { echo "==> the kit lacks $f" >&2; exit 1; }
done
# The zip is public: no builder's home path in any file. grep exits 1 when nothing matches; 2 is a failed search,
# which must not pass for a clean one.
leak=0
(cd "$kit" && grep -rlaF "$HOME" .) || leak=$?
case $leak in
  0) echo "==> the files above contain $HOME" >&2; exit 1 ;;
  1) ;;
  *) echo "==> the search of the kit for $HOME failed" >&2; exit 1 ;;
esac

# Fixed file times (zip records them), no extra attributes, files in a fixed order: the same inputs give the same zip.
zip=$out/heroic-kit-$KIT_VERSION.zip
rm -f "$zip"
(cd "$kit" && printf '%s\n' "$files" | tr '\n' '\0' | TZ=UTC xargs -0 touch -t 202001010000 && printf '%s\n' "$files" | TZ=UTC zip -X -q "$zip" -@)
echo "==> $zip ($(du -h "$zip" | cut -f1))"
shasum -a 256 "$zip"
