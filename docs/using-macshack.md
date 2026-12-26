# Using MacShack

[Back to the README](../README.md)

## First run

MacShack walks you through three steps:

1. **Signing certificate.** AirDrop your `.p12` and enter its password. MacShack signs each game on your device with it.
2. **Pairing file.** AirDrop `pairingFile.plist`, for JIT.
3. **Set up Steam.** MacShack downloads Valve's macOS Steam client from Valve (about 410 MB), prepares it on your
   device and opens Big Picture. Sign in with your Steam account.

After that, MacShack opens to its desktop. The dock has Steam Big Picture, Heroic Games Launcher, Local Games, Files and
Settings; the last icon switches to the classic screen, the same choices as big buttons.
Hold the Dynamic Island during a Mac game for MacShack's menu (frame rate, keyboard, quit); on iPad, hold the middle of the
screen's side edge, where the island would be.

## Mac games

- **From Steam Big Picture** (recommended; then [pin them](desktop.md) if you like): install and play as on a Mac.
  Apple silicon games are prepared on your device the first time they start; Intel games are translated as they run.
  Both use Valve's own Steam, so cloud saves and achievements work as on a Mac.
- **From Local Games** (next section): Steam isn't running behind these games, so a game that requires Steam won't start
  this way.

## Local Games

For games you own that come from neither Steam nor Heroic, from itch.io for example. Tap **+** and pick a Windows `.exe`,
a Mac `.app`, a `.zip`, or the game's whole folder: open the folder in the picker, then tap **Open**. MacShack copies the
game in, and the original stays where it is. Games in your [external drive's folder](#games-on-an-external-drive) are not copied.

- iOS hands MacShack only the file you pick. If an `.exe` needs other files beside it, MacShack says which and asks for
  the folder or the `.zip`.
- **Mac games** are prepared right away. Copying one into MacShack's `Staging` folder with the Files app or Finder and
  tapping **Prepare** works too.
- **Windows games** need [Windows games set up](windows-games.md) first.
  [What works and what doesn't](windows-games.md#your-own-windows-games)

Hold a game's tile for its menu: its settings, its log and Delete. A Mac game's saves always stay. For a Windows game you
choose, and while it runs its menu has **Stop**; add a newer version with **Replace Files** and its saves stay.

### Games on an external drive

Games can stay on a USB drive and run from there. Open **Settings > External Drive** (on the desktop: **Settings > Games**)
and tap **Choose Folder…**.

1. Pick the folder that holds your games. MacShack adds one small file there, `MacShack Library.plist`, to know it again.
2. MacShack Play opens and asks for the same folder. Tap **Open**: iOS wants each app to be given it once.

The folder is then in **Files** on the desktop, under Locations. Hold a Windows `.exe` or a Mac `.app` there and choose
**Pin Game to Desktop**, or tap **+** in Local Games and pick a game in that folder: it is not copied either, and stays listed
until you remove it. Pinned games are in Local Games too, where you find their settings. To have all of the folder's games
listed there, also those in subfolders, turn on **Scan this folder for games**. Games in a Steam library on the drive are left
out: they need Steam.

- **+** still copies a `.zip`, and a game elsewhere on a drive. MacShack says so first. If a copy of a game is there already, the
  one on the drive is called “Name (Drive)”. A Mac game can't be there twice: delete the copy first, its saves stay.
- On your device are only a game's small entry, its saves (a Windows game's C: drive too) and, for an Apple silicon
  Mac game, its prepared code: about the size of the game's program files, without its data.
- MacShack never moves, changes or deletes the games. Taking a pin off or turning the scan off keeps your saves. A game
  itself may save beside its program, as on a computer; that goes to the drive.
- While the drive is unplugged, its games have a yellow badge and don't start. Plug it back in and the badge goes. If it
  stays, choose the folder again in Settings. Keep the drive plugged in while you play.

## Per-game settings

Hold the Dynamic Island during a Mac game (on iPad, the middle of the screen's side edge) for MacShack's menu. Each game has
a frame-rate cap, render scale, resolution, memory swap and launch options. A Windows game's are
[in Steam, Heroic or Local Games](windows-games.md).

A Mac game started from Steam also takes them in its Steam launch options, for that run:

```
SHACK_FPS=40 SHACK_SCALE=1.5 SHACK_RES=1280x720 MTL_HUD_ENABLED=1
```

That is the frame cap (0 = uncapped), the render scale, the resolution and the Metal HUD (most games that draw with OpenGL
don't show it). Leave out `%command%`: Steam on a Mac runs a launch option before `%command%` as the program.

## More

- [The desktop](desktop.md): pinned games, Files, windows, controller and keyboard.
- [Windows games](windows-games.md)
- [Heroic Games Launcher](heroic.md): GOG, Epic and Amazon games.
