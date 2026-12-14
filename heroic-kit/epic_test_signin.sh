#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Saves an Epic sign-in for heroic-kit/test_epic_mac.sh, made with your own Epic account in your own browser, in
# ~/.macshack-epic-test/legendary (folder 700, files 600). legendary's web login page (legendary.gl/epiclogin, which
# goes on to Epic's sign-in) ends on a short JSON text with an authorizationCode, and `legendary auth --code` runs with
# that code on the kit's Python stand-ins, as MacShack runs legendary (epic_mac_check.py). The code is read without
# being shown, and is never printed or put on a command line. Run it once: test_epic_mac.sh keeps the login fresh after
# that. Needs network. Python: python3 (3.14 or later; PYTHON names another).
# Run: heroic-kit/epic_test_signin.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
python=${PYTHON:-python3}
umask 077
dir=$HOME/.macshack-epic-test
mkdir -p "$dir/legendary"
chmod 700 "$dir" "$dir/legendary"
"$here/python/fetch_tools.sh" >/dev/null
# legendary's output may hold the new login's tokens, so its log lives in a private folder that goes at the end.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

url=https://legendary.gl/epiclogin
open "$url" 2>/dev/null || true
echo "Sign in to Epic in the browser page that opened (if none did, open $url)."
echo "The page then shows a short JSON text. Paste its authorizationCode value (or the whole text) here, then press Return."
echo "What you paste is not shown."
IFS= read -rs -p "authorizationCode: " answer
echo
# printf is the shell's own, so the code reaches Python on its stdin without appearing in any process's arguments.
if printf '%s' "$answer" | LEGENDARY_CONFIG_PATH=$dir/legendary EPIC_MAC_LOG=$tmp/auth.log \
    "$python" -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import epic_mac_check; sys.exit(epic_mac_check.sign_in())' \
    "$here" && [ -s "$dir/legendary/user.json" ]; then
  find "$dir" -type f -exec chmod 600 {} +
  echo "Done: Epic test sign-in saved."
else
  echo "That didn't work. Run this again with a fresh code."
  exit 1
fi
