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
and tap **Add Folder…**.

1. Pick the folder that holds your games. MacShack adds one small file there, `MacShack Library.plist`, to know it again.
2. MacShack Play opens and asks for the same folder. Tap **Open**: iOS wants each app to be given it once.

You can add several folders, also on different drives. Each is then in **Files** on the desktop, under Locations. Hold a Windows `.exe` or a Mac `.app` there and choose
**Pin Game to Desktop**, or tap **+** in Local Games and pick a game in one of them: it is not copied either, and stays listed
until you remove it. Pinned games are in Local Games too, where you find their settings. To have all of a folder's
games listed there, also those in subfolders, turn on its **Scan** switch. Games in a Steam library on the drive are left
out: they need Steam, [see below](#a-steam-library-on-the-drive).

- **+** still copies a `.zip`, and a game elsewhere on a drive. MacShack says so first. If a copy of a game is there already, the
  one on the drive is called “Name (Drive)”. A Mac game can't be there twice: delete the copy first, its saves stay.
- On your device are only a game's small entry, its saves (a Windows game's C: drive too) and, for an Apple silicon
  Mac game, its prepared code: about the size of the game's program files, without its data.
- MacShack never moves, changes or deletes the games. Taking a pin off or turning the scan off keeps your saves. A game
  itself may save beside its program, as on a computer; that goes to the drive.
- While the drive is unplugged, its games have a yellow badge and don't start. Plug it back in and the badge goes. If it
  stays, choose the folder again in Settings (its **…** menu, **Choose Again**). Keep the drive plugged in while you play.
  Games in your other folders go on working.
- A folder can't be added twice, nor one that is inside another in the list or around it, so that no game is there twice.
- **Remove** in the **…** menu takes the folder off the list, its games out of Local Games and their pins off the desktop. The
  games stay on the drive with MacShack's small file, and saves stay on your device. Add the folder again to go on.

### A Steam library on the drive

If a folder in the list is a Steam library, or has one right in it, Settings > External Drive shows **Use “…” with Steam** under it.
Turn it on, and Steam in MacShack has its games from its next start and plays them from the drive.

- When you turn it on, MacShack says which games Steam gets and which not, with the reason: files that aren't on the drive, an update or
  download that your computer's Steam has to finish first, a game that is on this device already, or
  [Windows games](windows-games.md) that aren't set up. Nothing is downloaded for them.
- At first Steam here only plays these games. To let it change them, turn on **Updates and new games** under that switch and start Steam
  again: it then shows Update for the games that need one, and offers “External drive” when you install a new game. Downloads go
  straight to the drive. Uninstalling there takes the game off the drive. Your computer's Steam finds everything as Steam here left it.
- Keep the drive plugged in and MacShack open during an update. If it is cut off, Steam goes on with it once the drive is back and
  Steam was started again.
- A Windows game's C: drive with its saves is new on this device. The one your computer made on the drive is not used or changed.
- Plug the drive in before you start Steam. Without it, Steam starts without these games, and they are back at its next start with it.
  If it drops out while Steam runs, plug it back in and start the game again. iPadOS can do that by itself when a big game
  leaves little memory free, so Windows games on a drive are told to use 2 GB for graphics at most (Properties >
  Compatibility > Graphics memory changes it for a game). If a game still drops the drive, lower its texture quality.

## A TV or monitor

With iOS or iPadOS 27 or later, a game fills a TV or monitor connected by cable or AirPlay, in that screen's own shape. Connect it
first, then start the game. The island menu stays on the device, and the device becomes what you play with. Its bar at the top picks:

- **Controller**: the on-screen pad. Its **STEAM** button is Steam's own.
- **Mouse & Keyboard**: a trackpad above a whole keyboard. Slide to move the pointer, tap to click, tap and hold to drag, two fingers
  to scroll, a two-finger tap for a right click; the two buttons can be held. So can keys, several at once; Shift, Ctrl, Alt and ⌘
  stay for the next key.
- A real mouse or trackpad works that screen alone, with no edges; to use its pointer on the device, open the MacShack menu.
- **Pointer**: its shape, size, color, or a picture of your own; also in MacShack's Settings.

A hardware keyboard works in both.

What you pick stays for Steam's menu and the next game. An iPhone can be held upright meanwhile, and ticks as you press the
on-screen controller.

To move or resize the on-screen controller's buttons, open **Edit Controller Layout…** in MacShack's Settings (Games, on the desktop) or
under the pointer button in that bar. Drag a control, or tap it and use the slider. Changes are kept at once, in a layout of your own;
its menu saves more of them, renames and deletes them, and goes back to MacShack's. On an iPhone the upright layout is separate.

A layout has either controller buttons or keyboard keys. Pick **Keyboard Default** there for W A S D, a mouse pad, both clicks and a few
keys, and use **Keys** to add any key of the keyboard, arrow keys, or to remove the chosen one. Tap W A S D or the arrow keys
and **Use as Joystick** turns them into a stick that presses the same keys.

To switch layouts in a game, hold the Dynamic Island (or the middle of a side edge) and tap one: the game keeps it, with or without a
TV or monitor. **Edit Controls** there opens the editor over the running game: pause it first,
and drag the editor's bar out of the way. In a Windows game that menu has only these. Every other game uses the one picked in Settings.

More on that screen:

- A game's start screen shows there too; the device has the controls from the start.
- Connected in the middle of a game, the screen shows it in the shape it started with. Start the game again to fill it.
- Disconnected, the game goes on, on the device.
- A **Resolution** you chose for a game stays, unless it is one of your device's own shape. Without one, games draw
  at most 1440 lines. Too slow? Choose a smaller one.
- Big Picture and Heroic fill it too, and hand it to the game they start.
- MacShack's desktop fills it as well, with the same controls on the device. A two-finger tap is a long press, for menus. Questions,
  Files and Photos open on the device. **Use Desktop Here** in the bar brings it back for now; **Show the desktop there** in
  Settings > Desktop & Dock turns it off, and the screen then shows what the device does.
- A trackpad or mouse connected to the device moves the pointer there too. Heroic takes clicks, scrolling and typing; for a
  sign-in that won't, tap **Use Heroic Here**, then **Show on Connected Screen**.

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
