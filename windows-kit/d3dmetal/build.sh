#!/bin/bash
# The kit's d3dmetal/ folder, what MacShack makes the D3DMetal engine from on the device (host/WindowsKit.swift,
# layOutD3DMetal):
#   build/kit/d3dmetal/Madeira                   Madeira v0.3.23 with madeira-d3dmetal.patch, its app's executable
#   build/kit/d3dmetal/libd3dm_appkit.dylib       stubs/, built for iOS: the AppKit and CoreAnalytics symbols
#   build/kit/d3dmetal/libd3dm_coreanalytics.dylib  D3DMetal imports, and _d3dmcfs (confstr's cache folder)
#   build/kit/d3dmetal/xpsprint.dll              Wine's, from Madeira's Wine (wine-tree.sh's tree): ANIMAL WELL imports it
#   build/kit/d3dmetal/gptk/                     Apple's Game Porting Toolkit redist files as Apple publishes them,
#                                                byte for byte, with its License.rtf and Acknowledgements.rtf
# Needs (the maintainer's, never fetched: Apple's download needs a developer sign-in; Madeira's build needs its toolchain):
#   GPTK_DMG     Apple's Game_Porting_Toolkit_4.0_beta_4.dmg (pins.sh: GPTK_DMG_SHA256)
#   MADEIRA_SRC  a Madeira checkout whose HEAD is madeira-d3dmetal.patch committed on v0.3.23, built with Madeira's own
#                build (docs/BUILDING.md) into dist/Madeira.ipa (MADEIRA_D3DM_IPA overrides the IPA)
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
. "$here/pins.sh"
b=$here/build
out=$b/kit/d3dmetal
GPTK_DMG=${GPTK_DMG:-$HOME/Downloads/Game_Porting_Toolkit_4.0_beta_4.dmg}
: "${MADEIRA_SRC:?set MADEIRA_SRC to the Madeira checkout with madeira-d3dmetal.patch (see the header of this script)}"
MADEIRA_D3DM_IPA=${MADEIRA_D3DM_IPA:-$MADEIRA_SRC/dist/Madeira.ipa}
rm -rf "$out"; mkdir -p "$out/gptk"

# Madeira: the patch, committed on the v0.3.23 commit, is the checkout's HEAD; the files it changes are as committed.
[ "$(git -C "$MADEIRA_SRC" rev-parse HEAD^)" = "$MADEIRA_COMMIT" ] || { echo "==> $MADEIRA_SRC: HEAD^ is not Madeira v$MADEIRA_VERSION" >&2; exit 1; }
want=$(git patch-id --stable < "$here/d3dmetal/madeira-d3dmetal.patch" | cut -d' ' -f1)
have=$(git -C "$MADEIRA_SRC" show HEAD | git patch-id --stable | cut -d' ' -f1)
[ "$want" = "$have" ] || { echo "==> $MADEIRA_SRC: HEAD is not madeira-d3dmetal.patch" >&2; exit 1; }
[ -z "$(git -C "$MADEIRA_SRC" status --porcelain -- build/ntdll-unix/virtual_ios.c build/ntdll-unix/wg_parser_av_ios.c app/Madeira/IOSDisplayShim.m)" ] ||
  { echo "==> $MADEIRA_SRC: uncommitted changes to the patched files" >&2; exit 1; }
have=$(unzip -p "$MADEIRA_D3DM_IPA" Payload/Madeira.app/Info.plist | plutil -extract CFBundleShortVersionString raw -)
[ "$have" = "$MADEIRA_VERSION" ] || { echo "==> $MADEIRA_D3DM_IPA is Madeira $have, not $MADEIRA_VERSION: build it again" >&2; exit 1; }
unzip -p "$MADEIRA_D3DM_IPA" Payload/Madeira.app/Madeira > "$out/Madeira"
grep -q -a 'GPTK (D3DMetal)' "$out/Madeira" || { echo "==> $MADEIRA_D3DM_IPA was not built with the patch" >&2; exit 1; }
# Its asserts carry the builder's source paths (Will Faust's release carries his): the same length of neutral text,
# so no offset moves. Only message strings change.
python3 -I - "$out/Madeira" "$HOME" "$MADEIRA_SRC" "$(cd "$MADEIRA_SRC" && pwd -P)" <<'EOF'
import sys
path, *prefixes = sys.argv[1:]
data = open(path, 'rb').read()
for p in sorted({p.encode() for p in prefixes} | {b'/Volumes/'}, key=len, reverse=True):
    data = data.replace(p, (b'/src' + b'_' * len(p))[:len(p)])
open(path, 'wb').write(data)
EOF

# The stand-ins, from stubs/: iOS dylibs MacShack signs on the device. -ffile-prefix-map: no build path inside.
MINOS=16.0
stub() {   # source, name, compat version of the library it stands in for, frameworks...
  local src=$1 name=$2 compat=$3; shift 3
  xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=$MINOS -dynamiclib -fobjc-arc -Os \
    -ffile-prefix-map="$here"=windows-kit -install_name "@rpath/$name" -compatibility_version "$compat" \
    -current_version "$compat" -o "$out/$name" "$src" "$@"
}
stub "$here/d3dmetal/stubs/d3dm_appkit.m" libd3dm_appkit.dylib 45 -framework UIKit -framework Foundation \
  -framework CoreGraphics -framework QuartzCore
stub "$here/d3dmetal/stubs/d3dm_coreanalytics.c" libd3dm_coreanalytics.dylib 1

# xpsprint.dll from Madeira's Wine at its pin, in wine-tree.sh's tree (configured as Madeira's arm64ec tree was).
export PATH="$b/$LLVM_MINGW/bin:/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:$PATH"
make -C "$b/wine-arm64ec" -j"${JOBS:-$(sysctl -n hw.ncpu)}" dlls/xpsprint/arm64ec-windows/xpsprint.dll
llvm-strip --strip-debug -o "$out/xpsprint.dll" "$b/wine-arm64ec/dlls/xpsprint/arm64ec-windows/xpsprint.dll"   # its DWARF names build paths

# Apple's files: the outer image, then the evaluation environment image inside it, each checked against its pin.
echo "$GPTK_DMG_SHA256  $GPTK_DMG" | shasum -a 256 -c - >/dev/null || { echo "==> $GPTK_DMG is not the pinned GPTK" >&2; exit 1; }
detach=()
trap 'for m in ${detach[@]+"${detach[@]}"}; do hdiutil detach -quiet "$m"; rmdir "$m"; done 2>/dev/null || true' EXIT
mount_image() {   # at= the image's mount point: where it is already attached (macOS refuses it twice), else a new one
  at=$(hdiutil info -plist | python3 -I -c 'import plistlib, sys, os
want = os.path.realpath(sys.argv[1])
for i in plistlib.loads(sys.stdin.buffer.read())["images"]:
    if os.path.realpath(i["image-path"]) == want:
        print(next(e["mount-point"] for e in i["system-entities"] if e.get("mount-point"))); break' "$1")
  if [ -z "$at" ]; then
    at=$(mktemp -d); detach=("$at" ${detach[@]+"${detach[@]}"})
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$at" "$1"
  fi
}
mount_image "$GPTK_DMG"; mnt=$at
eval_dmg="$mnt/Evaluation environment for Windows games $GPTK_VERSION.dmg"
echo "$GPTK_EVAL_DMG_SHA256  $eval_dmg" | shasum -a 256 -c - >/dev/null || { echo "==> $eval_dmg is not the pinned image" >&2; exit 1; }
mount_image "$eval_dmg"; inner=$at
cp "$inner/License.rtf" "$inner/Acknowledgements.rtf" "$out/gptk/"
# Only what the D3DMetal engine uses (the license lets any part of the redist go separately), unchanged:
# D3DMetal.framework's binary and resources, libd3dshared.dylib (the unix half of every dll), the arm64 dlls.
for f in $GPTK_FILES; do
  mkdir -p "$out/gptk/$(dirname "$f")"
  cp "$inner/$f" "$out/gptk/$f"
done
echo "d3dmetal ok"
