#!/bin/bash
# The official Node.js darwin-arm64 binary, pinned, as build/node/node: MacShack prepares and signs it on the device
# (host/ShackNode.m), and the Mac builds and checks use it instead of whatever node the Mac has. 22 is an LTS line
# (maintenance until April 2027); Heroic's backend needs 22 or newer. The same download's corepack goes to
# build/node-corepack (beside, so build/node stays node and text files): heroic-kit/build.sh gets pnpm through it.
set -euo pipefail
cd "$(dirname "$0")/../.."
V=22.24.0
SHA=3c50870c74752340f1413be9b5005f1b1d71dbbe8e1a890a9425568614a75b5b
OUT=build/node
CP=build/node-corepack
if [ -x "$OUT/node" ] && [ "$(cat "$OUT/VERSION" 2>/dev/null)" = "$V" ] && [ -f "$CP/dist/corepack.js" ]; then exit 0; fi
F=node-v$V-darwin-arm64.tar.gz
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
curl -sfL -o "$T/$F" "https://nodejs.org/dist/v$V/$F"
echo "$SHA  $T/$F" | shasum -a 256 -c - >/dev/null
tar -xzf "$T/$F" -C "$T" "node-v$V-darwin-arm64/bin/node" "node-v$V-darwin-arm64/LICENSE" \
  "node-v$V-darwin-arm64/lib/node_modules/corepack"
mkdir -p "$OUT"
install -m 755 "$T/node-v$V-darwin-arm64/bin/node" "$OUT/node"
install -m 644 "$T/node-v$V-darwin-arm64/LICENSE" "$OUT/LICENSE"
rm -rf "$CP"
mv "$T/node-v$V-darwin-arm64/lib/node_modules/corepack" "$CP"
echo "$V" > "$OUT/VERSION"
