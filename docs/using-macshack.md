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
game in, and the original stays where it is.

- iOS hands MacShack only the file you pick. If an `.exe` needs other files beside it, MacShack says which and asks for
  the folder or the `.zip`.
- **Mac games** are prepared right away. Copying one into MacShack's `Staging` folder with the Files app or Finder and
  tapping **Prepare** works too.
- **Windows games** need [Windows games set up](windows-games.md) first.
  [What works and what doesn't](windows-games.md#your-own-windows-games)

Hold a game's tile for its menu: its settings, its log and Delete. A Mac game's saves always stay. For a Windows game you
choose, and while it runs its menu has **Stop**; add a newer version with **Replace Files** and its saves stay.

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
