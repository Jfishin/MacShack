#!/bin/bash
# pycryptodomex, whose AES-GCM legendary decrypts Epic's chunks with, built for iOS into vendor/python-packages/
# (git-ignored): Cryptodome/ and pycryptodomex-3.23.0.dist-info/ with its LICENSE.rst (BSD-2-Clause and public domain).
# PyPI publishes no iOS wheel. Its native pieces are plain C libraries that it opens with ctypes and that use no Python
# API, so this script compiles them itself rather than running setup.py: the Extension list is read from setup.py with
# ast (never executed) and each is built with the Python framework's own arm64-apple-ios-clang (Xcode's clang, through
# the wrapper fetch_python.sh pins) at the framework's deployment target, with the macros setup.py's compiler_opt.py
# finds on arm64. compiler_opt.py drops the x86-only AESNI and CLMUL modules there, and so does this script:
# pycryptodomex then uses its portable AES and GHASH. The libraries are native code signed with the app, so project.yml's "Install Python" step
# copies this folder into the app and makes each library a framework, as it does CPython's own extension modules;
# pycryptodomex-ios.patch lets pycryptodomex's loader find them there.
set -euo pipefail
cd "$(dirname "$0")/../.."
V=3.23.0
SHA=71909758f010c82bc99b0abf4ea12012c98962fbf0583c2164f8b84533c2e4da
F=pycryptodomex-$V.tar.gz
OUT=vendor/python-packages
FW=vendor/Python.xcframework
PATCH=prep/python/pycryptodomex-ios.patch
prep/python/fetch_python.sh
CC=$PWD/$FW/ios-arm64/bin/arm64-apple-ios-clang
# Rebuilt when the version, this script, the patch or the compiler changes. The stamp ships in the dist-info, where it
# also says how the libraries were made.
STAMP="pycryptodomex $V; prep/python script and patch $(cat prep/python/fetch_pycryptodomex.sh "$PATCH" | shasum -a 256 | cut -c1-16); $(xcrun --sdk iphoneos clang --version | head -1)"
if [ "$(cat "$OUT/pycryptodomex-$V.dist-info/MACSHACK_BUILD" 2>/dev/null)" = "$STAMP" ]; then exit 0; fi

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/download" "$T/src" "$T/obj" "$T/out"
curl -sfL -o "$T/download/$F" "https://files.pythonhosted.org/packages/source/p/pycryptodomex/$F"
echo "$SHA  $T/download/$F" | shasum -a 256 -c - >/dev/null
tar -xzf "$T/download/$F" -C "$T/src"
S=$T/src/pycryptodomex-$V
patch -s -p1 -d "$S" < "$PATCH"

# arm64-apple-ios-clang reads the deployment target from the environment.
IPHONEOS_DEPLOYMENT_TARGET=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["IPHONEOS_DEPLOYMENT_TARGET"])' \
  "$FW"/ios-arm64/lib-arm64/python3.*/_sysconfig_vars__ios_arm64-iphoneos.json)
export IPHONEOS_DEPLOYMENT_TARGET
python3 -I - "$S/setup.py" > "$T/extensions" <<'PY'
import ast, sys
for node in ast.walk(ast.parse(open(sys.argv[1]).read())):
    if isinstance(node, ast.Call) and getattr(node.func, "id", None) == "Extension":
        kw = {k.arg: ast.literal_eval(k.value) for k in node.keywords if k.arg in ("sources", "include_dirs")}
        print(ast.literal_eval(node.args[0]), " ".join(kw.get("include_dirs", [])), " ".join(kw["sources"]), sep="|")
PY
CFLAGS="-O3 -Wall -fno-strict-overflow -fno-common -DNDEBUG"
DEFS="-DHAVE_STDINT_H -DPYCRYPTO_LITTLE_ENDIAN -DSYS_BITS=64 -DLTC_NO_ASM -DHAVE_UINT128 -DHAVE_POSIX_MEMALIGN"
n=0
while IFS='|' read -r name incs srcs; do
  case $name in *._raw_aesni|*._ghash_clmul) continue ;; esac
  name=Cryptodome.${name#Crypto.}   # setup.py's own rename for pycryptodomex (.separate_namespace)
  incflags=()
  for d in $incs; do incflags+=("-I$S/$d"); done
  objs=()
  for src in $srcs; do
    obj=$T/obj/$name.$(basename "$src" .c).o
    "$CC" $CFLAGS $DEFS ${incflags[@]+"${incflags[@]}"} -c "$S/$src" -o "$obj"
    objs+=("$obj")
  done
  so=$T/out/${name//.//}.abi3.so
  mkdir -p "$(dirname "$so")"
  # The install name is that of the framework utils.sh makes of it in the app.
  "$CC" -dynamiclib -install_name "@rpath/$name.framework/$name" "${objs[@]}" -o "$so"
  n=$((n + 1))
done < "$T/extensions"
[ "$n" -gt 30 ] || { echo "==> only $n libraries came from setup.py's Extension list" >&2; exit 1; }

# The self-tests are of no use in the app, as the standard library's are not (project.yml's "Install Python").
rsync -a --exclude /SelfTest --exclude __pycache__ "$S/lib/Cryptodome/" "$T/out/Cryptodome/"
D=$T/out/pycryptodomex-$V.dist-info
mkdir "$D"
cp "$S/PKG-INFO" "$D/METADATA"
cp "$S/LICENSE.rst" "$S/AUTHORS.rst" "$D/"
echo Cryptodome > "$D/top_level.txt"
echo "$STAMP" > "$D/MACSHACK_BUILD"
rm -rf "$OUT"
mv "$T/out" "$OUT"
echo "==> pycryptodomex $V for iOS ($n libraries, iOS $IPHONEOS_DEPLOYMENT_TARGET and later) in $OUT"
