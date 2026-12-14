#!/bin/bash
# Checks pycryptodomex for iOS (prep/python/fetch_pycryptodomex.sh), then prints "pycryptodomex ios ok":
#  1. every library in vendor/python-packages/Cryptodome is an arm64 iOS one, and those AES-GCM loads are there;
#  2. the loader patch, on the Mac: the pinned Mac wheel's Cryptodome (heroic-kit/python/fetch_tools.sh), patched, its
#     libraries made frameworks by the Python framework's own utils.sh as the app's "Install Python" step makes them,
#     decrypts the probe's vector (macshack_probe_aes.py) with sys.executable where the app's executable would be.
set -euo pipefail
cd "$(dirname "$0")/../.."
PKG=vendor/python-packages
fail() { echo "FAIL: $*" >&2; exit 1; }

[ -d "$PKG/Cryptodome" ] || fail "no $PKG/Cryptodome (run prep/python/fetch_pycryptodomex.sh)"
[ -f "$PKG/pycryptodomex-3.23.0.dist-info/LICENSE.rst" ] || fail "no LICENSE.rst in $PKG/pycryptodomex-3.23.0.dist-info"
libs=$(find "$PKG/Cryptodome" -name '*.so')
[ -n "$libs" ] || fail "no libraries in $PKG/Cryptodome"
while IFS= read -r so; do
  [ "$(lipo -archs "$so")" = arm64 ] || fail "$so is not arm64 only: $(lipo -archs "$so")"
  xcrun vtool -show-build "$so" | grep -q 'platform IOS$' || fail "$so is not built for iOS"
done <<< "$libs"
# What AES in MODE_GCM loads: the cipher, ECB and CTR, GHASH, BLAKE2s (the tag check) and strxor.
for m in Cipher/_raw_aes Cipher/_raw_ecb Cipher/_raw_ctr Hash/_ghash_portable Hash/_BLAKE2s Util/_strxor; do
  [ -f "$PKG/Cryptodome/$m.abi3.so" ] || fail "no $m among the iOS libraries"
done

heroic-kit/python/fetch_tools.sh >/dev/null
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/site"
cp -R build/heroic-kit/python-mac/Cryptodome "$T/site/"
patch -s -p2 -d "$T/site" < prep/python/pycryptodomex-ios.patch
(
  # What utils.sh reads from Xcode's build settings; "-" signs ad hoc.
  export CODESIGNING_FOLDER_PATH="$T" PROJECT_DIR="$PWD" PLATFORM_FAMILY_NAME=iOS PRODUCT_BUNDLE_IDENTIFIER=org.example.check \
    EXPANDED_CODE_SIGN_IDENTITY=- EXPANDED_CODE_SIGN_IDENTITY_NAME=ad-hoc
  source vendor/Python.xcframework/build/utils.sh
  process_dylibs vendor/Python.xcframework site
) > "$T/utils.log" 2>&1 || { cat "$T/utils.log" >&2; fail "utils.sh process_dylibs failed"; }
[ -z "$(find "$T/site" -name '*.so')" ] || fail "utils.sh left .so files in place"
[ -f "$T/site/Cryptodome/Cipher/_raw_aes.abi3.fwork" ] || fail "no _raw_aes.abi3.fwork after utils.sh"
# -S as well: a cffi in the Mac's site-packages would change pycryptodomex's backend from the ctypes one iOS uses.
python3 -I -S - "$T" prep/python <<'PY' || fail "the patched loader did not decrypt from the frameworks"
import os, sys
root, probe = sys.argv[1], sys.argv[2]
sys.executable = os.path.join(root, "MacShack")
sys.path[:0] = [os.path.join(root, "site"), probe]
from Cryptodome.Cipher import AES
import macshack_probe_aes
expected = os.path.join(root, "Frameworks/Cryptodome.Cipher._raw_aes.framework/Cryptodome.Cipher._raw_aes")
if AES._raw_aes_lib._name != expected:
    sys.exit(f"AES loaded {AES._raw_aes_lib._name}, not {expected}")
macshack_probe_aes.main()   # exits 0 when the vector decrypts and verifies
PY
echo "pycryptodomex ios ok"
