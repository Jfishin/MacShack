# MacShack

**Play the Mac and Windows games you own on an iPhone or iPad. No jailbreak.**

<p align="center">
  <img src="docs/images/hero.jpg" width="820"
       alt="Cyberpunk 2077 running full screen on an iPhone 17 Pro Max, with MacShack's on-screen controller">
</p>

MacShack is an iOS app that runs desktop games on Apple's mobile devices. Mac games built for Apple silicon run natively;
Intel Mac games and Windows games are translated as they run. Valve's own Steam client is built in, with your library,
cloud saves and controllers.

MacShack contains no games and no Valve software. You bring the games you own, and Steam is downloaded from Valve on
your device.

## What it does

- **Mac games:** Apple silicon games run natively (Unity, Unreal, Godot, GameMaker, SDL and more), prepared and signed on
  your device. Intel games run through [AArchX](https://github.com/mont127/AArchX).
- **Windows games** (optional): install them from Steam and press Play, as on a Steam Deck. They run on Will Faust's
  [Madeira](https://github.com/willfaust/Madeira) (Wine), with DXMT or Apple's D3DMetal. *Early, but real games play.*
  [Set them up](docs/windows-games.md)
- **Steam:** Valve's macOS client in Big Picture, set up from Valve's servers.
- **GOG, Epic and Amazon** (optional): through the open-source
  [Heroic Games Launcher](https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher). [Set it up](docs/heroic.md)
- **A Mac-style desktop:** pin a Steam game and double-tap it to play, without opening Big Picture. It has a dock, windows
  and a file browser too. [See what it can do](docs/desktop.md)
- **Your own games:** tap + in Local Games and pick a Mac `.app`, a Windows `.exe`, a `.zip` or a game's folder, from
  itch.io for example. [How](docs/using-macshack.md#local-games)
- **Controls and tuning:** any Bluetooth controller or an on-screen one, with a frame-rate cap, render scale and resolution
  for each game. [Per-game settings](docs/using-macshack.md#per-game-settings)

Does your game run? [Every game tried so far](docs/compat-status.md)

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/tunic-big-picture.gif"
       alt="From MacShack's first screen into Steam Big Picture, then launching TUNIC to its title screen with the performance HUD"></td>
    <td width="50%"><img src="docs/images/heroic-cat-quest.gif"
       alt="From MacShack's first screen into Heroic Games Launcher's Console Mode, out to its library, then launching Cat Quest, a Windows game, on D3DMetal to its title screen with the performance HUD"></td>
  </tr>
  <tr>
    <td align="center"><em>From the classic screen to TUNIC, through Steam Big Picture (real time, iPad Pro M5)</em></td>
    <td align="center"><em>Heroic Games Launcher: into Console Mode and out, then Cat Quest (Windows) on D3DMetal 4.0b4 (real time, iPad Pro M5)</em></td>
  </tr>
</table>

<table>
  <tr>
    <td width="33%"><img src="docs/images/first-screen.jpg" width="100%" alt="MacShack's classic screen on an iPad: Steam Big Picture, Heroic Games Launcher, Local Games and Settings"></td>
    <td width="33%"><img src="docs/images/big-picture.jpg" width="100%" alt="Steam Big Picture running inside MacShack on an iPad"></td>
    <td width="33%"><img src="docs/images/touch-controls.jpg" width="100%" alt="Factorio on an iPad with MacShack's on-screen controller"></td>
  </tr>
  <tr>
    <td align="center">Classic screen</td>
    <td align="center">Steam Big Picture</td>
    <td align="center">Factorio with the on-screen controller</td>
  </tr>
</table>

## Get started

MacShack is source only for now: you build it on a Mac and install it with your own Apple developer account (a free one
works, with limits). You need:

- a Mac with Xcode 26.4 or newer
- an iPhone or iPad on iOS 26 or later, with Developer Mode on
- LocalDevVPN on the device, for games that need JIT (Unity Mono, Intel and Windows games); it is no longer in the App
  Store, and the guide says how to get it

Then follow the [build and install guide](docs/building.md). MacShack walks you through the rest on its
[first run](docs/using-macshack.md#first-run).

## Guides

| Guide | What is in it |
|---|---|
| [Building and installing](docs/building.md) | What you need, step by step, and updating |
| [Using MacShack](docs/using-macshack.md) | First run, Mac games, Local Games, per-game settings |
| [The desktop](docs/desktop.md) | Pinned games, Files, windows, controller and keyboard |
| [Windows games](docs/windows-games.md) | Setup, the two engines, your own Windows games, removing them |
| [Heroic Games Launcher](docs/heroic.md) | GOG, Epic and Amazon games |
| [How it works](docs/how-it-works.md) | Signing, shims, JIT, Steam in one process |
| [Compatibility](docs/compat-status.md) | Every game tried, and what is still open |
| [Debugging a game](docs/compat-playbook.md) | How to bring up a game that doesn't run yet |
| [Contributing](CONTRIBUTING.md) | Checks that run on a Mac, and the rules for changes |

## Credits and licenses

MacShack stands on these projects:

| Component | Where | License |
|---|---|---|
| [AArchX](https://github.com/mont127/AArchX) (x86-64 translator) | `vendor/AArchX`, `prep/aarchx/macshack.patch` | LGPL-2.1, built as its own library (`libOcerz`) so it stays replaceable |
| [ZSign](https://github.com/zhlynn/zsign) (on-device signing) | `vendor/zsign`, `prep/zsign-*.patch` | MIT |
| [StikJIT](https://github.com/StikDebug/StikJIT) (JIT helper), with [idevice](https://github.com/jkcoxson/idevice) inside | `vendor/StikJIT` | MPL-2.0; idevice MIT |
| [CPython](https://www.python.org) (python.org's iOS framework, for Heroic's store tools) | fetched by `prep/python/fetch_python.sh` into `vendor/Python.xcframework`, embedded in MacShack | PSF License 2.0; the libraries built into it (OpenSSL, libffi, SQLite and others) their own |
| [metalgldrv](https://github.com/bomberfish/metalgldrv) by bomberfish (OpenGL on Metal) | `vendor/metalgldrv`, `prep/metalgldrv/macshack.patch` | MIT |
| [OpenSSL](https://www.openssl.org) (on-device signing) | fetched by Xcode (`project.yml`) | Apache-2.0 |
| [fishhook](https://github.com/facebook/fishhook) | `host/vendor/fishhook.c` | BSD-3-Clause |
| Unity's Mono fork | `prep/unity-mono` (patch only) | MIT, some third-party parts BSD |
| GNU libstdc++ (for x86 games) | fetched by `prep/aarchx/guest_libstdcxx.sh` and AArchX's `tools/fetch_guest32_cxx.sh` | GPLv3 with the GCC Runtime Library Exception |
| [Madeira](https://github.com/willfaust/Madeira) by Will Faust: Wine, FEX-Emu and DXMT for iOS (MacShack Play's engine) | downloaded by your device from Will's release; its executable's header is made a library's there, the code unchanged. The D3DMetal engine's copy, built from the same source with a patch, is in the Windows kit | GPL-3.0-or-later with the Madeira Converter Exception; Wine LGPL-2.1+. Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games), GPL-3.0 with additional terms, and from MetalSharp by BOR1NG, AGPL-3.0; more are named in the kit's `NOTICE` and `licenses/` |
| [NotProton](https://github.com/NotProtonNot/NotProton) (Steam Play on macOS): its Steam bridge, `ntdll` detour and `steam.exe`, the approach MacShack Play follows | `windows-kit/`, built from NotProton v1.0.3 | GPL-3.0 |
| [Proton](https://github.com/ValveSoftware/Proton) by Valve: `lsteamclient` and `steam_helper`, through NotProton | `windows-kit/` | Steamworks SDK license; BSD-3-Clause |
| Wine, LLVM and mingw-w64 runtime parts inside the Windows kit's programs | `windows-kit/` (texts in the kit's `licenses/`) | their own licenses |
| Apple's [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) 4.0 beta 4: D3DMetal and its Wine dlls (the D3DMetal engine) | in the Windows kit, unmodified (`windows-kit/d3dmetal/build.sh`); converted for iOS on your device | Apple's Game Porting Toolkit license (non-commercial use and distribution); not MacShack's |
| [Heroic Games Launcher](https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher) by the Heroic team and contributors | `heroic-kit/`, built from Heroic v3.0.0-beta.3 with MacShack's patches; your device downloads the kit | GPL-3.0 |
| The npm packages Heroic bundles (about 300, from its own dependencies, in the kit's `backend/main.js` and page) | `heroic-kit/`, their license texts in the kit's `LICENSES/npm` (listed in `LICENSES/npm/README`) | MIT, ISC, BSD, Apache-2.0, OFL-1.1, CC-BY-4.0, MPL-2.0 and others; they include [intro.js](https://introjs.com) (AGPL-3.0), as in upstream Heroic |
| [heroic-gogdl](https://github.com/Heroic-Games-Launcher/heroic-gogdl) (GOG downloads) by the Heroic team, with its Python libraries | `heroic-kit/` (fetched at build time) | GPL-3.0; the libraries Apache-2.0, MIT, BSD-3-Clause, MPL-2.0 |
| [nile](https://github.com/imLinguin/nile) (Amazon downloads) by imLinguin and contributors | `heroic-kit/` (fetched at build time) | GPL-3.0 |
| nile's Python libraries: [protobuf](https://github.com/protocolbuffers/protobuf), [json5](https://github.com/dpranke/pyjson5), [platformdirs](https://github.com/tox-dev/platformdirs) by their authors | `heroic-kit/` (fetched at build time) | BSD-3-Clause, Apache-2.0, MIT |
| [legendary](https://github.com/legendary-gl/legendary) (Epic downloads) by its authors and contributors | `heroic-kit/` (fetched at build time) | GPL-3.0-or-later |
| [filelock](https://github.com/tox-dev/filelock) (used by legendary) by its authors | `heroic-kit/` (fetched at build time) | MIT |
| [pycryptodomex](https://www.pycryptodome.org) (legendary's AES) by Helder Eijs and contributors (parts from PyCrypto) | fetched and built for iOS by `prep/python/fetch_pycryptodomex.sh` (its loader patched by `prep/python/pycryptodomex-ios.patch`), embedded in MacShack | BSD-2-Clause; some parts public domain |
| [Node.js](https://nodejs.org) (runs Heroic) | pinned by `prep/node/fetch_node.sh`; your device downloads it from nodejs.org | MIT; the libraries built into it their own |

Thanks also to [StikDebug](https://github.com/StikDebug/StikDebug) and
[idevice_pair](https://github.com/jkcoxson/idevice_pair), which make JIT possible on a stock iPhone.

Valve's Steam client and Windows files, Madeira, Node.js and the games themselves are not part of this repository:
your device downloads them from their makers. The Windows and Heroic kits are built from this repository and downloaded
from its releases.

## License

MacShack's own code is released under the [MIT License](LICENSE), except `windows-kit/`, which is GPL-3.0-or-later
(see its LICENSE) because it builds on NotProton, and `heroic-kit/`, which is GPL-3.0 because it builds Heroic. MacShack
and MacShack Play never compile or link anything from either.
Third-party components keep their own licenses (table above).
