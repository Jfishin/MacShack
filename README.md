# MacShack

**Play Mac and Windows games you own on iPhone and iPad, no jailbreak.**

<p align="center">
  <img src="docs/images/hero.jpg" width="820"
       alt="Cyberpunk 2077 running full screen on an iPhone 17 Pro Max, with MacShack's on-screen controller">
</p>

MacShack runs Mac games for Apple silicon natively, and translates Intel Mac games and Windows games as they run. Valve's own
Steam client is built in, with your library, cloud saves and controllers. MacShack contains no games and no Valve
software: you bring your games, and your device downloads Steam from Valve.

<sub>You install it with your own Apple developer account. A free one works, with limits.</sub>

## What it does

| Feature | What you get |
|---|---|
| **Mac games** | Apple silicon and Intel games, from Steam or your own files. [Using MacShack](docs/using-macshack.md) |
| **Windows games** | Install from Steam and press Play, as on a Steam Deck. Optional. [Set them up](docs/windows-games.md) |
| **GOG, Epic and Amazon** | Through Heroic Games Launcher. Optional. [Set it up](docs/heroic.md) |
| **Your own games** | Add a `.app`, `.exe`, `.zip` or folder, from itch.io for example. [Local Games](docs/using-macshack.md#local-games) |
| **External drives** | Play games, or a whole Steam library, straight from a USB drive. [How](docs/external-drives.md) |
| **TV or monitor** | Games fill it over a cable or AirPlay, and your device becomes the controller. Needs iOS 27. [How](docs/external-display.md) |
| **Controls** | Any controller, keyboard or mouse, or on-screen controls you can rearrange. [Controls](docs/controls.md) |
| **Desktop** | Pin games and start them with a double tap, without Big Picture. [The desktop](docs/desktop.md) |

Does your game run? [See the games tried so far](docs/compat-status.md).

### Guides

| Set up | Play | Look up |
|---|---|---|
| [Building and installing](docs/building.md)<br>[Using MacShack](docs/using-macshack.md)<br>[Windows games](docs/windows-games.md)<br>[GOG, Epic and Amazon](docs/heroic.md) | [Controls](docs/controls.md)<br>[The desktop](docs/desktop.md)<br>[External drives](docs/external-drives.md)<br>[TV or monitor](docs/external-display.md) | [Games tried so far](docs/compat-status.md), with [notes](docs/compat-notes.md)<br>[How it works](docs/how-it-works.md)<br>[Debugging a game](docs/compat-playbook.md)<br>[Contributing](CONTRIBUTING.md) |

## Screenshots

<p align="center">
  <img src="docs/images/desktop.jpg" width="820"
       alt="MacShack's desktop on an iPhone: pinned games at the side, and a dock with Steam, Heroic Games Launcher, Local Games, Files and Settings">
  <br><em>The desktop, with pinned games</em>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/images/open-mac-game.webp" width="100%" alt="Mina the Hollower opened from its icon on MacShack's desktop on an iPad, up to its title screen"></td>
    <td width="50%"><img src="docs/images/open-windows-game.webp" width="100%" alt="over the hill opened from its icon on MacShack's desktop on an iPad, up to its main menu"></td>
  </tr>
  <tr>
    <td align="center">A Mac game: Mina the Hollower</td>
    <td align="center">A Windows game: over the hill</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/open-steam.webp" width="100%" alt="Steam Big Picture opened from MacShack's desktop: the home screen, then a Windows game's MacShack Play settings"></td>
    <td width="50%"><img src="docs/images/open-heroic.webp" width="100%" alt="Heroic Games Launcher opened from MacShack's desktop: the library, a game's page and its MacShack Play settings"></td>
  </tr>
  <tr>
    <td align="center">Steam Big Picture</td>
    <td align="center">Heroic Games Launcher</td>
  </tr>
</table>

<p align="center"><em>All four opened from the desktop on an iPad Pro (M5). Loading is sped up.</em></p>

<p align="center">
  <img src="docs/images/over-the-hill.jpg" width="820"
       alt="The Windows game over the hill on an iPad Pro at 60 frames per second, with Apple's Metal HUD showing MetalFX at work">
  <br><em>over the hill, a Windows game, at 60 fps on an iPad Pro (M5). Its DLSS runs on Apple's MetalFX.</em>
</p>

<p align="center">
  <img src="docs/images/monitor.jpg" width="640"
       alt="The Mac game Mina the Hollower on a monitor at 60 frames per second, with the iPad below it showing the on-screen controller">
  <br><em>Mina the Hollower on a monitor, with the iPad as its controller</em>
</p>

## How it works

<p align="center">
  <img src="docs/images/how-it-works.svg" width="900"
       alt="Two apps work together. MacShack is the app you open: its desktop, Steam, Heroic Games Launcher, preparing and signing games, and the JIT helper. MacShack Play runs every game: Apple silicon and Intel Mac games on MacShack's macOS shims, and Windows games on Madeira. Games are on the device or an external drive, and the picture is on the device or on a TV or monitor.">
</p>

[Each piece in more detail](docs/how-it-works.md)

## Good to know

- **Free Apple accounts:** apps stop opening after 7 days, until you install them again. With a paid account it is a year.
- **A helper app:** Intel games, Windows games and Mac games made with Unity's Mono or .NET need LocalDevVPN switched on when they start.
- **Windows games** run on [Madeira](https://github.com/willfaust/Madeira) by Will Faust, so what runs depends on Madeira.
  Fixes for games belong there, where everyone who uses it gets them. [If a game doesn't run](docs/windows-games.md#if-a-game-doesnt-run)

## Get started

MacShack is source only for now: you build it on a Mac and install it with your own Apple developer account. A free one
works, with limits. You need:

- a Mac with Xcode 27 or newer
- an iPhone or iPad on iOS 26 or later, with Developer Mode on
- LocalDevVPN on the device, for Intel games, Windows games and Mac games made with Unity's Mono or .NET

Follow the [build and install guide](docs/building.md). MacShack walks you through the rest on its
[first run](docs/using-macshack.md#first-run).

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
