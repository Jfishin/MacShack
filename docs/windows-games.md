# Windows games

[Back to the README](../README.md)

Until you set them up, Steam is exactly as Valve ships it for Mac: Windows games show in your library but can't be
installed. Setting them up enables Steam Play's compatibility tools, through
[NotProton](https://github.com/NotProtonNot/NotProton). What runs, and how well, depends on Madeira:
see [If a game doesn't run](#if-a-game-doesnt-run).

1. [Build and install](building.md#build-and-install) **MacShack Play**.
2. Open MacShack Play and tap **Set up Windows games**. It opens MacShack's Windows games screen (also in MacShack's
   Settings). It shows who made each piece, then downloads and checks:

   | Piece | Downloaded from |
   |---|---|
   | Windows engine: [Madeira](https://github.com/willfaust/Madeira) 0.3.23 by Will Faust (Wine, FEX-Emu, DXMT) | Will Faust's own release; on the device its app executable becomes a library (the Mach-O header only, the code unchanged) |
   | Windows kit: Steam bridge, `steam.exe` and helpers ([windows-kit/](../windows-kit/)); the D3DMetal engine's pieces: Madeira with a small patch, and Apple's Game Porting Toolkit files, unmodified | this repository's `windows-kit` release |
   | Steam's Windows files | Valve's servers |

   Each download is checked against a pinned checksum. MacShack then applies NotProton's small patch to your copy of
   the engine, makes the [second engine](#two-engines) and signs both with your certificate for MacShack Play.
3. **Restart MacShack** (swipe it away in the app switcher and open it again). Steam now offers Windows games: install
   one to the "MacShack Play" library and press Play. It runs in MacShack Play, with Steam behind it in MacShack.

## Settings

Every Windows game has the same settings, wherever it comes from: resolution and scaling, frame rate limit, upscaling, the
Metal HUD, and the engine's compatibility switches, each with a note on what it does.

- **Steam**: the game's **Properties > Compatibility**. They are kept in its launch options.
- **Heroic**: the game's **Settings > Advanced**. The engine is on the Wine tab.
- **Local Games**: hold the game and tap **Compatibility…**. With a controller, press Y.

With nothing chosen a game gets a size that fills this screen. A hardware keyboard, mouse or trackpad reaches the game as itself,
not as a controller, and the on-screen controller hides while one is in use.

## Two engines

Every Windows game runs on Madeira's Wine and FEX. For Direct3D there are two choices, picked per game: in Steam under
**Properties > Compatibility > Force the use of a specific Steam Play compatibility tool**, in Heroic on the Wine tab, in
Local Games at the top of **Compatibility**.

- **MacShack Play** (the default): Madeira as Will Faust publishes it, Direct3D 11 through DXMT.
- **MacShack Play (D3DMetal)**: Apple's D3DMetal from the [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/),
  Direct3D 11 and 12. Some games only run on one of the two; the [notes per game](compat-notes.md) say which.
  The kit carries Apple's files as Apple publishes them; your device converts them for iOS (their platform and links,
  as MacShack does for Mac games) and signs them. Apple's license allows this for non-commercial use only.

Some settings belong to one engine and show only with it. MetalFX upscaling, frame generation and "Report an NVIDIA GPU" are
DXMT's. **DLSS through MetalFX** is D3DMetal's: a game with DLSS sees an NVIDIA card, you turn DLSS on in the game, and Apple's
MetalFX does the work. It is new: so far it was seen in [over the hill and, with graphics errors, CONTROL Resonant](compat-notes.md#windows-games-macshack-play), on an iPad Pro.

## Your own Windows games

Local Games runs Windows games from anywhere else: tap **+** there and pick the `.exe`, its folder or a `.zip`. Steam isn't
running behind them. Hold a game for its **Compatibility** settings and, when it has several programs, which one starts.
The on-screen controller comes with a game's 3D picture. In a launcher or a game without 3D your finger is the mouse.

Each game has a Windows C: drive of its own. Add a newer version with **Replace Files** and its saves stay; after **Delete,
Keep Saves** they wait until you add the game again.

They can also stay on a USB drive: [Games on an external drive](external-drives.md).

These don't run:

- Installers (`.msi`, most `setup.exe`): install the game on a PC and add the installed folder.
- Programs made with .NET Framework, which the engine doesn't have.
- `.7z` and `.rar` files: unpack them first and add the folder.
- DOS games that need DOSBox or ScummVM.
- Text games that run in a console window: MacShack has none.
- Games without 3D that fill the whole screen: they stay black. Have them run in a window, or try a larger resolution.
- Games made with Unreal Engine 5.8 or later, on the devices where iOS gives apps too little address space. MacShack says so.

## If a game doesn't run

MacShack brings Madeira together with Steam, Heroic, your controls and your screens. Making each Windows game compatible is
Madeira's work, and MacShack doesn't aim to keep a set of game fixes of its own. A fix made in Madeira reaches everyone who
uses it, and comes to MacShack with the next version of the engine.

1. Try the other [engine](#two-engines) and the game's [settings](#settings), and look for it in the
   [notes per game](compat-notes.md).
2. Try it in [Madeira's own app](https://github.com/willfaust/Madeira), if you can. If it fails there too, report it to
   [Madeira](https://github.com/willfaust/Madeira/issues).
3. If it only fails in MacShack, or the trouble is with Steam, Heroic, controls or the screen, report it to
   [MacShack](https://github.com/Jfishin/MacShack/issues).

If you fix a game yourself, please offer the fix to Madeira first.

## Removing them

**Remove Windows games** on MacShack's Windows games screen (step 2) deletes the Windows parts (about 2 GB) and turns
Steam back to stock at its next start. Installed Windows games are kept, so they come back if you set up again, unless you
choose to delete them too.
