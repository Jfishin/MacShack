# How MacShack works

[Back to the README](../README.md)

<p align="center">
  <img src="images/how-it-works.svg" width="900"
       alt="Two apps work together. MacShack is the app you open: its desktop, Steam Big Picture, Heroic Games Launcher (its Mac version) for GOG, Epic and Amazon, preparing and signing games, and the JIT helper. MacShack Play is where every game runs: Apple silicon Mac games on MacShack's macOS shims, Intel Mac games through AArchX on the same shims, and Windows games from Steam, Heroic or your own files on Madeira (Wine, FEX, and DXMT or D3DMetal). Both sit on iOS and share saves, settings and the games, on the device or an external drive.">
</p>

- **Prepare and sign.** iOS runs only code signed for the app. MacShack rewrites a game's executables for iOS and signs
  them on the device with your own developer certificate, then loads them against the untouched game files.
- **Shims.** Mac games call macOS frameworks that iOS lacks. MacShack ships a stand-in for each one, built on the real
  iOS framework: AppKit on UIKit, IOKit's gamepad API on GameController, desktop OpenGL on OpenGL ES, Core Audio and
  more.
- **JIT.** Games that compile code while they run (Unity's Mono, .NET, Intel and Windows games) need executable memory, which
  iOS grants only through a debugger. MacShack's built-in helper (StikJIT) attaches at launch and prepares that memory.
  Unity Mono details: [prep/unity-mono/README.md](../prep/unity-mono/README.md).
- **Intel games.** AArchX translates x86-64 code to ARM inside MacShack Play and routes the game's system calls to the
  same shims. Details: [prep/aarchx/README.md](../prep/aarchx/README.md).
- **Steam.** iOS allows an app no child processes, so Valve's Steam client and its Chromium interface run inside
  MacShack's one process, and the games it starts run in MacShack Play. Details:
  [docs/compat-playbook.md](compat-playbook.md#steam-inside-the-game).
- **Heroic.** MacShack runs the Mac version of Heroic Games Launcher, an Electron app. Its backend runs on Node.js and its store
  tools (heroic-gogdl for GOG, legendary for Epic, nile for Amazon) on Python, both inside MacShack's one process, and
  its pages show in a web view. The games it starts run in MacShack Play, like Steam's. Heroic and its tools come in a
  kit your device downloads when you set Heroic up; how it is built is in [heroic-kit/](../heroic-kit/README.md).
- **MacShack Play.** Every game runs in a second app that takes the foreground with Game Mode (more memory, CPU and GPU
  priority), a fresh process each time, while Steam keeps running in MacShack behind it, so one game can follow another
  without restarting MacShack. Windows games get there through Steam Play, Heroic or Local Games; Steam's talk to that
  same Steam through NotProton's Steam bridge. The Windows parts are downloaded by your device when you set them up (see
  [Windows games](windows-games.md)); the parts MacShack builds itself are in [windows-kit/](../windows-kit/).
- **External drives.** iOS gives each app its own access to a folder, so both apps ask for it once. Steam doesn't get a
  drive's library itself: MacShack makes it one on the device whose game folders lead to the drive, and a guard on Steam's
  file calls keeps it from changing games you haven't let it change. See [external drives](external-drives.md).
