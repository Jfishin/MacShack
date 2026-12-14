#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Amazon in MacShack's Heroic, reproduced on the Mac with your test sign-in (heroic-kit/amazon_test_signin.sh): nile on
# the kit's Python stand-ins, run on threads as MacShack runs it (amazon_mac_check.py), syncs and lists your library,
# then downloads a game into a new temporary folder, is stopped once 20 MB are on disk, resumes, and records the game as
# installed, then launches it with MacShack Play's wine: the game reaches the host as MacShack starts it, with the
# Amazon variables nile sets (checked to be there, never printed).
# The game is the argument, else AMAZON_TEST_APP: the id of a free game from your library, under 2 GiB. With neither,
# it lists your library's games (title and id) to choose one; the download's size is checked when it starts.
# The sign-in is copied into the temporary folder (700) for nile to use, and what nile refreshed is written back at the
# end, even after a failure: nile refreshes the login's tokens on use, and Amazon may not accept the old ones. Not
# written back: installed.json and the manifests, which name a game in the folder deleted below. The temporary folder,
# download included, is deleted at the end; TMPDIR chooses where it is made.
# Needs network. Nothing printed holds a token: the tools' output is shown only on a failure, masked.
# Python: python3 (3.14 or later; PYTHON names another).
# Run: heroic-kit/test_amazon_mac.sh [id]   (expect "amazon mac ok")
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
saved=$HOME/.macshack-amazon-test/nile_config
if [ ! -f "$saved/nile/current_user.json" ]; then
  echo "amazon mac skipped: no test sign-in (heroic-kit/amazon_test_signin.sh)"
  exit 0
fi
python=${PYTHON:-python3}
"$here/python/fetch_tools.sh" >/dev/null   # nile, its dependencies, and the Mac's pycryptodomex
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/amazon-mac.XXXXXX")

save_login() {
  # rsync writes each file beside and renames it, so an interrupted copy never leaves a broken sign-in.
  rsync -a --exclude /nile/installed.json --exclude /nile/manifests "$tmp/nile_config/" "$saved/"
}
# The cleanup first, alone: the sign-in is written back only once its copy is whole, or a cut-short copy would replace it.
trap 'rm -rf "$tmp"' EXIT
cp -R "$saved" "$tmp/nile_config"
chmod 700 "$tmp/nile_config"
trap 'save_login || echo "warning: the refreshed Amazon sign-in was not written back" >&2; rm -rf "$tmp"' EXIT
export NILE_CONFIG_PATH=$tmp/nile_config AMAZON_MAC_LOG=$tmp/tools.log
check() { "$python" -I "$here/amazon_mac_check.py" "$@"; }

app=${1:-${AMAZON_TEST_APP:-}}
if [ -z "$app" ]; then
  check list --names
  echo "amazon mac skipped: no game chosen (heroic-kit/test_amazon_mac.sh <id from the list above>, or AMAZON_TEST_APP)"
  exit 0
fi
check list
mkdir "$tmp/games"
check install "$app" "$tmp/games"
check launch "$app"
echo "amazon mac ok"
