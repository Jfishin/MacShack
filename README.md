# MacShack

**Play the Mac and Windows games you own on an iPhone or iPad. No jailbreak.**

<p align="center">
  <img src="docs/images/hero.jpg" width="820"
       alt="Cyberpunk 2077 running full screen on an iPhone 17 Pro Max, with MacShack's on-screen controller">
</p>

MacShack runs Mac games for Apple silicon natively, and translates Intel Mac games and Windows games as they run. Valve's own
Steam client is built in, with your library, cloud saves and controllers. MacShack contains no games and no Valve
software: you bring your games, and your device downloads Steam from Valve.

## What it does

| Feature | What you get |
|---|---|
| **Mac games** | Apple silicon and Intel games, from Steam or your own files. [Using MacShack](docs/using-macshack.md) |
| **Windows games** | Install from Steam and press Play, as on a Steam Deck. Optional, and early. [Set them up](docs/windows-games.md) |
| **GOG, Epic and Amazon** | Through Heroic Games Launcher. Optional. [Set it up](docs/heroic.md) |
| **Your own games** | Add a `.app`, `.exe`, `.zip` or folder, from itch.io for example. [Local Games](docs/using-macshack.md#local-games) |
| **External drives** | Play games, or a whole Steam library, straight from a USB drive. [How](docs/external-drives.md) |
| **TV or monitor** | Games fill it over a cable or AirPlay, and your device becomes the controller. Needs iOS 27. [How](docs/external-display.md) |
| **Controls** | Any controller, keyboard or mouse, or on-screen controls you can rearrange. [Controls](docs/controls.md) |
| **Desktop** | Pin games and start them with a double tap, without Big Picture. [The desktop](docs/desktop.md) |

Does your game run? [See every game tried so far](docs/compat-status.md).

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

MacShack is source only for now: you build it on a Mac and install it with your own Apple developer account. A free one
works, with limits. You need:

- a Mac with Xcode 27 or newer
- an iPhone or iPad on iOS 26 or later, with Developer Mode on
- LocalDevVPN on the device, for Intel games, Windows games and Mac games made with Unity's Mono

Follow the [build and install guide](docs/building.md). MacShack walks you through the rest on its
[first run](docs/using-macshack.md#first-run).

## More

- [How it works](docs/how-it-works.md)
- [Contributing](CONTRIBUTING.md): the checks and the rules for changes
- [Debugging a game](docs/compat-playbook.md) that doesn't run yet

## Credits

MacShack stands on [AArchX](https://github.com/mont127/AArchX) (Intel games),
[Madeira](https://github.com/willfaust/Madeira) by Will Faust with Wine, FEX-Emu and DXMT (Windows games),
[NotProton](https://github.com/NotProtonNot/NotProton) and Valve's [Proton](https://github.com/ValveSoftware/Proton)
(Steam Play), [Heroic Games Launcher](https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher) with gogdl, legendary and nile,
[StikJIT](https://github.com/StikDebug/StikJIT), [StikDebug](https://github.com/StikDebug/StikDebug),
[idevice](https://github.com/jkcoxson/idevice) and [idevice_pair](https://github.com/jkcoxson/idevice_pair) (JIT),
[metalgldrv](https://github.com/bomberfish/metalgldrv) by bomberfish (OpenGL),
[ZSign](https://github.com/zhlynn/zsign) and OpenSSL (signing), CPython, Node.js, fishhook, Unity's Mono, and Apple's
[Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/).

[Every component, where it is used and its license](docs/credits.md)

## License

[MIT](LICENSE), except `windows-kit/` (GPL-3.0-or-later) and `heroic-kit/` (GPL-3.0). Third-party components keep their
[own licenses](docs/credits.md).
