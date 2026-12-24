# Heroic Games Launcher (GOG, Epic and Amazon games)

[Back to the README](../README.md)

Heroic's icon in the dock opens Heroic, the open-source game launcher, for your GOG, Epic and Amazon libraries. The first
time it sets Heroic up: it shows who made each piece, then downloads
MacShack's Heroic kit (Heroic, built from `heroic-kit/`) and Node.js, which runs it, and checks both. Heroic opens in
its controller screens (Console Mode); sign in to a store on its Stores page in the desktop view. Games install to
`Games/Heroic` in MacShack's shared folder. Heroic's Zoom setting (Settings > Accessibility) sizes its page; an iPhone
starts at 80%.

Its Windows games run in MacShack Play, so they need [**Set up Windows games**](windows-games.md) first; until then Heroic says
"Windows games are not set up yet". Heroic's pre-launch setup steps for a game (GOG install scripts, registry keys) are
recorded but cannot run yet: Madeira (0.3.4) has no x86_64 `cmd.exe`.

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
