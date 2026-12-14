# MacShack

**Play the Mac and Windows games you own on an iPhone or iPad. No jailbreak.**

<p align="center">
  <img src="docs/images/hero.jpg" width="820"
       alt="Cyberpunk 2077 running full screen on an iPhone 17 Pro Max, with MacShack's on-screen controller">
</p>

MacShack is an iOS app that runs desktop games on Apple's mobile devices. Mac games built for Apple silicon run natively;
Intel Mac games and Windows games are translated as they run. MacShack sets up Valve's own Steam client on your device:
Big Picture, sign-in, downloads, cloud saves and controllers, the way they work on a Mac. For GOG, Epic and Amazon
games it runs the open-source Heroic Games Launcher the same way.

## What it does

- **Apple silicon Mac games run natively:** Unity, Unreal, Godot, GameMaker, SDL and more. MacShack adapts each game's
  code for iOS and signs it on the device; the game's files stay untouched.
- **Intel Mac games** are translated to ARM as they run, by [AArchX](https://github.com/mont127/AArchX).
- **Windows games** (optional) run in **MacShack Play**, a companion app, on Will Faust's Madeira (Wine) engine. Set
  them up once, then install them from Big Picture and press Play, as on a Steam Deck. Direct3D goes through DXMT or,
  per game, Apple's D3DMetal (Direct3D 12 too). *Early, but real games play;* how well a game runs mostly depends on
  Madeira.
- **Steam, built in.** Valve's macOS Steam client runs inside MacShack in Big Picture mode, set up on the device from
  Valve's servers. When you set up Windows games, Steam Play compatibility tools are enabled by
  [NotProton](https://github.com/NotProtonNot/NotProton); until then Steam stays exactly as Valve ships it.
- **Heroic Games Launcher** (optional): your GOG, Epic and Amazon libraries, in the open-source
  [Heroic](https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher) running inside MacShack. Its Mac games run
  natively and its Windows games in MacShack Play, once Windows games are set up.
- **Local Games:** any Mac game you copy in yourself. Place games in MacShack's `Staging` folder and prepare them on
  the device.
- **Controllers:** any Bluetooth controller, or MacShack's on-screen Xbox-style pad.
- **Per-game tuning:** frame-rate cap, render scale, resolution, memory swap and launch options. Hold the Dynamic Island
  during a game (on iPad, the middle of the screen's side edge) for MacShack's menu. A Mac game started from Steam also
  takes them in its Steam launch options, for that run: `SHACK_FPS=40 SHACK_SCALE=1.5 SHACK_RES=1280x720
  MTL_HUD_ENABLED=1` (frame cap, 0 = uncapped; render scale; resolution; the Metal HUD), without `%command%` (Steam on a
  Mac runs a launch option before `%command%` as the program).

MacShack contains no games and no Valve software. You bring the games you own, and Steam is downloaded from Valve on
your device.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/tunic-big-picture.gif"
       alt="From MacShack's first screen into Steam Big Picture, then launching TUNIC to its title screen with the performance HUD"></td>
    <td width="50%"><img src="docs/images/heroic-cat-quest.gif"
       alt="From MacShack's first screen into Heroic Games Launcher's Console Mode, out to its library, then launching Cat Quest, a Windows game, on D3DMetal to its title screen with the performance HUD"></td>
  </tr>
  <tr>
    <td align="center"><em>From the first screen to TUNIC, through Steam Big Picture (real time, iPad Pro M5)</em></td>
    <td align="center"><em>Heroic Games Launcher: into Console Mode and out, then Cat Quest (Windows) on D3DMetal 4.0b4 (real time, iPad Pro M5)</em></td>
  </tr>
</table>

<table>
  <tr>
    <td width="33%"><img src="docs/images/first-screen.jpg" width="100%" alt="MacShack's first screen on an iPad: Steam Big Picture, Heroic Games Launcher, Local Games and Settings"></td>
    <td width="33%"><img src="docs/images/big-picture.jpg" width="100%" alt="Steam Big Picture running inside MacShack on an iPad"></td>
    <td width="33%"><img src="docs/images/touch-controls.jpg" width="100%" alt="Factorio on an iPad with MacShack's on-screen controller"></td>
  </tr>
  <tr>
    <td align="center">First screen</td>
    <td align="center">Steam Big Picture</td>
    <td align="center">Factorio with the on-screen controller</td>
  </tr>
</table>

## How it works

<p align="center">
  <img src="docs/images/how-it-works.svg" width="900"
       alt="Two apps work together. MacShack is the app you open: its own screens, Steam Big Picture, Heroic Games Launcher (its Mac version) for GOG, Epic and Amazon, preparing and signing games, and the JIT helper. MacShack Play is where every game runs: Apple silicon Mac games on MacShack's macOS shims, Intel Mac games through AArchX on the same shims, and Windows games from Steam or Heroic on Madeira (Wine, FEX, and DXMT or D3DMetal). Both sit on iOS and share game files, saves and settings.">
</p>

- **Prepare and sign.** iOS runs only code signed for the app. MacShack rewrites a game's executables for iOS and signs
  them on the device with your own developer certificate, then loads them against the untouched game files.
- **Shims.** Mac games call macOS frameworks that iOS lacks. MacShack ships a stand-in for each one, built on the real
  iOS framework: AppKit on UIKit, IOKit's gamepad API on GameController, desktop OpenGL on OpenGL ES, Core Audio and
  more.
- **JIT.** Games that compile code while they run (Unity's Mono, .NET, Intel and Windows games) need executable memory, which
  iOS grants only through a debugger. MacShack's built-in helper (StikJIT) attaches at launch and prepares that memory.
  Unity Mono details: [prep/unity-mono/README.md](prep/unity-mono/README.md).
- **Intel games.** AArchX translates x86-64 code to ARM inside MacShack Play and routes the game's system calls to the
  same shims. Details: [prep/aarchx/README.md](prep/aarchx/README.md).
- **Steam.** iOS allows an app no child processes, so Valve's Steam client and its Chromium interface run inside
  MacShack's one process, and the games it starts run in MacShack Play. Details:
  [docs/compat-playbook.md](docs/compat-playbook.md#steam-inside-the-game) and the Mac prototype it grew from,
  [prep/steam-onehost/README.md](prep/steam-onehost/README.md).
- **Heroic.** MacShack runs the Mac version of Heroic Games Launcher, an Electron app. Its backend runs on Node.js and its store
  tools (heroic-gogdl for GOG, legendary for Epic, nile for Amazon) on Python, both inside MacShack's one process, and
  its pages show in a web view. The games it starts run in MacShack Play, like Steam's. Heroic and its tools come in a
  kit your device downloads when you set Heroic up; how it is built is in [heroic-kit/](heroic-kit/README.md).
- **MacShack Play.** Every game runs in a second app that takes the foreground with Game Mode (more memory, CPU and GPU
  priority), a fresh process each time, while Steam keeps running in MacShack behind it, so one game can follow another
  without restarting MacShack. Windows games get there through Steam Play or Heroic; Steam's talk to that same Steam
  through NotProton's Steam bridge. The Windows parts are downloaded by your device when you set them up (see
  [Windows games](#windows-games-optional)); the parts MacShack builds itself are in [windows-kit/](windows-kit/).

## Building

MacShack is source only for now: you build it on a Mac and install it with your own Apple developer account.

### What you need

**On your Mac**

- Xcode 26.4 or newer (Mac App Store), signed in to your Apple Account (Xcode > Settings > Accounts).
- [Homebrew](https://brew.sh), then XcodeGen, CMake and Ninja: `brew install xcodegen cmake ninja` (CMake and Ninja
  build the OpenGL driver, metalgldrv; without them the apps build without it).
- An Apple developer account. A free one works, with limits: apps stop opening after 7 days until you install them
  again, at most 3 apps can be installed through it at once, and it can register 10 new App IDs a week. MacShack uses
  two App IDs (the app and its JIT extension); MacShack Play, where games run, is a third, and a second installed app.

**On your iPhone or iPad**

- iOS 26 or later (tested on iOS 27, iPhone 17 Pro Max and iPad Pro M5).
- Developer Mode on: Settings > Privacy & Security > Developer Mode. It appears after the device has been connected to
  Xcode once.
- On iPad, Full Screen Apps (Settings > Multitasking & Gestures) for mouse look: on Windowed Apps, iPadOS does not lock
  the pointer, so the cursor stays and the camera stops at the screen's edge (the app switcher and back is a stopgap).
- LocalDevVPN, turned on. Games that need JIT (Unity Mono, Intel and Windows games) start only while it is on.
- Free space: Steam is a 420 MB download and its setup needs 3 GB free; Windows games take about 400 MB more; plus your
  games.

**For MacShack's first run** (it asks for these, sent over with AirDrop):

- Your development certificate as a `.p12` file with a password: Keychain Access > My Certificates > the Apple
  Development certificate > Export. Xcode creates that certificate the first time it signs an app for your account,
  so this comes after your first build.
- Your device's pairing file in the RPPairing (Remote Pairing) format, made on your Mac with
  [idevice_pair](https://github.com/jkcoxson/idevice_pair) and saved as `pairingFile.plist`. An older pairing file
  stops JIT with "missing public_key".
- Your Steam account.

A Bluetooth controller is nice to have; MacShack also has an on-screen pad.

### Build and install

```sh
git clone --recurse-submodules https://github.com/Jfishin/MacShack.git && cd MacShack
git -C vendor/AArchX apply ../../prep/aarchx/macshack.patch
curl -LO https://github.com/Jfishin/MacShack/releases/download/prebuilt-deps/macshack-prebuilt-deps.tar.gz
tar -xzf macshack-prebuilt-deps.tar.gz
prep/python/fetch_python.sh
prep/python/fetch_pycryptodomex.sh
```

The `prebuilt-deps` download holds Unity's Mono rebuilt for MacShack's JIT and AArchX's data for Intel games, which
take special tools to build. Both can be rebuilt from `prep/unity-mono` and `prep/aarchx`; sources and licenses are in
`build/prebuilt-deps-NOTICE.txt`. `fetch_python.sh` downloads python.org's Python for iOS, which MacShack embeds, and
`fetch_pycryptodomex.sh` builds pycryptodomex for it (legendary's AES, for Epic downloads) into `vendor/python-packages`.

Create `Signing.local.xcconfig` in the same folder (git ignores it) with your team ID and a bundle ID of your own:

```
DEVELOPMENT_TEAM = ABCDE12345
MACSHACK_BUNDLE_ID = com.yourname.macshack
```

Your team ID is in Xcode > Settings > Accounts, or at developer.apple.com under Membership. Then generate the project,
build and install (`xcrun devicectl list devices` shows your device's ID):

```sh
xcodegen generate
xcodebuild -project MacShack.xcodeproj -scheme MacShack -configuration Release \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build build
xcrun devicectl device install app --device <device-id> build/Build/Products/Release-iphoneos/MacShack.app
```

Then build and install **MacShack Play** the same way, with `-scheme MacShackPlay` and
`build/Build/Products/Release-iphoneos/MacShackPlay.app`: every game runs in it. You can also open
`MacShack.xcodeproj` in Xcode and run either scheme on your device.

## Using MacShack

### First run

MacShack walks you through three steps:

1. **Signing certificate.** AirDrop your `.p12` and enter its password. MacShack signs each game on your device with it.
2. **Pairing file.** AirDrop `pairingFile.plist`, for JIT.
3. **Set up Steam.** MacShack downloads Valve's macOS Steam client from Valve (about 420 MB), prepares it on your
   device and opens Big Picture. Sign in with your Steam account.

After that, MacShack opens to four buttons: **Steam Big Picture**, **Heroic Games Launcher**, **Local Games** and **Settings**.
Hold the Dynamic Island during a game for MacShack's menu (frame rate, keyboard, quit); on iPad, hold the middle of the
screen's side edge, where the island would be.

### Mac games

- **From Steam Big Picture** (recommended): install and play as on a Mac. Apple silicon games are prepared on your
  device the first time they start; Intel games are translated as they run. Both use Valve's own Steam, so cloud saves
  and achievements work as on a Mac.
- **From Local Games:** copy a Mac game you own (its `.app`, or the whole game folder) into MacShack's `Staging` folder
  with the Files app or Finder, then tap **Prepare** in Local Games. Steam isn't running behind these games, so a game
  that requires Steam won't start this way.

### Windows games (optional)

Until you set them up, Steam is exactly as Valve ships it for Mac: Windows games show in your library but can't be
installed.

1. Build and install **MacShack Play** (above).
2. Open MacShack Play and tap **Set up Windows games**. It opens MacShack's Windows games screen (also in MacShack's
   Settings). It shows who made each piece, then downloads and checks:

   | Piece | Downloaded from |
   |---|---|
   | Windows engine: [Madeira](https://github.com/willfaust/Madeira) 0.2.0 by Will Faust (Wine, FEX-Emu, DXMT) | Will Faust's own release; on the device its app executable becomes a library (the Mach-O header only, the code unchanged) |
   | Windows kit: Steam bridge, `steam.exe` and helpers ([windows-kit/](windows-kit/)); the D3DMetal engine's pieces: Madeira with a small patch, and Apple's Game Porting Toolkit files, unmodified | this repository's `windows-kit` release |
   | Steam's Windows files | Valve's servers |

   Each download is checked against a pinned checksum. MacShack then applies NotProton's small patch to your copy of
   the engine, makes the second engine (below) and signs both with your certificate for MacShack Play.
3. **Restart MacShack** (swipe it away in the app switcher and open it again). Steam now offers Windows games: install
   one to the "MacShack Play" library and press Play. It runs in MacShack Play, with Steam behind it in MacShack.

A Windows game's settings are in Steam, as on a Mac with NotProton: the game's **Properties > Compatibility** has
MacShack Play's section (resolution and scaling, frame rate limit, MetalFX upscaling, the Metal HUD, and the engine's
compatibility switches, each with a note on what it does). They are kept in the game's launch options. With nothing
chosen a game gets a size that fills this screen. A hardware keyboard, mouse or trackpad reaches the game as itself,
not as a controller, and the on-screen controller hides while one is in use.

**Two engines.** Every Windows game runs on Madeira's Wine and FEX. For Direct3D there are two choices, picked per
game in Steam, under **Properties > Compatibility > Force the use of a specific Steam Play compatibility tool**:

- **MacShack Play** (the default): Madeira as Will Faust publishes it, Direct3D 11 through DXMT.
- **MacShack Play (D3DMetal)**: Apple's D3DMetal from the [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/),
  Direct3D 11 and 12. Some games only run on one of the two; [docs/compat-status.md](docs/compat-status.md) says which.
  The kit carries Apple's files as Apple publishes them; your device converts them for iOS (their platform and links,
  as MacShack does for Mac games) and signs them. Apple's license allows this for non-commercial use only.

**Remove Windows games** on the same screen deletes the Windows parts (about 400 MB) and turns Steam back to stock at
its next start. Installed Windows games are kept, so they come back if you set up again, unless you choose to delete
them too.

### Heroic Games Launcher (GOG, Epic and Amazon games)

The first screen's **Heroic Games Launcher** button opens Heroic, the open-source game launcher, for your GOG, Epic and
Amazon libraries. The first time it reads **Set up Heroic Games Launcher**: it shows who made each piece, then downloads
MacShack's Heroic kit (Heroic, built from `heroic-kit/`) and Node.js, which runs it, and checks both. Heroic opens in
its controller screens (Console Mode); sign in to a store on its Stores page in the desktop view. Games install to
`Games/Heroic` in MacShack's shared folder. Heroic's Zoom setting (Settings > Accessibility) sizes its page; an iPhone
starts at 80%.

Its Windows games run in MacShack Play, so they need **Set up Windows games** (above) first; until then Heroic says
"Windows games are not set up yet". Heroic's pre-launch setup steps for a game (GOG install scripts, registry keys) are
recorded but cannot run yet: Madeira 0.2.0 has no x86_64 `cmd.exe`.

A Windows game's own settings choose the engine, as Steam's Compatibility page
does: the Wine tab's **Wine version** offers **MacShack Play** (the default, DXMT) and, once the D3DMetal engine is set
up, **MacShack Play (D3DMetal)** (restart MacShack after setting it up). The Advanced tab carries MacShack Play's
settings, the same ones as on Steam (display, compatibility, controls), above Launch options. An Epic game gets Epic's
sign-in for the game as on a PC, and Heroic's Stop quits it. Windows games that are 32-bit don't run in MacShack Play
yet, from any store.

This is Heroic Games Launcher for Mac, packaged for iOS by MacShack. It is unofficial: report problems to MacShack, not
to the Heroic team. For now it shows GOG, Epic and Amazon only; Heroic's own Wine management, Steam and the other stores are
turned off or hidden in it. Steam and Heroic can't both run in one session: after one of them, restart MacShack to open
the other.

## Contributing and docs

- [CONTRIBUTING.md](CONTRIBUTING.md): checks that run on a Mac, and the rules for changes.
- [docs/compat-playbook.md](docs/compat-playbook.md): how to bring up a game that doesn't run yet.
- [docs/compat-status.md](docs/compat-status.md): every game tried, and what's still open.

## Credits and licenses

MacShack stands on these projects:

| Component | Where | License |
|---|---|---|
| [AArchX](https://github.com/mont127/AArchX) (x86-64 translator) | `vendor/AArchX`, `prep/aarchx/macshack.patch` | LGPL-2.1, built as its own library (`libOcerz`) so it stays replaceable |
| [ZSign](https://github.com/zhlynn/zsign) (on-device signing) | `vendor/zsign`, `prep/zsign-*.patch` | MIT |
| [StikJIT](https://github.com/StikDebug/StikJIT) (JIT helper), with [idevice](https://github.com/jkcoxson/idevice) inside | `vendor/StikJIT` | MPL-2.0; idevice MIT |
| [CPython](https://www.python.org) (python.org's iOS framework, for Heroic's store tools) | fetched by `prep/python/fetch_python.sh` into `vendor/Python.xcframework`, embedded in MacShack | PSF License 2.0; the libraries built into it (OpenSSL, libffi, SQLite and others) their own |
| [fishhook](https://github.com/facebook/fishhook) | `host/vendor/fishhook.c` | BSD-3-Clause |
| Unity's Mono fork | `prep/unity-mono` (patch only) | MIT, some third-party parts BSD |
| GNU libstdc++ (for x86 games) | fetched by `prep/aarchx/guest_libstdcxx.sh` and `guest32_libstdcxx.sh` | GPLv3 with the GCC Runtime Library Exception |
| [Madeira](https://github.com/willfaust/Madeira) by Will Faust: Wine, FEX-Emu and DXMT for iOS (MacShack Play's engine) | downloaded by your device from Will's release; its executable's header is made a library's there, the code unchanged | GPL-3.0-or-later with the Madeira Converter Exception; Wine LGPL-2.1+ |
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
