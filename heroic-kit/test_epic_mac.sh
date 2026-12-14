#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Epic in MacShack's Heroic, reproduced on the Mac with your test sign-in (heroic-kit/epic_test_signin.sh): legendary on
# the kit's Python stand-ins, run on threads as MacShack runs it (epic_mac_check.py), lists your library, then downloads
# a game into a new temporary folder, is stopped once 20 MB are on disk, resumes, and records the game as installed,
# then launches it with MacShack Play's wine: the game reaches the host as MacShack starts it, with Epic's exchange
# code, which is checked for length only and never printed or kept.
# The game is the argument, else EPIC_TEST_APP: a free Windows game from your library, under 2 GiB, not EA- or
# Ubisoft-managed. With neither, it lists your library's Windows games legendary can install, to choose one.
# The sign-in is copied into the temporary folder (700) for legendary to use, and the login legendary refreshed is
# written back at the end, even after a failure: legendary refreshes it on each run, and Epic may not accept the old
# refresh token. legendary's library cache is written back too, so later runs fetch only what changed. The temporary
# folder, download included, is deleted at the end; TMPDIR chooses where it is made.
# Needs network. Nothing printed holds a token: the tools' output is shown only on a failure, masked.
# Python: python3 (3.14 or later; PYTHON names another).
# Run: heroic-kit/test_epic_mac.sh [app]   (expect "epic mac ok")
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
saved=$HOME/.macshack-epic-test/legendary
if [ ! -f "$saved/user.json" ]; then
  echo "epic mac skipped: no test sign-in (heroic-kit/epic_test_signin.sh)"
  exit 0
fi
python=${PYTHON:-python3}
"$here/python/fetch_tools.sh" >/dev/null   # legendary, its dependencies, and the Mac's pycryptodomex
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/epic-mac.XXXXXX")

save_login() {
  # Copied beside and renamed, so an interrupted copy never leaves a broken sign-in. A login legendary dropped as
  # invalid leaves no user.json, and the saved one stays.
  if [ -s "$tmp/legendary/user.json" ]; then
    cp "$tmp/legendary/user.json" "$saved/user.json.part"
    chmod 600 "$saved/user.json.part"
    mv "$saved/user.json.part" "$saved/user.json"
  fi
}
save_cache() {
  # legendary's library cache too (assets, entitlements, each game's metadata), so the next run asks Epic only about
  # what changed: with no cache legendary asks about every game in the library, and Epic answers repeated full fetches
  # with 429 Too Many Requests. installed.json stays behind: it names a game in the folder deleted below.
  [ -s "$tmp/legendary/assets.json" ] && [ -d "$tmp/legendary/metadata" ] || return 0
  rm -rf "$saved/metadata.part"
  cp -R "$tmp/legendary/metadata" "$saved/metadata.part"
  for f in assets.json entitlements.json; do
    [ ! -f "$tmp/legendary/$f" ] || { cp "$tmp/legendary/$f" "$saved/$f.part" && mv "$saved/$f.part" "$saved/$f"; }
  done
  rm -rf "$saved/metadata"
  mv "$saved/metadata.part" "$saved/metadata"
}
# Each step on its own: under set -e a failing command ends the trap, and the copy of the sign-in must still go.
trap 'save_login || true; save_cache || true; rm -rf "$tmp"' EXIT
cp -R "$saved" "$tmp/legendary"
chmod 700 "$tmp/legendary"
export LEGENDARY_CONFIG_PATH=$tmp/legendary EPIC_MAC_LOG=$tmp/tools.log
check() { "$python" -I "$here/epic_mac_check.py" "$@"; }

app=${1:-${EPIC_TEST_APP:-}}
if [ -z "$app" ]; then
  check list --names
  echo "epic mac skipped: no game chosen (heroic-kit/test_epic_mac.sh <app name from the list above>, or EPIC_TEST_APP)"
  exit 0
fi
check list
mkdir "$tmp/games"
check install "$app" "$tmp/games"
check launch "$app"
echo "epic mac ok"
