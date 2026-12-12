# What the Windows kit is built from (windows-kit/release.sh), each at a public source and a pin; every release's
# SOURCE file repeats these. Sourced by the kit's scripts.
KIT_VERSION=3
NOTPROTON_URL=https://github.com/NotProtonNot/NotProton.git
NOTPROTON_TAG=v1.0.3
NOTPROTON_COMMIT=73a18c34749c3d9b8612fafb51ac5e85ed8a5038
NOTPROTON_ZIP_URL=https://github.com/NotProtonNot/NotProton/releases/download/v1.0.3/NotProton.zip   # steam.exe compare
NOTPROTON_ZIP_SHA256=972a5f41ab861b287ae173ef57fadc8ebcecd5e98cae0806e33ad1e57617ab24
WINE_URL=https://github.com/willfaust/wine.git
MADEIRA_VERSION=0.2.0
WINE_COMMIT=80c859a76e1073bd41095b1b0abc43135efdd475   # the commit Madeira v0.2.0 pins (its wine submodule)
LLVM_MINGW=llvm-mingw-20260421-ucrt-macos-universal   # Madeira's toolchain (its docs/BUILDING.md)
LLVM_MINGW_URL=https://github.com/mstorsjo/llvm-mingw/releases/download/20260421/$LLVM_MINGW.tar.xz
LLVM_MINGW_SHA256=bd85a3975723815cef28dbbd2ca2cb0c926f6b348a12a0453f39f7af273cb3f7
MADEIRA_IPA_URL=https://github.com/willfaust/Madeira/releases/download/v$MADEIRA_VERSION/Madeira-$MADEIRA_VERSION.ipa   # its ntdll.dll
MADEIRA_IPA_SHA256=7cdab35d6029b9a7701775ac794ac2674cac501ec6503465775e7a35ae046154
MADEIRA_NTDLL_SHA256=596ba0e4853e56ed61e006a20651edfb86cf49162bb0ac9bedc91d5873d43ada   # its arm64ec-windows/ntdll.dll: the detour is made for this file
MADEIRA_COMMIT=5fda6a0e9543e5de1df010aff35748ab913fd0d9   # Madeira v0.2.0 (its tag's commit)
MADEIRA_CFG_URL=https://raw.githubusercontent.com/willfaust/Madeira/$MADEIRA_COMMIT/build/madeira_cfg.h
MADEIRA_CFG_SHA256=4ed1e27e3fe8ed47d0faeaef6da611c0961f41932482abd3211d8799eae22006
# Apple's Game Porting Toolkit (developer.apple.com, sign-in needed: the maintainer's copy, checked here): the outer
# image, the evaluation environment image inside it, and the redist files the kit carries from it unchanged
# (d3dmetal/build.sh). Its license allows non-commercial distribution of the redist, whole or in part.
GPTK_VERSION="4.0 beta 4"
GPTK_DMG_SHA256=998af31c8d26e7726c8dc06d7316a21103972be4d0c9662b15462288e9c5af23   # Game_Porting_Toolkit_4.0_beta_4.dmg
GPTK_EVAL_DMG_SHA256=0b823bdba3e080958ccc29b476f32045481f05fcb65a2037b0e316c31bc05127
GPTK_FILES="redist/lib/external/D3DMetal.framework/Versions/A/D3DMetal
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/LICENSE
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/default.metallib
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/MPLShaders.metallib
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/libdxccontainer.dylib
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/libdxcompiler.dylib
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/libdxilconv.dylib
  redist/lib/external/D3DMetal.framework/Versions/A/Resources/libmetalirconverter.dylib
  redist/lib/external/libd3dshared.dylib
  redist/lib/wine/aarch64-windows/dxgi.dll
  redist/lib/wine/aarch64-windows/d3d10.dll
  redist/lib/wine/aarch64-windows/d3d11.dll
  redist/lib/wine/aarch64-windows/d3d12.dll
  redist/lib/wine/aarch64-windows/d3d12core.dll
  redist/lib/wine/aarch64-windows/nvapi64.dll"
