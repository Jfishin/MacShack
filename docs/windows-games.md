# Windows games

[Back to the README](../README.md)

Until you set them up, Steam is exactly as Valve ships it for Mac: Windows games show in your library but can't be
installed. Setting them up enables Steam Play's compatibility tools, through
[NotProton](https://github.com/NotProtonNot/NotProton). How well a game runs mostly depends on Madeira.

1. [Build and install](building.md#build-and-install) **MacShack Play**.
2. Open MacShack Play and tap **Set up Windows games**. It opens MacShack's Windows games screen (also in MacShack's
   Settings). It shows who made each piece, then downloads and checks:

   | Piece | Downloaded from |
   |---|---|
   | Windows engine: [Madeira](https://github.com/willfaust/Madeira) 0.3.4 by Will Faust (Wine, FEX-Emu, DXMT) | Will Faust's own release; on the device its app executable becomes a library (the Mach-O header only, the code unchanged) |
   | Windows kit: Steam bridge, `steam.exe` and helpers ([windows-kit/](../windows-kit/)); the D3DMetal engine's pieces: Madeira with a small patch, and Apple's Game Porting Toolkit files, unmodified | this repository's `windows-kit` release |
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
  Direct3D 11 and 12. Some games only run on one of the two; [docs/compat-status.md](compat-status.md) says which.
  The kit carries Apple's files as Apple publishes them; your device converts them for iOS (their platform and links,
  as MacShack does for Mac games) and signs them. Apple's license allows this for non-commercial use only.

## Your own Windows games

Local Games runs Windows games from anywhere else: tap **+** there and pick the `.exe`, its folder or a `.zip`. Steam isn't
running behind them. Hold a game for its engine, resolution, frame cap and, when it has several programs, which one starts.
The on-screen controller comes with a game's 3D picture. In a launcher or a game without 3D your finger is the mouse.

Each game has a Windows C: drive of its own. Add a newer version with **Replace Files** and its saves stay; after **Delete,
Keep Saves** they wait until you add the game again.

They can also stay on a USB drive: [Games on an external drive](using-macshack.md#games-on-an-external-drive).

These don't run:

- Installers (`.msi`, most `setup.exe`): install the game on a PC and add the installed folder.
- Programs made with .NET Framework, which the engine doesn't have.
- `.7z` and `.rar` files: unpack them first and add the folder.
- DOS games that need DOSBox or ScummVM.
- Text games that run in a console window: MacShack has none.
- Games without 3D that fill the whole screen: they stay black. Have them run in a window, or try a larger resolution.
- Games made with Unreal Engine 5.8 or later, on the devices where iOS gives apps too little address space. MacShack says so.

## Removing them

**Remove Windows games** on MacShack's Windows games screen (step 2) deletes the Windows parts (about 2 GB) and turns
Steam back to stock at its next start. Installed Windows games are kept, so they come back if you set up again, unless you
choose to delete them too.
