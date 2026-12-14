#!/bin/bash
# python.org's official iOS XCframework, pinned, as vendor/Python.xcframework (git-ignored): CPython embedded in MacShack
# (host/ShackPython.m) runs Heroic's store tools. project.yml embeds it and its "Install Python" step copies the
# standard library into the app with the framework's own build/utils.sh, as Python's iOS documentation describes. 3.15
# is the first release python.org publishes for iOS. The release is also signed with Sigstore (the .sigstore beside it).
set -euo pipefail
cd "$(dirname "$0")/../.."
V=3.15.3
SHA=0b397be1701f9a82169a0105fb726ec094b42cf0c8e8e53a0a23eb459481278e
OUT=vendor/Python.xcframework
if [ -f "$OUT/Info.plist" ] && [ "$(cat "$OUT/VERSION" 2>/dev/null)" = "$V" ]; then exit 0; fi
F=python-$V-iOS-XCframework.tar.gz
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
curl -sfL -o "$T/$F" "https://www.python.org/ftp/python/$V/$F"
echo "$SHA  $T/$F" | shasum -a 256 -c - >/dev/null
tar -xzf "$T/$F" -C "$T" Python.xcframework
rm -rf "$OUT"
mv "$T/Python.xcframework" "$OUT"
echo "$V" > "$OUT/VERSION"
