# Compatibility notes

[Back to the compatibility lists](compat-status.md)

Per-game notes from the test devices, an iPhone 17 Pro Max and an iPad Pro M5: what was seen, what was fixed and where to
start for what is open. Dates are month-day, 2026. How to bring up a game: [compat-playbook.md](compat-playbook.md).

## Windows games (MacShack Play)

Windows games run on [Madeira](https://github.com/willfaust/Madeira) by Will Faust, inside MacShack Play. What runs,
and how well, depends on Madeira, and fixes for games belong there:
[If a game doesn't run](windows-games.md#if-a-game-doesnt-run). A game can still run worse here than in Madeira's own app.

On Madeira 0.2.0 (11-06): Victory Heat Rally plays through Steam (NotProton's steam.exe and lsteamclient), about 51 fps.
Team Dehdehbon (brought up on 0.1.3) needs retesting.

On the D3DMetal engine ("MacShack Play (D3DMetal)" in the game's Compatibility, Apple's Game Porting Toolkit 4.0
beta 4; 12-11, iPad Pro M5): Penny's Big Breakaway plays; ANIMAL WELL plays (it imports `xpsprint.dll`, which
Madeira 0.2.0 leaves out: the D3DMetal engine carries Wine's). A Direct3D 12 clear-and-present test holds 60 fps.
Midnight Fight Express (GOG, from Heroic; 12-13) plays on D3DMetal and freezes on the default DXMT engine.

From Heroic (12-13, iPad Pro M5): Alex Kidd in Miracle World DX (Epic, Windows) reaches its main menu, started with
Epic's sign-in code as the Epic launcher gives it; Brotato (Epic, Mac) plays (below). Snakebird Complete (Epic, Mac,
Unity) asks once for Epic's permission page: Epic's own library opens it in Safari, the game keeps running behind it, and
after Allow it carries on, so a game's web page needs no browser inside MacShack. Teenage Mutant Ninja Turtles:
Shredder's Revenge (Epic, Windows) quits after about 16 s with no frame; Heroic's known fixes say it needs winetricks
packages (d3dcompiler_47, vcrun2017, dotnet46), which MacShack has no way to install yet. KILL KNIGHT (Epic, Windows) plays
on the D3DMetal engine (12-28, Madeira 0.3.23); on DXMT it froze as it started. On 12-13 it showed only flat colour on both. Its
download needs more memory than most: MacShack allows up to 1 GiB on Heroic's retry.

Amazon, from Heroic (12-13, iPad Pro M5): sign-in works and the library shows; installs show Heroic's
progress. Afterimage (Amazon, Windows 64-bit) installs and plays. Twinkle Star Sprites (Amazon, Windows 32-bit) installs,
then MacShack Play stopped about 16 s in on Madeira 0.2.0; not retried since; Madeira runs 32-bit games now (table below).
Amazon's SDK variables are set for the game (`play/PlaySetup.h`; not yet tried with a game that uses them); Afterimage does
not use the SDK.

Alan Wake (from Heroic, 32-bit, Direct3D 9; 12-27, iPad Pro M5, Madeira 0.3.23): plays at 60 fps with **Direct3D 9** on
Native (32-bit games) in its settings. On Madeira 0.3.4 only Wine's Direct3D 9 drew it, at about 40 fps.

Megabonk (11-29, iPad Pro M5): plays with a controller, the on-screen one, or a hardware keyboard and mouse; mouse look
needs the iPad on Full Screen Apps.

On Madeira 0.3.4 (12-24, iPad Pro M5), started and left at the title screen or menu, not played: Megabonk (120 fps), Penny's
Big Breakaway (120), Spark 2, Waltz and Jam demo, Volvy's Adventure, ANIMAL WELL and Decline's Drops (60 where measured),
Go Mecha Ball (its 40 fps limit), Queen's Domain demo; SHINOBI reached its loading animation in 4 minutes. MINDWAVE demo
drew on its second start; the first lost its fixed address (0x140000000) to something else in the process. Marvel Cosmic
Invasion ends at once: it is a .NET Framework game and needs Wine Mono, which Madeira's own app can download (0.3.23) and MacShack
does not yet. 32-bit games run too:
Have a Nice Death (Unity) and Voidigo (GameMaker) play, logged on to Steam. Both had failed at `SteamAPI_Init`, as Valve's
32-bit `steamclient.dll` lacked `tier0_s.dll` and `vstdlib_s.dll`: they get the kit's own (`windows-kit/lsteamclient`).

On Madeira 0.3.23 (12-27, iPad Pro M5), played and working: over the hill, MOTORSLICE, Have a Nice Death and Go Mecha Ball.

Tiny Fortress (Steam, Godot 4; 12-29, iPad Pro M5): plays, without launch options. It closed at once before: it asks for
Vulkan, and MacShack's setup had left out `winevulkan.dll`, which Wine's `vulkan-1.dll` needs. Now it hears that there is no
Vulkan driver, tries Direct3D 12, which the DXMT engine refuses it ("No support for Typed UAV Load Additional Formats"), and
goes to OpenGL by itself: about 58 frames a second over 11 minutes. The D3DMetal engine is not tried with it.

Hyperballin Alpha rc0305 (itch.io, Unreal Engine 5.8, from Local Games; 12-25, iPad Pro M5, D3DMetal engine): plays. It was
the first game here with Unreal 5.8's memory allocator, which begins with a 48 GB block of addresses. Without that block the
screen stayed black; with it, but with 8 GB of addresses kept for a web browser, the game crashed after 86 s (both in
[compat-playbook.md](compat-playbook.md)). It draws with Direct3D 11.

MOTORSLICE Demo (Steam, Unreal Engine 5.7; 12-25, iPad Pro M5, D3DMetal engine): plays. It closed 27 and 6 s after its
first picture until MacShack Play made D3DMetal's command lists smaller ([compat-playbook.md](compat-playbook.md)):
after half a minute it has 333 of them, which would be 83 GB of addresses, and iOS had 25 GB left.
12-26: one start ended at once ("DLL not found"): iOS had left 640 MB in one piece for the engine's code, Play took 512 of it
and the game needs 601. Play now takes 608 there, and starts once more first (not yet seen on the iPad).

Mr Records Demo (Steam, Unity IL2CPP; 12-25, iPad Pro M5): plays, about 60 fps.

The menus of IL2CPP Unity games (Megabonk, Go Mecha Ball, SHINOBI) ran down on their own after a key press until 11-29;
fixed in Play (`patchDenormalFlush`, `play/MadeiraEngine.m`; test program `prep/probes/fzprobe.c`). Go Mecha Ball's menus take W and S but not the arrow keys, which reach every Windows input
path as they do on a PC: likely the game's own key map.

NINJA GAIDEN 3: Razor's Edge (Steam, NINJA GAIDEN: Master Collection, 64-bit, Direct3D 9; 12-27, iPad Pro M5, Madeira
0.3.23): plays at 60 fps with a controller or the on-screen one. It needs the D3DMetal engine of Windows kit 4,
**Controller as DirectInput** on and the launch option `MADEIRA_EXTRA_MODULES=1`; it was played with **Direct3D 9** on
Native. Its Windows Media movies stopped at the first picture (fixed in the kit's engine, not yet in Madeira's own), and it
found no controller, as it looks for Windows' mark of an Xbox controller; MacShack now adds that with the setting.

over the hill (12-27, iPad Pro M5, iPadOS 27.2, Unity IL2CPP, Direct3D 11): plays on the D3DMetal engine at 60 fps, and is the
first game seen with **DLSS through MetalFX**. With the setting on, the game lists DLSS in its own graphics menu; Metal's HUD
then shows MetalFX's temporal scaler drawing 1112x832 from 556x416, 15.3 ms of GPU time a frame and 10.3 GB of memory for the
game, 2.6 GB short of the limit. If DLSS is missing there, update the Windows files in MacShack's Settings (Steam closed).

CONTROL Resonant (Steam, on an external drive, Direct3D 12; 12-27, iPad Pro M5, D3DMetal engine): runs at 32 to 40 fps in the
first street, with graphics errors. It was played for 17 minutes at 1112x832, with DLSS through MetalFX drawing from 741x555. When
the camera turns, earlier pictures can stay and add up: copies of the character, growing blocks and glare, gone after a second or
two. Other settings in the game's menu and the launch option `D3DM_MTL4=0`, which others need for this game on a Mac, made it only a
little better.
With 2 GB of graphics memory iPadOS dropped the drive about a minute in, more than once; with 1 GB, which MacShack sets after such
a drop, it stayed. The game takes 8.3 to 10.7 GB of memory, so it needs a device with a lot of it.
It needs the D3DMetal engine: on Madeira's own Direct3D 12 (0.3.23) it stops at its window "GPU Recommended Features Missing". That
engine reports no mesh shaders and no tiled resources, and with D3DMetal the game makes over 200 mesh shader calls a frame.

Onimusha: Way of the Sword (Steam, on an external drive, Direct3D 12; 12-28, iPad Pro M5, D3DMetal engine): starts, and once went through
its whole shader step, almost to the main menu. Then iPadOS dropped the drive, as in every other run, there after about a minute: the
game takes 7 to 10.5 GB of memory. 1 GB of graphics memory did not help, nor did Madeira's swap file (2 GB in it, still 8 GB in memory).
Not tried from the device's own storage, where there is no drive to lose. Its program can only load at one place in memory,
so MacShack Play may start a few times before the game does.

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

Not right on the iPad Pro M5 with Madeira 0.2.0, not retested since, from the engine's log of each run:

| Game | Build | Seen | Lead |
|---|---|---|---|
| Twinkle Star Sprites (Amazon, from Heroic) | 32-bit Windows | Stops about 16 s in (12-13) | Retest: this was Madeira 0.2.0; newer ones run 32-bit games. |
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
| Control Ultimate Edition | Remedy's engine, native arm64 (Steam) | Runs from an external drive, 55-60 fps, about 30 with a higher graphics preset and ray tracing (iPad Pro M5, 12-27) | Its menus are Coherent GT, an old WebKit whose compiled JavaScript iPadOS does not run: MacShack sets WebKit's own switches (`JavaScriptCoreUseJIT=0`, `JSC_useJIT=false`), so it is interpreted. Camera look detaches the mouse from its cursor (`CGAssociateMouseAndMouseCursorPosition`), which locks the iPad's pointer (seen working, 12-27) |
| Lies of P | Unreal 4.27 | Playable with gamepad and sound (9-25) | Throttles thermally after about 5 min; texture pool is 70% of reported VRAM |
| Hollow Knight: Silksong | Unity, Mono | Plays (10-08); touch, audio, gamepad | |
| Slots & Daggers | Unity, stock Mono | Playable (9-27), about 42 fps | On the game's own Mono via ShackTrapJIT |
| Okko The Exiled | Unity 6000.0, stock Mono, FMOD Studio | Plays with audio and controller (10-02) | FMOD with 2 x 256 DSP buffers was silent until HAL units got the Mac's 512-frame IO buffer and the session rate as `nsrt`. Quitting faults after the game ends (IOKit shim notification into UnityPlayer) |
| Death Must Die | Unity 2021.3, stock Mono | Playable (9-27), about 55 fps | Needed a `Gestalt` (Carbon) shim |
| Rubinite | Unity | Works (9-27) | |
| Valheim | Unity, Mono | Plays (10-08) | From Big Picture it has Valve's Steam |
| Dave the Diver | Unity 6, IL2CPP | Plays (10-08) | |
| Palworld | Unreal 5, native arm64 (Mac App Store) | Plays from an external drive, 37-55 fps, steady with the frame cap at 40 (iPad Pro M5, 12-27) | macOS stores its files compressed, which iPadOS cannot read from a drive: one command on a Mac first ([external drives](external-drives.md#games-from-the-app-store)). At the default 2x it drew 1280x720 in the corner of the screen, so it starts at 1x unless you pick a **Resolution** |
| Stray | Unreal 4.27 | Plays (10-08), about 60 fps with audio | Needs project-folder detection and case-insensitive dlopen. Small black squares show now and then (issue 4, 12-31); cause not looked into |
| Mina the Hollower | SDL2 | Played (9-26); on a 2560x1440 monitor from Big Picture, 60 fps in its intro (12-26, iPad Pro M5) | Falls back to local saves without Steam |
| Factorio 2.0 | SDL2, Metal | Plays (10-08), 60 fps with audio | |
| Cosmic Call | Godot 3.5, GLES3 via `ShackGL`, GodotSteam | Playable (9-26) | Needs two data files: an `override.cfg` beside the executable with `[rendering]` `quality/reflections/high_quality_ggx=false`, `texture_array_reflections=false`, `irradiance_max_size=64` (the desktop radiance filter locked up the GPU), and the game's own `savefile.ini` and `config.ini` (from `Contents/Resources/UI/main/`) copied into its Godot user-data folder |
| Brotato (Epic, from Heroic) | Godot 3.7, GLES via `ShackGL` | Plays (12-13) | Godot 3 draws only with OpenGL: MacShack turns it on for a game whose `.pck` says Godot 3 (`ShackDrawsWithOpenGL`); before that it quit at once with `pixelFormat == nullptr` |
| Parking Garage Rally Circuit | Godot 4.5, Metal | Playable at 60 fps after a first-run shader compile (9-26) | MacShack passes `--rendering-method forward_plus` itself (upstream godot#123060) |
| Maniac | Unity 2020.3, native arm64, stock Mono, Coherent Gameface menus (Steam) | Plays at 60 fps, full screen, with achievements (iPad Pro M5, 12-30, 16 min) | Its Mono names no revision, so preparing refused it; it now runs on its own. Gameface needed macOS-only Security constants and a real RSA verify transform (`ShackSecTransform.m`), and its V8 runs with `--jitless` (`ShackHooks.m`). Controller (12-31): lost releases made menus run on by themselves, and RT took several presses. Unity and Rewired shared one pad object and so one event queue; each now has its own, as on a Mac (`ShackHID.m`); confirmed on the iPad and the iPhone |
| Oxygen Not Included | Unity 6000.3, native arm64, stock Mono (Steam) | Plays; a controller works when Steam starts the game (iPad Pro M5, 12-31) | It takes a controller only through Steam Input, so start it from Steam, not from Local Games. MacShack Play hands its pads to Steam (`ShackPadLink.m`), and Steam's shared memory reaches the game (`SteamIPC.c`). As on a Mac, the left stick moves a small, slow arrow and A or Cross clicks; the menu shows nothing else. For a faster arrow, raise the left joystick's sensitivity in Steam's controller layout |
| Dome Keeper | Godot 4.3 Compatibility (OpenGL), GodotSteam | Plays (12-25, iPad Pro M5) | Draws with MacShack's OpenGL (ShackGL) on iOS's OpenGL ES 3, into an OpenGL layer and not a Metal one, so the Metal HUD doesn't show; its log has the frame rate (`GL … fps`). It never loaded: `CGDisplayCreateImageForRect` was missing, now in the shim. Then it quit with `Could not initialize native OpenGL.`: Godot 4 opens `OpenGL.framework` through `NSBundle`, and iOS has no such folder. MacShack now answers that lookup, its CGL functions included, while its OpenGL is on (`ShackHooks.m`), and turns OpenGL on for this game (`AutoConfig.known`), as this build has no ANGLE in it. metalgldrv, OpenGL on Metal, is there with `--shack-env=SHACK_GL=metalgldrv` in its launch options (untried on a device). Its Sentry plugin needed three more curl stubs |
| Coromon | Solar2D / CoronaCards, native GL | Plays (10-08) | Touch input is rough |
| Crimson Desert | Pearl Abyss BlackSpace, Metal 4, Swift/AppKit | Plays its own save at 960x540 with MetalFX (9-30) | AutoConfig supplies its arguments (`SHACK_MAC_CODESIGN`, a virtual display). Applying settings can hit a GPU InvalidInput error. The touch controller is not seen by it: use a Bluetooth controller |
| Cyberpunk 2077 (Epic Mac build 2.3.1) | REDengine 4, Metal, MetalFX | Plays its built-in benchmark with an Xbox pad (10-07), ~30 fps GPU-bound, ~5 GB free | Copy the game's whole Mac folder into Staging (the 10 non-English voice packs can stay behind) and Prepare. Prepare quarters its ~139 GB of pool reservations (the phone has ~55 GB of address space); libcurl is stubbed (offline: news, rewards); Epic sign-in fails and the game carries on. Steam/GOG builds untested |
| Resident Evil Village (Mac 1.1.2) | RE Engine, Metal | Plays from Local Games with a controller, capped at 60 fps, 30 minutes without a freeze (iPad Pro M5, reported by a player in [issue 2](https://github.com/Jfishin/MacShack/issues/2)) | Native, no JIT. It needed `SG_READ_ONLY` on `__DATA_CONST`, a stand-in for ExceptionHandling.framework, and a GameKit shim |
| Hades II | The Forge, SDL2 | Plays (10-08) | |
| Skate Story | Unity 6000.0, Metal | Plays from Big Picture on the iPhone 17 Pro Max (12-08), just under 60 fps at its lowest settings, GPU-bound (15-17 ms a frame at 956x440) | Unity's `Shader Hidden/fGPUDecalWriteShader ... not supported on this GPU` is the game's own: Decalery's GPU decal shader needs geometry shaders, which Metal has on no device (the same on a Mac). The main menu's black flicker (12-08 frame capture, replayed on the iPad): the scene has the red sphere and the logo, then Unity's post-processing `Hidden/PostProcessing/ScreenSpaceReflections` pass 4 (its composite, a full-screen draw in `CommandBuffer.BeforeImageEffectsOpaque`) writes the sphere's inside black. Fix: turn off Screenspace Reflections in the game's graphics settings (or `"screenspaceReflections":0` in its `SkateStoryMachineSettings.json`, put in through Play's `Documents/copy-in-home`, 12-08). Why SSR goes black on this GPU is not known. Controller (12-09): buttons and the stick stuck held with the virtual HID pad and Rewired's GameController plugin both reading the pad, although every release reached Rewired; MacShack now turns the virtual pad off for a game whose Rewired_MacOS plugin uses GameController. Holds 40 fps on the iPhone with the lowest texture filtering and texture resolution; higher filtering put gameplay at 23-30 ms of GPU a frame (30 fps), and the game sometimes went back to those settings on its own (12-09) |
| Sly Cooper (Mac port) | raylib / GLFW | Dropped | Needs a JIT its own libs use; 37 ticks/s without it |

### Intel x86_64 (AArchX)

| Game | Engine | State | Notes |
|---|---|---|---|
| Cyber Shadow | Chowdren, OpenGL | Title screen at 60 fps | First game up on the phone |
| Hades | The Forge, Metal | Locked 60 fps (9-27) | Needed inlined SSE integer ops; judders under "thermal serious" |
| Celeste | MonoKickstart, FNA3D GL | Plays from Big Picture on Valve's Steam API (10-07), ~56 fps; audio fixed (9-27) | A 256 MB pool filled in minutes; MonoKickstart games now get 1 GB. |
| Akane | Unity 2018.2, Mono | Plays (10-08), 60 fps | `-force-metal`. Its intro quit was Valve's `RestartAppIfNecessary`, fixed by writing `steam_appid.txt` |
| Subnautica | Unity 2019.4, GL only | Plays (9-28) | BC/DXT re-encoded to ASTC; underwater is black (suspect non-sRGB drawable or RGBA32F targets); needs a GPU trace |
| Aragami | Unity 2017.2, GL only | Plays (10-08) | CGL layer, GLSL 410 to ES |
| Cuphead | Unity 2017.4 | Plays with a controller (9-28) | Rewired needs the 2016 Xbox identity. Inputs that stuck until re-pressed: fixed 12-09 (a full HID queue) and 12-11 (pad events in the wrong clock). A third cause, found 12-31: Unity took some of Rewired's events (the shared pad object, see Maniac). In the game on a Mac with quick presses from a second thread, as on the device, 17 of 450 were lost before the fix and none after. On the iPhone, where it was first seen, it still stuck with 1.1.1 and no longer does with the fix, nor on the iPad (12-31). No DLC |
| Blasphemous | Unity 2017.4, non-PIE | Plays (10-08), 60 fps | A black screen after the title was seen without a Steam API |
| BioShock Remastered (Feral) | Feral engine, Metal, Intel/AArchX | Plays with a controller (10-08); menu video is slow | Registry (`Preferences Data`): `UseMetal=1`, `MetalUseGLToSwap=0` under IndirectX's Direct3D Config (the default Metal-to-GL swap was black), `FullScreen=0` under the game's Setup. Fixes: HFS paths, options window, JIT fusion, ImageIO, FMOD CD probe, subviews, OpenAL thunks, posted events, window geometry. Launcher notes: [compat-playbook.md](compat-playbook.md), Feral section |
| Shovel Knight | custom engine, GL | Plays (10-08) | |
| Titan Souls (GOG) | custom engine, SDL 2.0.3, OpenGL (ShackGL) | Plays with a controller at 2868×1320 (11-06) | Stage the GOG folder as it is (the game is inside the GOG launcher's wrapper). Its first start saves the screen it sees (956×440, pixel scale 1: tiny text) in `data/config.txt`; in Options, set RESOLUTION to another size and apply it (A), then to the top one: the menu counts its first entry as applied while the saved size is not in its list. MacShack's Resolution at Full Retina makes the top size 2868×1320 |

### i386 (32-bit): experimental

AArchX's m32 runs i386-only Mac games ([prep/aarchx/README.md](../prep/aarchx/README.md)). Batman: Arkham Asylum
(Feral) plays on an iPhone 17 Pro Max in MacShack Play (10-15): menu, cutscenes and gameplay with a pad, about 45 fps,
falling to the high 30s as the phone heats up; the render thread's CPU is the limit. Its GL runs on
[metalgldrv](https://github.com/bomberfish/metalgldrv) (`vendor/metalgldrv` with MacShack's patch, built into MacShack Play:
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
| CrossCode | Intel, NW.js | One thread at 96%, no frame (11-10) | Same state as other NW.js games |
