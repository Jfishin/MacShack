#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Starts a built kit's backend as MacShack does, on the pinned Node with --jitless (MacShack's Node always runs with it
# on iOS, which turns WebAssembly off: a plain Node run would miss what that breaks), against a fake host
# (start_check.mjs), and checks that Heroic asks for its page within 20 seconds and does not spin afterwards, and that with
# no Zoom setting yet it asks for its page zoom: 80% on an iPhone's screen (the stand-in's iPhone default), 1 on an
# iPad's screen held in portrait. The zip is unpacked into a new temporary folder, and each screen gets a new, empty
# home. test_build.sh runs this on the zip it builds.
# Run: heroic-kit/test_start.sh [zip] (default build/heroic-kit/heroic-kit-<KIT_VERSION>.zip; expect "heroic kit start ok").
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/VERSIONS"
zip=${1:-$root/build/heroic-kit/heroic-kit-$KIT_VERSION.zip}
[ -f "$zip" ] || { echo "FAIL: no $zip (heroic-kit/build.sh makes it)" >&2; exit 1; }
"$root/prep/node/fetch_node.sh"
node=$root/build/node/node
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/kit"
unzip -q "$zip" -d "$tmp/kit"
for device in iphone ipad-portrait; do
  mkdir "$tmp/home-$device"
  "$node" "$here/start_check.mjs" "$node" "$tmp/kit" "$tmp/home-$device" "$device" 20
done
