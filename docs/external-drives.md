# Games on an external drive

[Back to the README](../README.md)

Games can stay on a USB drive and run from there, without being copied. That goes for your own games and for a whole Steam library.

## Add a folder

1. Open **Settings > External Drive** (on the desktop: **Settings > Games**) and tap **Add Folder…**.
2. Pick the folder that holds your games. MacShack adds one small file there, `MacShack Library.plist`, to know it again.
3. MacShack Play opens and asks for the same folder. Tap **Open**: iOS wants each app to be given it once.

You can add several folders, also on different drives, but not one inside another. **Remove** in a folder's **…** menu takes it off the
list: its games leave Local Games and the desktop, and stay on the drive. Your saves stay on your device.

## Your own games

A folder in the list is in **Files** on the desktop, under Locations. To play a game from it:

- hold its Windows `.exe` or Mac `.app` in Files and choose **Pin Game to Desktop**, or
- tap **+** in Local Games and pick it there, or
- turn on the folder's **Scan** switch, which lists every game in it and its subfolders.

All of them show up in Local Games, where you find their settings. Good to know:

- Only a game's small entry, its saves (a Windows game's C: drive too) and an Apple silicon Mac game's prepared code are kept on your device.
- MacShack never moves, changes or deletes these games. A game may save beside its own program, as on a computer; that goes to the drive.
- A Mac game from the App Store needs one step on your Mac first: see [Games from the App Store](#games-from-the-app-store).
- **+** still copies a `.zip`, or a game elsewhere on a drive, and says so first.
- If a copy of a game is on your device already, the one on the drive is called “Name (Drive)”. For a Mac game, delete the copy first;
  its saves stay.

## Games from the App Store

macOS stores some files of these games compressed, and iPadOS can't read all of them from a drive. MacShack says so before it starts one
(Palworld). On your Mac, put the game on the drive, then run this in Terminal with the game's own path. It stores those files as ordinary
ones; what is in them stays the same. Palworld needs 2.4 GB more room for it. An update of the game can need it again.

```sh
find "/Volumes/MyDrive/Games/Palworld.app" -type f -flags +compressed -exec sh -c 'cp -p "$1" "$1.unpacked" && mv -f "$1.unpacked" "$1"' _ {} \;
```

## A Steam library

If a folder in the list is a Steam library, or has one right in it, **Use “…” with Steam** shows under it. Turn it on, and Steam has
its games from its next start.

- MacShack says which games Steam gets and which not, and why: files that aren't on the drive, a download that your
  computer's Steam has to finish, a game that is on this device already, or [Windows games](windows-games.md) that aren't set up.
- At first, Steam here only plays these games. To let it change them, turn on **Updates and new games** and start Steam again. It then
  updates them, offers “External drive” when you install a game, and downloads straight to the drive. Uninstalling a game there takes it off the
  drive. Your computer's Steam finds everything as Steam here left it.
- A Windows game's C: drive, with its saves, is new on this device. The one your computer made is not used or changed.
- To start one from the desktop without Big Picture, hold its folder in Files (`steamapps`, then `common`) and choose **Pin Game to Desktop**.
- Plug the drive in before you start Steam. Without it, Steam starts without these games.

## When the drive is unplugged

- Its games have a yellow badge and don't start. Plug it back in and the badge goes. If it stays, use **Choose Again** in the
  folder's **…** menu.
- Keep the drive plugged in while you play or update, and quit Steam before you unplug it. An update that was cut off goes on once the drive is back and
  Steam was started again.
- iPadOS can drop a drive by itself when a big game leaves little memory free. MacShack Play tells you: unplug the drive, plug it in
  again and restart the game. Windows games on a drive are told to use 2 GB for graphics at most, and 1 GB once that has happened to them
  (**Properties > Compatibility > Graphics memory** changes it).
  The second time, the game also gets a swap file of up to 8 GB on the device, which leaves more memory free but can make the game slower
  (**Memory swap** in the same place). If it still happens, lower the game's texture quality.
