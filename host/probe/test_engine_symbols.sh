#!/bin/sh
# Mac check: Madeira's engine as MacShack downloads it (host/WindowsKit.swift's pin; since 0.2.0 the app's executable,
# made a library on the device) exports every entry point MacShack Play finds with dlsym (play/MadeiraEngine.m), calls iOS
# where Play stands in between, and still asks for the 8 GB that Play refuses it (ShackPlayEngineMap, play/PlayOptions.m).
# The newest Visual C++ runtime it gives x64 games is the one MacShack registers (ShackWineVCRuntime, host/ShackHome.m); the
# version Unreal's start program finds in two of its files is printed.
#   sh host/probe/test_engine_symbols.sh ~/Library/Caches/MacShackWindowsSetupTest/Madeira-0.3.23.ipa
# The same for the D3DMetal engine, an executable of its own in the Windows kit. The D3DMetal beside it still asks for 64 MB
# for each area of a command list and gives them back as such (play/PlayD3DMetal.m):
#   sh host/probe/test_engine_symbols.sh windows-kit/build/kit/d3dmetal/Madeira
# Expect `engine symbols ok` from both.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
play="$(dirname "$0")/../../play"
case "$1" in
  *.ipa) engine="$tmp/Payload/Madeira.app/Madeira"; unzip -q "$1" Payload/Madeira.app/Madeira -d "$tmp" ;;
  *) engine=$1 ;;
esac
nm -gU "$engine" > "$tmp/exported"
names=$(grep -o 'dlsym(engine, "[A-Za-z0-9_]*"' "$play/MadeiraEngine.m" | cut -d'"' -f2 | sort -u)
[ "$(echo "$names" | wc -l)" -gt 30 ] || { echo "only found: $names"; exit 1; }
missing=0
for s in $names; do
  grep -q " _$s\$" "$tmp/exported" || { echo "MISSING $s"; missing=1; }
done
nm -u "$engine" > "$tmp/imported"
calls=$(grep -o 'struct rebinding){"[A-Za-z_]*"' "$play/MadeiraEngine.m" | cut -d'"' -f2 | sort -u)
[ "$(echo "$calls" | wc -l)" -ge 3 ] || { echo "only found: $calls"; exit 1; }
for s in $calls; do
  grep -qE "(^| )_$s\$" "$tmp/imported" || { echo "NOT CALLED $s"; missing=1; }
done
xcrun llvm-objdump --disassemble-symbols=_virtual_init "$engine" > "$tmp/start"
kept=$(grep -oE 'at == \(void \*\)0x[0-9a-f]+ && size == 0x[0-9a-f]+' "$play/PlayOptions.m" | grep -oE '0x[0-9a-f]+')
[ "$(echo "$kept" | wc -l)" -eq 2 ] || { echo "only found: $kept"; exit 1; }
for n in $kept; do
  grep -q "#$n\b" "$tmp/start" || { echo "NOT ASKED FOR $n"; missing=1; }
done
case "$1" in *.ipa)
  # The DirectInput pad's id, product and vendor in one number, as MacShack's Xbox entry names it (ShackWineXboxPad).
  unzip -q "$1" Payload/Madeira.app/i386-windows/dinput8.dll -d "$tmp"
  pad=$(sed -nE 's/.*VID_([0-9A-F]{2})([0-9A-F]{2})&PID_([0-9A-F]{2})([0-9A-F]{2})&IG_.*/\2\1\4\3/p' "$play/../host/ShackHome.m")
  [ "${#pad}" -eq 8 ] || { echo "only found: $pad"; exit 1; }
  xxd -p "$tmp/Payload/Madeira.app/i386-windows/dinput8.dll" | tr -d '\n' | grep -qi "$pad" || { echo "NOT THE PAD'S ID $pad"; missing=1; }
  registered=$(grep -oE '@"14\.[0-9]+\.[0-9]+"' "$play/../host/ShackHome.m" | tr -d '@"')
  x64=Payload/Madeira.app/arm64ec-windows
  versions() { unzip -p "$@" | LC_ALL=C tr -d '\0' | LC_ALL=C grep -aoE '14\.[0-9]{2}\.[0-9]{5}' | sort -V; }
  newest=$(versions "$1" "$x64/msvcp140*.dll" "$x64/vcruntime140*.dll" | tail -1)
  [ -n "$newest" ] && [ "$registered" = "$newest" ] || { echo "RUNTIME: registers $registered, the app brings ${newest:-none}"; missing=1; }
  echo "Unreal's start program is content up to $(versions "$1" "$x64/msvcp140_2.dll" "$x64/vcruntime140_1.dll" | head -1)" ;;
*)
  xcrun llvm-objdump --arch=arm64 -d "$(dirname "$1")/gptk/redist/lib/external/D3DMetal.framework/Versions/A/D3DMetal" |
    awk '/^[^ ].*:$/ { on = /newCommandList\]:$/ || /^__ZN14MPLCommandListD1Ev:$/ } on' > "$tmp/lists"
  for s in 'w2, #0x4000000$' '_vm_map$' '_vm_deallocate$'; do
    grep -q "$s" "$tmp/lists" || { echo "NOT IN D3DMetal's COMMAND LISTS: $s"; missing=1; }
  done ;;
esac
[ "$missing" = 0 ] && echo "engine symbols ok"
