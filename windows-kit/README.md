# windows-kit (GPL-3.0; see NOTICE)

Builds `build/macshack-windows-kit-<KIT_VERSION>.zip`, the Windows-side pieces MacShack Play needs for Steam
(lsteamclient, NotProton's ntdll detour as data, steam.exe, MacShack's helpers) and the D3DMetal engine's pieces. Only the maintainer runs this; people
who build MacShack never need it: their device downloads the released zip.

Needs: Xcode (iOS SDK), Homebrew `mingw-w64 bison flex lld llvm`, Python 3 with `capstone` (`pip3 install capstone`),
the GitHub CLI for releasing. Everything else is fetched at the pins in `pins.sh`.

    windows-kit/release.sh          everything, then the zip and its sha256 (commit first: SOURCE names the committed folder)

The steps, each runnable alone: `fetch.sh`, `wine-tree.sh`, `lsteamclient/build.sh`, `ntdll/build.sh`,
`steam-exe.sh`, `helpers/build.sh`, `d3dmetal/build.sh`. Outputs collect in `build/kit/`.

`d3dmetal/build.sh` (the D3DMetal engine's pieces) needs two things nothing fetches:

- `GPTK_DMG`: Apple's `Game_Porting_Toolkit_4.0_beta_4.dmg` (developer.apple.com, sign-in needed), checked against
  `pins.sh`. Its redist files go into the kit unchanged.
- `MADEIRA_SRC`: a Madeira checkout with `d3dmetal/madeira-d3dmetal.patch` committed on v0.3.23
  (`git checkout v0.3.23 && git apply windows-kit/d3dmetal/madeira-d3dmetal.patch && git commit -am "MacShack D3DMetal"`), built with Madeira's own build into
  `dist/Madeira.ipa` (`MADEIRA_D3DM_IPA` names another IPA; only the app's executable is used, linked as one file:
  `ENABLE_DEBUG_DYLIB=NO`). Its Xbox library needs Rust 1.98 or later: `d3dmetal/stubs/madeira_xodus_stub.c` stands in.

If Homebrew's `lld` no longer runs (`Symbol not found` after an llvm upgrade), give `ntdll/build.sh` llvm-mingw's
linker: `LD=$PWD/windows-kit/build/llvm-mingw-*/bin/ld.lld`.
