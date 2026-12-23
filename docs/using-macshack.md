# Using MacShack

[Back to the README](../README.md)

## First run

MacShack walks you through three steps:

1. **Signing certificate.** AirDrop your `.p12` and enter its password. MacShack signs each game on your device with it.
2. **Pairing file.** AirDrop `pairingFile.plist`, for JIT.
3. **Set up Steam.** MacShack downloads Valve's macOS Steam client from Valve (about 420 MB), prepares it on your
   device and opens Big Picture. Sign in with your Steam account.

After that, MacShack opens to its desktop. The dock has Steam Big Picture, Heroic Games Launcher, Local Games, Files and
Settings; the last icon switches to the classic screen, the same choices as big buttons.
Hold the Dynamic Island during a game for MacShack's menu (frame rate, keyboard, quit); on iPad, hold the middle of the
screen's side edge, where the island would be.

## Mac games

- **From Steam Big Picture** (recommended; then [pin them](desktop.md) if you like): install and play as on a Mac.
  Apple silicon games are prepared on your device the first time they start; Intel games are translated as they run.
  Both use Valve's own Steam, so cloud saves and achievements work as on a Mac.
- **From Local Games:** copy a Mac game you own (its `.app`, or the whole game folder) into MacShack's `Staging` folder
  with the Files app or Finder, then tap **Prepare** in Local Games. Steam isn't running behind these games, so a game
  that requires Steam won't start this way.

## Per-game settings

Hold the Dynamic Island during a game (on iPad, the middle of the screen's side edge) for MacShack's menu. Each game has
a frame-rate cap, render scale, resolution, memory swap and launch options.

A Mac game started from Steam also takes them in its Steam launch options, for that run:

```
SHACK_FPS=40 SHACK_SCALE=1.5 SHACK_RES=1280x720 MTL_HUD_ENABLED=1
```

That is the frame cap (0 = uncapped), the render scale, the resolution and the Metal HUD. Leave out `%command%`: Steam on
a Mac runs a launch option before `%command%` as the program.

## More

- [The desktop](desktop.md): pinned games, Files, windows, controller and keyboard.
- [Windows games](windows-games.md)
- [Heroic Games Launcher](heroic.md): GOG, Epic and Amazon games.
