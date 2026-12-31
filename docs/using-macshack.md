# Using MacShack

[Back to the README](../README.md)

## First run

MacShack walks you through three steps:

1. **Signing certificate.** AirDrop your `.p12` and enter its password. MacShack signs each game on your device with it.
2. **Pairing file.** AirDrop `pairingFile.plist`, for JIT.
3. **Set up Steam.** MacShack downloads Valve's macOS Steam client from Valve (about 410 MB), prepares it on your
   device and opens Big Picture. Sign in with your Steam account.

After that, MacShack opens to [its desktop](desktop.md). The dock has Steam Big Picture, Heroic Games Launcher, Local Games,
Files and Settings; the last icon switches to the classic screen, the same choices as big buttons.

## Mac games

Install and play from Steam Big Picture as on a Mac, with cloud saves and achievements. Apple silicon games are prepared
on your device the first time they start; Intel games are translated as they run. To skip Big Picture, [pin a
game](desktop.md#pin-a-game-skip-big-picture) to the desktop.

Steam stays open while you use another app, so you come back to where you were. That uses some battery: quit Steam when you
are done playing.

## Local Games

For games you own that come from neither Steam nor Heroic, from itch.io for example. Tap **+** and pick a Windows `.exe`,
a Mac `.app`, a `.zip`, or the game's whole folder: open the folder in the picker, then tap **Open**. MacShack copies the
game in, and the original stays where it is. Games in an [external drive's folder](external-drives.md) are not copied.

- Steam isn't running behind these games, so one that requires Steam won't start this way.
- iOS hands MacShack only the file you pick. If an `.exe` needs other files beside it, MacShack says which and asks for
  the folder or the `.zip`.
- **Mac games** are prepared right away. Copying one into MacShack's `Staging` folder with the Files app or Finder and
  tapping **Prepare** works too.
- **Windows games** need [Windows games set up](windows-games.md) first. See
  [what runs and what doesn't](windows-games.md#your-own-windows-games).

Hold a game's tile for its menu: its settings, its log and Delete. A Mac game's saves always stay. For a Windows game you
choose, and while it runs its menu has **Stop**. Add a newer version with **Replace Files** and its saves stay.

## Per-game settings

Hold a Mac game in Local Games for its frame-rate cap, resolution, memory swap and the Metal HUD. The cap is in
[the in-game menu](controls.md#the-in-game-menu) too. A Windows game's settings are [in Steam, Heroic or Local
Games](windows-games.md#settings).

A Mac game started from Steam takes these in its Steam launch options:

```
SHACK_FPS=40 SHACK_SCALE=1.5 SHACK_RES=1280x720 MTL_HUD_ENABLED=1
```

That is the frame cap (0 = uncapped), the render scale, the resolution and the Metal HUD (most games that draw with OpenGL
don't show it). Leave out `%command%`: Steam on a Mac runs a launch option before `%command%` as the program.

## Achievements

<p align="center">
  <img src="images/achievement.jpg" width="820" alt="Maniac on an iPad: a Liquid Glass card in the bottom right corner shows the achievement Ground Zero, Steal a bulldozer">
</p>

When Steam says that an achievement unlocked or moved on, MacShack Play shows a card over the game for five seconds, on the TV or
monitor if one has the picture. It follows Steam's own notification settings: switched off there, no card. A game started from a
[desktop pin](desktop.md) shows none.

**Settings > Achievements** (on the desktop: **Settings > Steam**) has the card's corner and its style: Default, Liquid Glass or Dark
Blue. A change counts from the next card, also in a game that runs. Liquid Glass has a **Dimming** slider: clearer to the left,
easier to read to the right. It is solid with iOS's Reduce Transparency on. **Show over touch controls** says whether the card or
the on-screen controls are on top where they meet. The controls work either way.

To see one without unlocking anything, add `MACSHACK_ACHIEVEMENT_TEST=1` to a Windows game's launch options or
`SHACK_ACHIEVEMENT_TEST=1` to a Mac game's. Fifteen seconds after the start come two made-up cards; Steam hears nothing of them.

## More

- [Controls and the in-game menu](controls.md)
- [The desktop](desktop.md): pinned games, Files, windows
- [Windows games](windows-games.md)
- [GOG, Epic and Amazon games](heroic.md)
- [Games on an external drive](external-drives.md)
- [Playing on a TV or monitor](external-display.md)
