#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The Heroic kit's Python inputs, each from its public source at the pin below, into build/heroic-kit/python/ (git-ignored):
#   gogdl/        heroic-gogdl (GOG's downloader and launcher) at the tag Heroic pins, with its LICENSE as gogdl.LICENSE
#   nile/         nile (Amazon's downloader and launcher) at its tag, with its LICENSE.md as nile.LICENSE
#   legendary/    legendary (Epic's downloader and launcher) at the version Heroic pins, from its wheel, whose
#                 .dist-info must ship: legendary reads its own version from it. The wheel's legendary/ must be
#                 the tag's.
#   <packages>    the tools' pure-Python dependencies (requests and what it needs, filelock; protobuf, json5 and
#                 platformdirs for nile), as wheels pinned by hash,
#                 with their .dist-info folders (their license files)
# Pure wheels only, so the same folder runs on the Mac (for the tests) and on iOS. One already there and matching is kept.
# nile imports Crypto (PyCrypto's name) and zstandard, both native: python/Crypto/ and python/zstandard.py beside this file
# stand in for them over pycryptodomex's Cryptodome and CPython's compression.zstd, so no native wheel is needed.
# legendary also needs pycryptodomex, which is native: MacShack embeds an iOS build of it in the app (never in the kit),
# and the Mac's own wheel goes to build/heroic-kit/python-mac/ for the Mac's tests and checks only.
set -euo pipefail
GOGDL_URL=https://github.com/Heroic-Games-Launcher/heroic-gogdl.git
GOGDL_TAG=v1.4.1
GOGDL_COMMIT=e72f6912da043a6e11f35ec0c7c111c00ad94015
LEGENDARY_URL=https://github.com/legendary-gl/legendary.git
LEGENDARY_TAG=0.21.1
LEGENDARY_COMMIT=42f6bdeadde3a9526dc8eb713763476999ac217b
NILE_URL=https://github.com/imLinguin/nile.git
NILE_TAG=v1.2.0
NILE_COMMIT=1ed408ab51709e294034be7b1662288da840ff7f
# requests needs these four; charset-normalizer's py3-none-any wheel is its pure-Python build (no C speedups). filelock
# is the version legendary's uv.lock names.
REQUIREMENTS='legendary-gl==0.21.1 --hash=sha256:e1beedfaaed45ab372b7af047c092723f62a69e65666d81ffe654c61fac09e9c
filelock==3.25.2 --hash=sha256:ca8afb0da15f229774c9ad1b455ed96e85a81373065fb10446672f64444ddf70
requests==2.34.2 --hash=sha256:2a0d60c172f83ac6ab31e4554906c0f3b3588d37b5cb939b1c061f4907e278e0
urllib3==2.8.0 --hash=sha256:0cf3cae568d36aa9576b28dfb35f11328f1cb974ca7647d9475ebb86c75ac6e3
idna==3.22 --hash=sha256:31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4
charset-normalizer==3.5.3 --hash=sha256:96e268b0cbda016ac519513294fcd17032264085b600abaac58b93049477e132
certifi==2026.11.20 --hash=sha256:7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f
protobuf==7.37.0 --hash=sha256:34913c332e903b77d163aa93648243d050ad93687dae8fdd4ea88a0a88911e6f
json5==0.17.3 --hash=sha256:2c8b22a893c35cd6a3c5ccbf1dd1c7d02c25dc1b5897fea658f9bf08c2e05f9a
platformdirs==4.14.10 --hash=sha256:07e98f10d92bf06a67da3ed7c0ddaf972b44d2325294e42e63bf7ac56eb98207'
MAC_REQUIREMENTS='pycryptodomex==3.23.0 --hash=sha256:06698f957fe1ab229a99ba2defeeae1c09af185baa909a31a5d1f9d42b1aaed6'

here=$(cd "$(dirname "$0")" && pwd)
out=$here/../../build/heroic-kit/python
mkdir -p "$out"
out=$(cd "$out" && pwd)

if [ ! -f "$out/gogdl/cli.py" ] || [ "$(cat "$out/gogdl.commit" 2>/dev/null)" != "$GOGDL_COMMIT" ]; then   # cloned beside, renamed only when whole
  rm -rf "$out/src.part" "$out/gogdl.part"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$GOGDL_TAG" "$GOGDL_URL" "$out/src.part"
  [ "$(git -C "$out/src.part" rev-parse HEAD)" = "$GOGDL_COMMIT" ] || { echo "==> $GOGDL_TAG is not the pinned commit" >&2; exit 1; }
  cp -R "$out/src.part/gogdl" "$out/gogdl.part"
  cp "$out/src.part/LICENSE" "$out/gogdl.LICENSE"
  rm -rf "$out/gogdl"
  mv "$out/gogdl.part" "$out/gogdl"
  echo "$GOGDL_COMMIT" > "$out/gogdl.commit"
  rm -rf "$out/src.part"
fi
echo "==> heroic-gogdl $GOGDL_TAG ($GOGDL_COMMIT)"

if [ ! -f "$out/nile/cli.py" ] || [ "$(cat "$out/nile.commit" 2>/dev/null)" != "$NILE_COMMIT" ]; then
  rm -rf "$out/src.part" "$out/nile.part"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$NILE_TAG" "$NILE_URL" "$out/src.part"
  [ "$(git -C "$out/src.part" rev-parse HEAD)" = "$NILE_COMMIT" ] || { echo "==> nile $NILE_TAG is not the pinned commit" >&2; exit 1; }
  cp -R "$out/src.part/nile" "$out/nile.part"
  cp "$out/src.part/LICENSE.md" "$out/nile.LICENSE"
  rm -rf "$out/nile"
  mv "$out/nile.part" "$out/nile"
  echo "$NILE_COMMIT" > "$out/nile.commit"
  rm -rf "$out/src.part"
fi
echo "==> nile $NILE_TAG ($NILE_COMMIT)"

# Wheels by hash (pip checks each), into a folder of their own, which replaces the last set only once legendary's is
# checked: its legendary/ must be the tag's (a shallow clone at the pinned commit, compared file by file).
if [ "$(cat "$out/deps.pins" 2>/dev/null)" != "$REQUIREMENTS" ]; then
  rm -rf "$out/wheels.part" "$out/legendary-src.part"
  req=$(mktemp)
  printf '%s\n' "$REQUIREMENTS" > "$req"
  python3 -I -m pip install --quiet --disable-pip-version-check --target "$out/wheels.part" --no-deps \
    --only-binary=:all: --require-hashes -r "$req"
  # bin/ holds console scripts (legendary's, charset-normalizer's), which nothing here runs.
  rm -rf "$req" "$out/wheels.part/bin"
  git -c advice.detachedHead=false clone -q --depth 1 --branch "$LEGENDARY_TAG" "$LEGENDARY_URL" \
    "$out/legendary-src.part"
  [ "$(git -C "$out/legendary-src.part" rev-parse HEAD)" = "$LEGENDARY_COMMIT" ] ||
    { echo "==> legendary $LEGENDARY_TAG is not the pinned commit" >&2; exit 1; }
  diff -r -x __pycache__ "$out/legendary-src.part/legendary" "$out/wheels.part/legendary" >&2 ||
    { echo "==> legendary's wheel is not its tag $LEGENDARY_TAG ($LEGENDARY_COMMIT)" >&2; exit 1; }
  # Everything but gogdl's and nile's goes, so no package of an older pin stays behind to ship.
  find "$out" -mindepth 1 -maxdepth 1 ! -name 'gogdl*' ! -name 'nile*' ! -name wheels.part -exec rm -rf {} +
  mv "$out"/wheels.part/* "$out/"
  rmdir "$out/wheels.part"
  printf '%s' "$REQUIREMENTS" > "$out/deps.pins"
fi
echo "==> legendary $LEGENDARY_TAG ($LEGENDARY_COMMIT), filelock, requests, protobuf, json5, platformdirs and their pure-Python dependencies, by hash"

mac=$(dirname "$out")/python-mac
if [ "$(cat "$mac/deps.pins" 2>/dev/null)" != "$MAC_REQUIREMENTS" ]; then
  rm -rf "$mac"
  req=$(mktemp)
  printf '%s\n' "$MAC_REQUIREMENTS" > "$req"
  python3 -I -m pip install --quiet --disable-pip-version-check --target "$mac" --no-deps --only-binary=:all: \
    --require-hashes -r "$req"
  rm -f "$req"
  printf '%s' "$MAC_REQUIREMENTS" > "$mac/deps.pins"
fi
echo "==> pycryptodomex for the Mac's tests and checks, by hash (build/heroic-kit/python-mac, never in the kit)"
