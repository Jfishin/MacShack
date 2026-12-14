#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Saves an Amazon sign-in for heroic-kit/test_amazon_mac.sh, made with your own Amazon account in your own browser, in
# ~/.macshack-amazon-test/nile_config (folder 700, files 600): the folder nile is told by NILE_CONFIG_PATH, as Heroic
# tells it. The kit's nile (as MacShack runs it, amazon_mac_check.py) makes a login page address; it opens in your
# browser and is never shown. After you sign in, the browser ends on an amazon.com page whose address holds
# openid.oa2.authorization_code: copy that address and press Return here (it is read from the clipboard, which is then
# cleared), and `nile register` runs with its code. The code, the address, nile's login data and the registration are
# never printed: they stay in pipes and in 600 files in a private folder that is deleted at the end.
# Run it once: test_amazon_mac.sh keeps the login fresh after that.
# Needs network. Python: python3 (3.14 or later; PYTHON names another).
# Run: heroic-kit/amazon_test_signin.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
python=${PYTHON:-python3}
umask 077
dir=$HOME/.macshack-amazon-test
if [ -f "$dir/nile_config/nile/current_user.json" ]; then
  echo "An Amazon test sign-in is already saved (delete $dir to make another)."
  exit 0
fi
"$here/python/fetch_tools.sh" >/dev/null
# Everything nile writes, its login data and log included, lives in a private folder that goes at the end.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/amazon-signin.XXXXXX")
copied=0   # set once the address may be on the clipboard: an interrupt then clears it
trap '[ "$copied" = 1 ] && pbcopy </dev/null; rm -rf "$tmp"' EXIT
mkdir "$tmp/nile_config"
export NILE_CONFIG_PATH=$tmp/nile_config AMAZON_MAC_LOG=$tmp/tools.log
check() { "$python" -I "$here/amazon_mac_check.py" "$@"; }

check signin-begin "$tmp/login.json" || { echo "Amazon's login could not be started."; exit 1; }
# The address goes to `open` and is not echoed.
open "$(check signin-url "$tmp/login.json")" 2>/dev/null || { echo "The browser did not open, so this cannot go on. Run it again."; exit 1; }
echo "Sign in to Amazon in the browser page that opened (if the browser is already signed in, it skips straight on)."
echo "The browser then ends on an amazon.com page (it may say the page is not found, or show only amazon.com)."
echo "Copy that page's whole address (click the address bar, then Command-C), come back here and press Return."
# The address is read from the clipboard, not pasted here: it is longer than the 1024 characters a terminal line holds.
read -rs -p "Press Return once the address is copied: " _
copied=1
echo
# pbpaste goes straight into Python's stdin, so the address appears in no process's arguments; the clipboard is then
# cleared, as the address holds the sign-in code.
status=0
pbpaste | check signin-finish "$tmp/login.json" || status=$?
if [ "$status" = 0 ] && [ -f "$tmp/nile_config/nile/current_user.json" ]; then
  pbcopy </dev/null
  mkdir -p "$dir"
  chmod 700 "$dir"
  rm -rf "$dir/nile_config"   # one without a login in it (the check above found none): mv would nest the new one inside
  mv "$tmp/nile_config" "$dir/nile_config"
  chmod 700 "$dir/nile_config"
  find "$dir" -type d -exec chmod 700 {} +
  find "$dir" -type f -exec chmod 600 {} +
  echo "Done: Amazon test sign-in saved."
else
  pbcopy </dev/null
  if [ "$status" = 64 ]; then
    echo "The clipboard has no Amazon sign-in address: copy the amazon.com page's whole address, then run this again."
  else
    echo "That didn't work. Run this again and sign in afresh."
  fi
  exit 1
fi
