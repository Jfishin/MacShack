#!/bin/sh
# Mac check: Madeira's engine as MacShack downloads it (host/WindowsKit.swift's pin; since 0.2.0 the app's executable,
# made a library on the device) exports every entry point MacShack Play finds with dlsym (play/MadeiraEngine.m).
#   sh host/probe/test_engine_symbols.sh ~/Library/Caches/MacShackWindowsSetupTest/Madeira-0.3.4.ipa
# Expect `engine symbols ok`.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unzip -q "$1" Payload/Madeira.app/Madeira -d "$tmp"
nm -gU "$tmp/Payload/Madeira.app/Madeira" > "$tmp/exported"
names=$(grep -o 'dlsym(engine, "[A-Za-z0-9_]*"' "$(dirname "$0")/../../play/MadeiraEngine.m" | cut -d'"' -f2 | sort -u)
[ "$(echo "$names" | wc -l)" -gt 30 ] || { echo "only found: $names"; exit 1; }
missing=0
for s in $names; do
  grep -q " _$s\$" "$tmp/exported" || { echo "MISSING $s"; missing=1; }
done
[ "$missing" = 0 ] && echo "engine symbols ok"
