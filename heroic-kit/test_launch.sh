#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Presses Play on a fake installed GOG Windows game, a fake GOG Mac game, two fake Epic games (Windows, Mac) and a
# fake Amazon game in a built kit's backend, on the pinned Node
# with --jitless, against a fake host whose store tools run on the kit's own Python stand-ins (launch_check.mjs,
# launch_check.py), and checks what reaches MacShack's host_start_game. No network, no credentials: the zip is unpacked
# into a new temporary folder with a new home each run. test_build.sh runs this on the zip it builds. Python: python3
# (3.14 or later; PYTHON names another). It runs twice, each time with a new home: with the D3DMetal engine installed,
# then without it (--no-d3dm).
# Run: heroic-kit/test_launch.sh [zip] (default build/heroic-kit/heroic-kit-<KIT_VERSION>.zip; expect "heroic kit launch ok"
# twice).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/VERSIONS"
zip=${1:-$root/build/heroic-kit/heroic-kit-$KIT_VERSION.zip}
[ -f "$zip" ] || { echo "FAIL: no $zip (heroic-kit/build.sh makes it)" >&2; exit 1; }
"$root/prep/node/fetch_node.sh"
"$here/python/fetch_tools.sh" >/dev/null   # the Mac's pycryptodomex for legendary (build/heroic-kit/python-mac)
node=$root/build/node/node
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/kit" "$tmp/home" "$tmp/home-no-d3dm"
unzip -q "$zip" -d "$tmp/kit"
"$node" "$here/launch_check.mjs" "$node" "$tmp/kit" "$tmp/home"
"$node" "$here/launch_check.mjs" "$node" "$tmp/kit" "$tmp/home-no-d3dm" --no-d3dm
