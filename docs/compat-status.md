# Compatibility status

MacShack is built for **macOS games**. This page is what has been tried on the test devices (iPhone 17 Pro Max with
iOS 27 and A19 Pro; iPad Pro M5), as of **2026-12-25**. "Native" = an arm64 macOS build, prepared and signed on the
device. "Intel" = an x86_64 build, translated by AArchX. How to bring up a game: [compat-playbook.md](compat-playbook.md).
The lists below come from the test devices' recently played games on 12-11, plus what was first played since; the tables
further down are older, per-game notes.

## Games that play

**Apple silicon (native)**

Brotato · Coromon · Crimson Desert · Cyberpunk 2077 · Dave the Diver · Dome Keeper · Factorio · Hades II · Lies of P ·
Mina the Hollower · Nine Sols · Skate Story · Stray · TetherGeist

Crimson Desert and Stray are not yet retested from Big Picture (Valve's Steam).

**Apple silicon, needs JIT**

Big Hops Together · Cast n Chill · Cosmic Call · Cult of the Lamb · Death Must Die · DREDGE · Dungeon Munchies 2 ·
Feed the Deep · Fountains · Haste · Hollow Knight · Hollow Knight: Silksong · Last Moon · OKKO The Exiled ·
Parking Garage Rally Circuit · Rubinite · Slots & Daggers · SNO · Soulstone Survivors · Super Money Ring (demo) ·
Terraria · Truckful · TUNIC · Valheim · Vampire Crawlers · Voxatron

**Intel (AArchX, needs JIT)**

Akane · BioShock Remastered · Blasphemous · BotVice · Celeste · Cuphead · Cyber Shadow · Gravity Circuit · Hades ·
Pepper Grinder · Shovel Knight · Titan Souls

**Windows (MacShack Play)**

Advent NEON · Alex Kidd in Miracle World DX · ANIMAL WELL · Busy 4D · Cavern of Dreams · Corn Kids 64 · Death's Door · Decline's Drops · Furi ·
Go Mecha Ball · Goobies 2 · Have a Nice Death · HoloCure · Hyperballin Alpha ·
Kami Quest · Lunistice · Megabonk · Midnight Fight Express · Nano Apostle ·
Neon White · Ninja Gaiden: Ragebound · Penny's Big Breakaway · Pizzapocalypse 2 · Queen's Domain · Ravenswatch ·
Remnant: From the Ashes · SHINOBI: Art of Vengeance · Spark 2 · Thymesia · Toree 3D · Victory Heat Rally ·
Voidigo · Volvy's Adventure Reslimed · Waltz and Jam (demo) · Yellow Taxi Goes Vroom

## Games that need help

They start but are not right yet; the notes further down say what was seen.

- Intel (AArchX): Aragami · CrossCode · Muck · Subnautica
- Windows: Faeland · FUMES · Hi-Fi Rush · Outer Wilds

**Apps**

Steam: Valve's macOS client (Apple silicon, Chromium/CEF), in Big Picture

## Windows games (MacShack Play)

Windows games run on [Madeira](https://github.com/willfaust/Madeira) by Will Faust, inside MacShack Play. How well a
Windows game runs mostly depends on Madeira itself. MacShack's Windows support is experimental: a game can run worse
here than in Madeira's own app.

On Madeira 0.2.0 (11-06): Victory Heat Rally plays through Steam (NotProton's steam.exe and lsteamclient), about 51 fps.
Of the games brought up on 0.1.3, Advent NEON, Pizzapocalypse 2 and Remnant: From the Ashes play again (12-11); Team
Dehdehbon needs retesting.

On the D3DMetal engine ("MacShack Play (D3DMetal)" in the game's Compatibility, Apple's Game Porting Toolkit 4.0
beta 4; 12-11, iPad Pro M5): Penny's Big Breakaway plays; ANIMAL WELL plays (it imports `xpsprint.dll`, which
Madeira 0.2.0 leaves out: the D3DMetal engine carries Wine's). A Direct3D 12 clear-and-present test holds 60 fps.
Midnight Fight Express (GOG, from Heroic; 12-13) plays on D3DMetal and freezes on the default DXMT engine.

From Heroic (12-13, iPad Pro M5): Alex Kidd in Miracle World DX (Epic, Windows) reaches its main menu, started with
Epic's sign-in code as the Epic launcher gives it; Brotato (Epic, Mac) plays (below). Snakebird Complete (Epic, Mac,
Unity) asks once for Epic's permission page: Epic's own library opens it in Safari, the game keeps running behind it, and
after Allow it carries on, so a game's web page needs no browser inside MacShack. Teenage Mutant Ninja Turtles:
Shredder's Revenge (Epic, Windows) quits after about 16 s with no frame; Heroic's known fixes say it needs winetricks
packages (d3dcompiler_47, vcrun2017, dotnet46), which MacShack has no way to install yet. KILL KNIGHT (Epic, Windows) downloads
(its download needs more memory than most: MacShack allows up to 1 GiB on Heroic's retry) and boots to its splash
screen, then shows only flat colour on both engines.

Amazon, from Heroic (12-13, iPad Pro M5): sign-in works and the library shows; installs show Heroic's
progress. Afterimage (Amazon, Windows 64-bit) installs and plays. Twinkle Star Sprites (Amazon, Windows 32-bit) installs,
then MacShack Play stopped about 16 s in on Madeira 0.2.0; not retried on 0.3.4, which runs 32-bit games (table below).
Amazon's variables (12-13): the ones nile sets (FUEL_DIR, AMAZON_GAMES_SDK_PATH, the three AMAZON_GAMES_FUEL_*) are set in the game prefix's registry (not yet tried on a device or with a game that uses Amazon's game SDK): MacShack Play writes them to HKCU\Environment, the two folders as Windows paths under `C:\macshack\amazon`; they are removed when the game ends or is stopped, and after a killed run usually stay until that game's next start. Afterimage does not use the SDK.

Megabonk (11-29, iPad Pro M5): plays with a controller, the on-screen one, or a hardware keyboard and mouse; mouse look
needs the iPad on Full Screen Apps.

On Madeira 0.3.4 (12-24, iPad Pro M5), started and left at the title screen or menu, not played: Megabonk (120 fps), Penny's
Big Breakaway (120), Spark 2, Waltz and Jam demo, Volvy's Adventure, ANIMAL WELL and Decline's Drops (60 where measured),
Go Mecha Ball (its 40 fps limit), Queen's Domain demo; SHINOBI reached its loading animation in 4 minutes. MINDWAVE demo
drew on its second start; the first lost its fixed address (0x140000000) to something else in the process. Marvel Cosmic
Invasion ends at once: it is a .NET Framework game and the engine has no Wine Mono. 32-bit games run too:
Have a Nice Death (Unity) and Voidigo (GameMaker) play, logged on to Steam. Both had failed at `SteamAPI_Init`, as Valve's
32-bit `steamclient.dll` lacked `tier0_s.dll` and `vstdlib_s.dll`: they get the kit's own (`windows-kit/lsteamclient`).

Hyperballin Alpha rc0305 (itch.io, Unreal Engine 5.8, from Local Games; 12-25, iPad Pro M5, D3DMetal engine): plays. It was
the first game here with Unreal 5.8's memory allocator, which begins with a 48 GB block of addresses. Without that block the
screen stayed black; with it, but with 8 GB of addresses kept for a web browser, the game crashed after 86 s (both in
[compat-playbook.md](compat-playbook.md)). It draws with Direct3D 11.

MOTORSLICE Demo (Steam, Unreal Engine 5.7; 12-25, iPad Pro M5, D3DMetal engine): plays. It closed 27 and 6 s after its
first picture until MacShack Play made D3DMetal's command lists smaller ([compat-playbook.md](compat-playbook.md)):
after half a minute it has 333 of them, which would be 83 GB of addresses, and iOS had 25 GB left.

Mr Records Demo (Steam, Unity IL2CPP; 12-25, iPad Pro M5): plays, about 60 fps.

The menus of IL2CPP Unity games (Megabonk, Go Mecha Ball, SHINOBI) ran down on their own after a key press until 11-29.
Native code the game's threads call into (Wine's unix side, Metal, Steam) can leave the CPU flushing denormals to zero,
and FEX never cleared it: the game's MXCSR read 0x1f80 (no flushing) while `Mathf.Epsilon * 8` came out 0, so Unity's
`Mathf.Approximately(0, 0)` was false and the menu read "no input" as Down. Play now patches FEX's `xtajit64.dll` to clear
the flush whenever native code returns to x86 code (`patchDenormalFlush`, `MadeiraEngine.m`; test program
`prep/probes/fzprobe.c`). Go Mecha Ball's menus take W and S but not the arrow keys, which reach every Windows input
path as they do on a PC: likely the game's own key map.

SHINOBI: Art of Vengeance (11-28, iPad Pro M5, Unity 2021.3 IL2CPP): plays with launch options
`FEX_TSOENABLED=0 FEX_MULTIBLOCK=1 -force-gfx-direct`. Loading is slow: about 3 minutes to the audio engine and more to
the main menu, nearly all of it first-time translation of the game's code (the engine keeps no translations between
runs). With FEX's strict ordering on (the default) it only crawled; with it off and Unity's render thread on, the render
thread read the main thread's command queue half-written ("Gfx command not handled", then an access violation in
UnityPlayer.dll); `-force-gfx-direct` renders on the main thread instead. Its keyboard menu drift should be fixed by the
denormal patch above (not retested).

Waltz and Jam demo (12-04, iPad Pro M5, Unity 6000.0 IL2CPP): plays with a 3-byte patch to its `GameAssembly.dll`
(`MMDebug.get_DebugLogsEnabled` returns false: `xor eax,eax; ret` at RVA 0x26a1380, put in through Play's
`Documents/copy-in`; the original is kept as `GameAssembly.dll.orig`, and a Steam verify or update undoes it). Without
it gameplay is black with audio and no pause menu: `GameManager.CoStartGame` → `CheckPoint.Respawn` → Feel's
`MMDebug.DebugLogTime` does `new StackTrace().GetFrame(1)...` and throws, which ends the start-of-game coroutine
(found with `WINEDEBUG=+seh,+unwind`, which Play now keeps over the engine's own, and Il2CppDumper). The cause is in the
engine, shelved: `RtlCaptureStackBackTrace` from x64 code never reaches x64 frames. It unwinds into FEX's generated code
in Madeira's iOS JIT pool with ARM64 rules (the pool likely counts as ARM64EC code as a whole) and repeats one frame
128 times. Any game that reads its own stack is affected (Unity's log stack traces are missing too). Fixing it means
the engine's EC-code check or its stack walk: a patch like `patchDenormalFlush`, a rebuilt piece, or a report upstream.

Not running on the iPad Pro M5 (Madeira 0.2.0), from the engine's log of each run:

| Game | Build | Seen | Lead |
|---|---|---|---|
| Twinkle Star Sprites (Amazon, from Heroic) | 32-bit Windows | Stops about 16 s in (12-13) | Retest: this was Madeira 0.2.0, and 0.3.4 runs 32-bit games. Installs, then Play's engine cannot set up 32-bit Windows (WoW64) on iOS. Madeira's log (12-13): `[va-scan] FAILED window=0x10000..0x80000000 … errno=12`, `[alloc-fail] … STAGE=fixed-map at 0x10000`, then `Assertion failed: (!status), function build_wow64_parameters, file env_ios.c, line 1976`: memory below 2 GB can't be mapped. Likely true of any 32-bit Windows game; Voidigo (above) may be the same, or the missing 32-bit set |
| Outer Wilds | Unity 2019.4 Mono, 64-bit | Main menu at 60 fps, three starts in a row (11-14); its 3D backdrop is black; not played further | Two fixes in Play (`MadeiraEngine.m`). The crash 42 s in: Unity matches the window's monitor against DXGI's outputs to list resolutions, DXMT's default is a private monitor handle, so the game got no modes, took 0 x 0 as its default resolution, applied it, and its bloom asked for a 0 x 0 render texture; Play now turns on `DXMT_WSI_MONITOR_IDENTITY` and `DXMT_WSI_MODE_TABLE` for every game (Megabonk's "?" resolution list is likely the same). The black starts: `steam_api64.dll` links at 0x180000000 and the engine puts it just below, where DXMT's Metal buffers had filled the space by then (`[va-scan] FAILED`, STATUS_NO_MEMORY, `[holes<64G] free=1 MB`); Play now holds 128 MB there from launch and gives pieces to the engine as it maps them. Open: everything but the UI draws black (the logos, the menu's backdrop), with no error from Unity or DXMT and 31 render passes a frame. Not it: compute shaders (`-force-feature-level-10-1`), GPU skinning, `DXMT_CLEAR_DISCARD_STORE`, `DXMT_QUERY_SETTLE_EMPTY`; min/max are already NaN-safe in 0.2.0. Next: a frame capture (`MTL_CAPTURE_ENABLED=1 DXMT_CAPTURE_EXECUTABLE=OuterWilds.exe DXMT_CAPTURE_FRAME=<n>`) read in Xcode |
| Faeland | Unity Mono, 64-bit | 172 frames (the logo), then ends with an access violation (11-14) | A thread in UnityPlayer.dll reads an unmapped address with a 1920-wide buffer in its registers, right after the logo: looks like the intro video. Not confirmed |

## Details

Dates are when a state was last observed; a later commit may have changed it, so retest before trusting a row. Rows
dated before 2026-10-07 were tested with a Steam stand-in MacShack no longer has: results that depend on Steam may
differ now, so retest those from Big Picture.

### Native arm64

| Game | Engine | State | Notes |
|---|---|---|---|
| Big Hops Together | Unity 6, Mono | Playable (9-26), 60 fps cap, touch, audio | Black boot until the phone is rotated |
| Lies of P | Unreal 4.27 | Playable with gamepad and sound (9-25) | Throttles thermally after about 5 min; texture pool is 70% of reported VRAM |
| Hollow Knight: Silksong | Unity, Mono | Plays (10-08); touch, audio, gamepad | |
| Slots & Daggers | Unity, stock Mono | Playable (9-27), about 42 fps | On the game's own Mono via ShackTrapJIT |
| Okko The Exiled | Unity 6000.0, stock Mono, FMOD Studio | Plays with audio and controller (10-02) | FMOD with 2 x 256 DSP buffers was silent until HAL units got the Mac's 512-frame IO buffer and the session rate as `nsrt`. Quitting faults after the game ends (IOKit shim notification into UnityPlayer) |
| Death Must Die | Unity 2021.3, stock Mono | Playable (9-27), about 55 fps | Needed a `Gestalt` (Carbon) shim |
| Rubinite | Unity | Works (9-27) | |
| Valheim | Unity, Mono | Plays (10-08) | PlayFab rejected the old stand-in's tickets; from Big Picture it has Valve's Steam |
| Dave the Diver | Unity 6, IL2CPP | Plays (10-08) | |
| Stray | Unreal 4.27 | Plays (10-08), about 60 fps with audio | Needs project-folder detection and case-insensitive dlopen |
| Mina the Hollower | SDL2 | Played (9-26) | Falls back to local saves without Steam |
| Factorio 2.0 | SDL2, Metal | Plays (10-08), 60 fps with audio | |
| Cosmic Call | Godot 3.5, GLES3 via `ShackGL`, GodotSteam | Playable (9-26) | Needs two data files: an `override.cfg` beside the executable with `[rendering]` `quality/reflections/high_quality_ggx=false`, `texture_array_reflections=false`, `irradiance_max_size=64` (the desktop radiance filter locked up the GPU), and the game's own `savefile.ini` and `config.ini` (from `Contents/Resources/UI/main/`) copied into its Godot user-data folder |
| Brotato (Epic, from Heroic) | Godot 3.7, GLES via `ShackGL` | Plays (12-13) | Godot 3 draws only with OpenGL: MacShack turns it on for a game whose `.pck` says Godot 3 (`ShackDrawsWithOpenGL`); before that it quit at once with `pixelFormat == nullptr` |
| Parking Garage Rally Circuit | Godot 4.5, Metal | Playable at 60 fps after a first-run shader compile (9-26) | Needs `--rendering-method` `forward_plus` in `.args` (upstream godot#123060) |
| Dome Keeper | Godot 4.3 Compatibility (OpenGL), GodotSteam | Plays (12-25, iPad Pro M5) | Draws with MacShack's OpenGL (ShackGL) on iOS's OpenGL ES 3, into an OpenGL layer and not a Metal one, so the Metal HUD doesn't show; its log has the frame rate (`GL … fps`). It never loaded: `CGDisplayCreateImageForRect` was missing, now in the shim. Then it quit with `Could not initialize native OpenGL.`: Godot 4 opens `OpenGL.framework` through `NSBundle`, and iOS has no such folder. MacShack now answers that lookup, its CGL functions included, while its OpenGL is on (`ShackHooks.m`), and turns OpenGL on for this game (`AutoConfig.known`), as this build has no ANGLE in it. metalgldrv, OpenGL on Metal, is there with `--shack-env=SHACK_GL=metalgldrv` in its launch options (untried on a device). Its Sentry plugin needed three more curl stubs |
| Coromon | Solar2D / CoronaCards, native GL | Plays (10-08) | Touch input is rough |
| Crimson Desert | Pearl Abyss BlackSpace, Metal 4, Swift/AppKit | Plays its own save at 960x540 with MetalFX (9-30) | AutoConfig supplies its arguments (`SHACK_MAC_CODESIGN`, a virtual display). Applying settings can hit a GPU InvalidInput error. The touch controller is not seen by it: use a Bluetooth controller |
| Cyberpunk 2077 (Epic Mac build 2.3.1) | REDengine 4, Metal, MetalFX | Plays its built-in benchmark with an Xbox pad (10-07), ~30 fps GPU-bound, ~5 GB free | Copy the game's whole Mac folder into Staging (the 10 non-English voice packs can stay behind) and Prepare. Prepare quarters its ~139 GB of pool reservations (the phone has ~55 GB of address space); libcurl is stubbed (offline: news, rewards); Epic sign-in fails and the game carries on. Steam/GOG builds untested |
| Hades II | The Forge, SDL2 | Plays (10-08) | An earlier build was stopped for memory after about 20 s (BC7 textures, heaps) |
| Skate Story | Unity 6000.0, Metal | Plays from Big Picture on the iPhone 17 Pro Max (12-08), just under 60 fps at its lowest settings, GPU-bound (15-17 ms a frame at 956x440) | Unity's `Shader Hidden/fGPUDecalWriteShader ... not supported on this GPU` is the game's own: Decalery's GPU decal shader needs geometry shaders, which Metal has on no device (the same on a Mac). The main menu's black flicker (12-08 frame capture, replayed on the iPad): the scene has the red sphere and the logo, then Unity's post-processing `Hidden/PostProcessing/ScreenSpaceReflections` pass 4 (its composite, a full-screen draw in `CommandBuffer.BeforeImageEffectsOpaque`) writes the sphere's inside black. Fix: turn off Screenspace Reflections in the game's graphics settings (or `"screenspaceReflections":0` in its `SkateStoryMachineSettings.json`, put in through Play's `Documents/copy-in-home`, 12-08). Why SSR goes black on this GPU is not known. Controller (12-09): buttons and the stick stuck held with the virtual HID pad and Rewired's GameController plugin both reading the pad, although every release reached Rewired; MacShack now turns the virtual pad off for a game whose Rewired_MacOS plugin uses GameController. Holds 40 fps on the iPhone with the lowest texture filtering and texture resolution; higher filtering put gameplay at 23-30 ms of GPU a frame (30 fps), and the game sometimes went back to those settings on its own (12-09) |
| Sly Cooper (Mac port) | raylib / GLFW | Dropped | Needs a JIT its own libs use; 37 ticks/s without it |

### Intel x86_64 (AArchX)

| Game | Engine | State | Notes |
|---|---|---|---|
| Cyber Shadow | Chowdren, OpenGL | Title screen at 60 fps | First game up on the phone |
| Hades | The Forge, Metal | Locked 60 fps (9-27) | Needed inlined SSE integer ops; judders under "thermal serious" |
| Celeste | MonoKickstart, FNA3D GL | Plays from Big Picture on Valve's Steam API (10-07), ~56 fps; audio fixed (9-27) | A 256 MB pool filled in minutes; MonoKickstart games now get 1 GB. Real fix (shared block prologues or a pool flush) not done |
| Akane | Unity 2018.2, Mono | Plays (10-08), 60 fps | `-force-metal`. Its intro quit was Valve's `RestartAppIfNecessary`, fixed by writing `steam_appid.txt` |
| Subnautica | Unity 2019.4, GL only | Plays (9-28) | BC/DXT re-encoded to ASTC; underwater is black (suspect non-sRGB drawable or RGBA32F targets); needs a GPU trace |
| Aragami | Unity 2017.2, GL only | Plays (10-08) | CGL layer, GLSL 410 to ES |
| Cuphead | Unity 2017.4 | Plays with a controller (9-28) | Rewired needs the 2016 Xbox identity. Open: inputs sometimes stick until re-pressed (queue overflow suspected). No DLC |
| Blasphemous | Unity 2017.4, non-PIE | Plays (10-08), 60 fps | A black screen after the title was seen without a Steam API |
| BioShock Remastered (Feral) | Feral engine, Metal, Intel/AArchX | Plays with a controller (10-08); menu video is slow | Earlier runs used a Steam stub no longer in MacShack. Registry (`Preferences Data`): `UseMetal=1`, `MetalUseGLToSwap=0` under IndirectX's Direct3D Config (the default Metal-to-GL swap was black), `FullScreen=0` under the game's Setup. Fixes: HFS paths, options window, JIT fusion, ImageIO, FMOD CD probe, subviews, OpenAL thunks, posted events, window geometry. Launcher notes: [compat-playbook.md](compat-playbook.md), Feral section |
| Shovel Knight | custom engine, GL | Plays (10-08) | An earlier build hit a malloc heap-corruption trap |
| Gravity Circuit | LÖVE / LuaJIT | Alignment fault (SIGBUS) after 15 log lines on the Mac (9-27) | Not tried on the phone |
| Enter the Gungeon | Unity, GNU libstdc++ | Not run since the libstdc++ guest existed | |
| Titan Souls (GOG) | custom engine, SDL 2.0.3, OpenGL (ShackGL) | Plays with a controller at 2868×1320 (11-06) | Stage the GOG folder as it is (the game is inside the GOG launcher's wrapper). Its first start saves the screen it sees (956×440, pixel scale 1: tiny text) in `data/config.txt`; in Options, set RESOLUTION to another size and apply it (A), then to the top one: the menu counts its first entry as applied while the saved size is not in its list. MacShack's Resolution at Full Retina makes the top size 2868×1320 |

### i386 (32-bit): experimental

AArchX's m32 runs i386-only Mac games ([prep/aarchx/README.md](../prep/aarchx/README.md)). Batman: Arkham Asylum
(Feral) plays on an iPhone 17 Pro Max in MacShack Play (10-15): menu, cutscenes and gameplay with a pad, about 45 fps,
falling to the high 30s as the phone heats up; the render thread's CPU is the limit. Its GL runs on
[metalgldrv](https://github.com/bomberfish/metalgldrv) (`vendor/metalgldrv` with MacShack's patch, built into both apps:
[prep/metalgldrv/README.md](../prep/metalgldrv/README.md)), and `host/AutoConfig.swift` gives the game the settings it
needs. Without the driver the game runs on ShackGL's ES layer, which reaches the menu.

## Mac games tried from Big Picture on the iPad Pro M5

From each game's log, 2026-11-10 to 11-14: what was seen, what was fixed, and for the ones still not running, where to
start.

| Game | Build | Seen | Lead |
|---|---|---|---|
| Dungeon Munchies 2 | native, .NET 10 single-file (CoreCLR in the executable), MonoGame on SDL2 and OpenGL | Plays (11-14): title at about 50 fps, a game starts. Not played far | The first .NET game: CoreCLR runs on the JIT pool (`ShackTrapJIT.c`, notes in `prep/unity-mono/trapjit/README.md`), prepared as a JIT game with a 1 GB pool. Also needed: `open$NOCANCEL` (.NET's file open) in the case fallback (`Skybox.png` for `skybox.png`), macOS-only Security calls and `__clear_cache`, a game's `dlsym` of `dlopen` answered with MacShack's, duplicate `LC_RPATH`s dropped in prep (its libSDL2), `SHACK_OPENGL=1` (`AutoConfig.known`) |
| Parking Garage Rally Circuit | native, Godot 4.5 | Plays from Big Picture (11-14) | Steam's launch entry passes `--rendering-driver opengl3`; a Steam launch now gets the known fix (`AutoConfig.known`) over Steam's arguments |
| Moonstone Island | native, NW.js 0.86 (Chromium 123) | Not prepared: "macOS-only framework has no shim mapping: SecurityInterface" (11-14) | An NW.js game: no NW.js game runs yet (CrossCode below). SecurityInterface is only the first thing missing |
| Muck | Intel, Unity 2019.4.19 | Shelved (11-14). Started on Metal and drew with wrong graphics, the same on the Mac under AArchX, and ended after 25 s on `cabs`; after the `cabs` fix it did not open on the iPad (not looked at) | Two AArchX fixes: `dlsym(RTLD_DEFAULT)` found only the first name asked of a framework loaded on demand (Unity got NULL for `MTLCreateSystemDefaultDevice`: `check_dlsym_ondemand.c`), and `cabs` was an unbridged stub (`check_cabs.c`). Open: the graphics. The log fills with Unity's "Drawing with MeshTopology.Points ... does not have PSIZE output"; `-force-glcore` in Steam's launch options is the cheap thing to compare |
| Gravity Circuit | Intel, LÖVE | Works (11-14), on metalgldrv. Before: on ShackGL's ES 3 its shaders did not compile; on metalgldrv it crashed calling a NULL `glDebugMessageCallback` | Runs on metalgldrv by default (`AutoConfig.known`). Two fixes: SDL's own NSOpenGLContext subclass is backed by a driver context (`ShackGLDrv.m`), and an Intel game on the driver is shown OpenGL 4.1 without newer extensions, all AArchX can call (`ShackTranslatedArgs`). |
| CrossCode | Intel, NW.js | One thread at 96%, no frame (11-10) | Same state as other NW.js games: see `nwjs.log` |

## Open across games

Unity black boot until rotation; Steam Input outside the Steam client; audio interruption restart after a call or
Siri; native-resolution selection needs the game's own menu; touch mapping for mouse-first games; sticky inputs in
Rewired games (Cuphead).
