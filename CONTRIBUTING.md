# Contributing to MacShack

Most changes can be checked on a Mac before they go near a device. Put a Mac-runnable check beside new logic
(`host/probe/test_*`, or a `check_*` program for AArchX) and run the checks for the code you touched. Building and
installing the app is described in [docs/building.md](docs/building.md); debugging a game is described in
[docs/compat-playbook.md](docs/compat-playbook.md).

## Device safety

- **Never pass `--remove-existing-content` to `xcrun devicectl device copy to` (or any devicectl command).** It wipes
  the app's entire data container on the device (every game, save, prepared build, log and setting), not just the file
  being copied. To replace a file on the device, copy it, then copy it back and compare; if it did not change, stop and
  find out why instead of forcing it. Any command that deletes on someone's device needs their yes first.
- Never commit or log a development `.p12` or its password.
- Ask before launching or preparing games on a device someone else is using: it kills whatever they have open.
- To copy a large folder (a game) into the app's `Documents` on a device, use `prep/devsync.py <device-id> <local-dir>
  <remote-dir-under-Documents>`: it compares sizes and copies only what is missing, with retries, so it can be rerun
  after an interruption. It reads the bundle ID from `MACSHACK_BUNDLE_ID` or `Signing.xcconfig`; options are in its
  docstring.
- `samples/MiniCocoa` is the smallest AppKit + Metal guest app (`samples/MiniCocoa/build.sh` builds `MiniCocoa.app`), for
  trying the prepare and launch path without a game.

## Mac-side checks

Commands run from the repository root. `/tmp/t` is just a scratch binary. Where a row says "header", the build line is
in that file's first lines.

### Installer and preparation

| Check | Command |
|---|---|
| Native on-device prep (unsigned, no game or key needed) | `python3 host/probe/test_native_prep.py` |
| Transactional installer (fake signer); a game on a drive with a file the drive can't read | `python3 host/probe/test_installer.py` |
| RSA signatures checked through macOS's Security transforms: right ones pass, changed ones do not | header of `host/probe/test_sec_transform.m` |
| ShackPrep's Mach-O edits and gap reports | `python3 prep/test_shackprep.py` |
| Case-insensitive guest paths (mounts a case-sensitive APFS image) | header of `host/probe/test_case_paths.m` |
| A whole game folder copied into Staging | `swiftc -parse-as-library host/StagedFolder.swift host/probe/test_staged_folder.swift -o /tmp/t && /tmp/t` (expect `staged folder ok`) |
| Launch arguments games need (known fixes, log rules) | `swiftc -parse-as-library host/AutoConfig.swift host/probe/test_auto_config.swift -o /tmp/t && /tmp/t` |
| A game's `.args` and its arguments as its log shows them (secrets and an Epic account masked; the game start MacShack and MacShack Play share) | header of `host/probe/test_game_launch.m` (expect `game launch ok`) |
| The shared home (Library folders linked into the App Group, moved there once; a game's log copied to Documents/Logs masked) | header of `host/probe/test_home.m` (expect `home move ok`) |
| Command line of native Swift games | `swiftc -parse-as-library host/GuestArguments.swift host/probe/test_guest_arguments.swift -o /tmp/t && /tmp/t` (expect `guest arguments ok`) |
| Developer ID trust for `SHACK_MAC_CODESIGN` (needs a Developer ID-signed Mach-O) | header of `host/probe/test_mac_code_trust.m` |
| libcurl stubs (iOS simulator) | header of `host/probe/test_curl_stub.c` (expect `curl stub ok`) |

Incoming apps go to `Documents/Staging`, installed data lives in `Documents/Games`, and signed guest code in `Library/Guests/<Name>`
(from Prepare) and the App Group's `Guests/Play.<Name>` (what MacShack Play runs). Launch arguments a game needs belong in `host/AutoConfig.swift`. A game's own arguments live in
`Documents/Games/<Name>.args`, one per line; MacShack keeps a copy in `Library/GameConfigs/<bundle id>.args`, which
survives Delete and is put back at launch when the game's `.args` is missing or still the default. A game's
first start after installing a new build prepares it again (the record pins the host executable's hash).

### Signing

| Check | Command |
|---|---|
| ZSign fixture (needs pkg-config and OpenSSL; no real key) | `python3 host/probe/test_signing.py --test-zsign` |
| On the device (uses the development `.p12` imported on first run) | launch with `--on-device-sign-probe` (or the in-app button), then read `Documents/Logs/on-device-signing.log` |

What the signing path relies on: iOS 27 loads a same-team, developer-signed dylib from outside the app bundle when its
**code-signing identifier** matches the installed profile's app bundle identifier; entitlements on the dylib are
optional (`codesign --force-library-entitlements` overrides the default omission). ZSign is patched to omit bare-library
entitlements, use 16 KB code-signing pages and sign SHA-256 only. Copy signed output to a **new inode before `dlopen`**,
or iOS kills dyld on a cached invalid page.

### Graphics and AppKit

| Check | Command |
|---|---|
| Textures and views (BC decoding) | `clang -fobjc-arc -DSHACK_BC_TEST shims/AppKit/ShackGLTexture.m shims/AppKit/ShackASTC.c host/probe/test_bc.m -framework Foundation -o /tmp/t && /tmp/t` |
| S3TC-to-ASTC transcoder against Arm's reference decoder | `host/probe/test_astc.c` (its header lists the astc-encoder build) |
| GLSL 1.x shaders on OpenGL ES 3 (iOS simulator; a folder of shaders) | header of `host/probe/test_glsl_legacy.m` |
| `OpenGL.framework` as Godot 4 looks it up (its bundle, executable and CGL functions), with OpenGL off and on each layer; and a pad that was connected before the game (iOS simulator) | header of `host/probe/test_gl_framework.m` (expect `gl framework ok` from each run) |
| Virtual display geometry (`SHACK_DISPLAY_SIZE`) | `clang host/probe/test_display_profile.c -framework CoreGraphics -o /tmp/t && /tmp/t` |
| Layer autoresizing (iOS simulator; Chromium's layer tree) | header of `host/probe/test_layer_resize.m` (expect `layer resize ok`) |
| Main-nib parsing | header of `host/probe/test_nib.m` |
| Events an app posts to itself, with two threads waiting for them (Steam's and Chromium's) | header of `host/probe/test_event_queue.m` |
| Quit sequence (`terminate:`, `applicationShouldTerminate:`) | `clang -fobjc-arc shims/AppKit/ShackTerminate.m host/probe/test_terminate.m -framework Foundation -o /tmp/t && /tmp/t` (expect `terminate ok`) |
| MacShack's first screen (iOS simulator preview) | header of `host/probe/test_launcher.swift` |
| Controller presses for MacShack's own screens | `swiftc -parse-as-library host/PadNav.swift host/probe/test_pad_nav.swift -o /tmp/t && /tmp/t` (expect `pad nav ok`) |
| The desktop's windows, layout, preferences, dock routing, pictures and dock icons | `swiftc -parse-as-library host/DesktopModel.swift host/DesktopPicture.swift host/probe/test_desktop_model.swift -o /tmp/t && /tmp/t` (expect `desktop model ok`) |
| The desktop's Files browser: listing, links, places, prefixes, sizes, previews | `swiftc -parse-as-library host/FilesModel.swift host/probe/test_files_model.swift -o /tmp/t && /tmp/t` (expect `files model ok`) |
| Games and folders pinned to the desktop: Steam's manifests, Local Games, keeping them, layout | header of `host/probe/test_desktop_pins.swift` (expect `desktop pins ok`) |
| MacShack's desktop (iOS simulator preview) | header of `host/probe/test_desktop.swift` |
| MacShack's desktop on a TV or monitor: clicks, drags, scrolling and typing there, lending the screen to Steam, Heroic and games (simulator) | header of `host/probe/test_desktop_on_screen.swift` (expect `desktop on screen ok`) |
| Desktop OpenGL on ES 3 (iOS simulator): vertex attributes, color masks, queries, BGRA uploads, surface size, render targets, texture parameters, several shaders of one stage | headers of `host/probe/test_gl_attribs.m`, `test_gl_colormask.m`, `test_gl_queries.m`, `test_gl_repack.m`, `test_gl_surface.m`, `test_gl_targets.m`, `test_gl_texparams.m` (expect `gl <name> ok` from each) and `test_glsl_link.m` (expect `glsl link ok`) |

### Local Games

| Check | Command |
|---|---|
| Local Games on disk: what + takes and refuses, copies that stop or don't fit, saves through every step of Delete, Replace and adding again, what MacShack Play is asked, games on an external drive (pinned, scanned for, moved, missing, removed: nothing on it changes) | header of `host/probe/test_local_games.swift` (expect `local games ok`; about a minute, opens three small disk images) |
| The folders on external drives: chosen in MacShack and in MacShack Play, their marker files, a drive that is missing, at another path or not the same; several folders, one that is away or hangs, one removed, the list from when there was one (opens a small disk image; a quarter of a minute) | `clang -fobjc-arc -Ihost host/ShackDrive.m host/probe/test_shack_drive.m -framework Foundation -o /tmp/t && /tmp/t` (expect `shack drive ok`) |
| + in Local Games and a Windows game's tile (iOS simulator; the real `host/LocalGames.swift` under a stand-in for AppModel): the order of the questions, their words and buttons, Cancel anywhere, what the end of a run says, Delete, the settings against Steam's page (`host/steam-compat-panel.js`), and a controller in them; also a preview of every screen | header of `host/probe/test_add_game.swift` (expect `add game ok`) |
| Windows programs and choosing the game | `swiftc -parse-as-library host/WindowsProgram.swift host/GameChoice.swift host/probe/test_windows_program.swift -o /tmp/t && /tmp/t` (expect `windows program ok`) |
| A player's `.zip`: its list, names from Windows PCs, big files, Stop, and what is refused (needs 5 GB of disk while it runs; its header has the iOS simulator command) | `clang -fobjc-arc host/ShackArchive.m host/probe/test_unpack.m -framework Foundation -larchive -o /tmp/t && /tmp/t` (expect `unpack ok`) |

### Input

| Check | Command |
|---|---|
| On-screen controller touch mapping, the player's layouts, each game's own, and layouts of keys (simulator) | header of `host/probe/test_touch_controls.swift` |
| The device's trackpad and keyboard while a TV or monitor has the picture: what they send, who gets a hardware keyboard, and pictures of the controls, the layout editor and every pointer (simulator) | header of `host/probe/test_screen_controls.swift` |
| A Windows game's start screen: it fills the device or the TV, moves between them, takes no touches and goes on time (simulator) | header of `host/probe/test_windows_splash.swift` |
| Steam's achievement card over a game: on the device or the TV, takes no touches or keyboard, leaves the picture in place, and goes; each corner, over and under the on-screen pad; its styles and its Settings, for pictures (simulator) | header of `host/probe/test_achievement_overlay.swift` |
| On-screen controller pad (Mac; also `xcrun simctl spawn booted` for iOS) | `clang -fobjc-arc host/ShackTouchPad.m host/probe/test_touch_pad.m -framework GameController -framework Foundation -o /tmp/t && /tmp/t` |
| Virtual HID gamepad, all three pad identities | `clang -fobjc-arc -DSHACK_HID_TEST shims/IOKit/ShackHID.m host/probe/test_shack_hid.m -framework Foundation -framework GameController -o /tmp/t && /tmp/t && SHACK_HID_PAD=xbox2016 /tmp/t && SHACK_HID_PAD=xbox360 /tmp/t` |
| The pads of a game in MacShack Play, shared with MacShack's Steam for Steam Input: only while the game is in front and Steam knows it, nothing held down after | `clang -fobjc-arc -DSHACK_HID_TEST -Ihost host/ShackPadLink.m shims/IOKit/ShackHID.m host/probe/test_pad_link.m -framework Foundation -framework GameController -o /tmp/t && /tmp/t` (expect `pad link ok`) |
| When a Mac game shows the touch controls, with and without a real controller | `swiftc -parse-as-library play/ControlsWish.swift host/probe/test_controls_wish.swift -o /tmp/t && /tmp/t` (expect `controls wish ok`) |
| Text input (`interpretKeyEvents:`) | `clang -fobjc-arc shims/AppKit/ShackTextInput.m host/probe/test_textinput.m -framework Foundation -o /tmp/t && /tmp/t` (expect `text input ok`) |
| Key events from Steam's on-screen keyboard (`CGEventPost`, iOS simulator) | header of `host/probe/test_cg_keys.m` (expect `cg keys ok`) |
| Display mode switches size non-Retina GL surfaces (`CGDisplaySetDisplayMode`, iOS simulator) | header of `host/probe/test_cg_modes.m` (expect `cg modes ok`) |
| GameKit shim: the Mac-only `GKDialogController` (iOS simulator) | header of `host/probe/test_gamekit.m` (expect `gamekit ok`) |
| Pointer warp and read-back (`CGWarpMouseCursorPosition`, `HIGetMousePosition`, iOS simulator) | header of `host/probe/test_mouse_warp.m` (expect `mouse warp ok`) |
| Carbon shim: folders, catalog info, dates, Multiprocessing Services semaphores and critical regions (iOS simulator) | header of `host/probe/test_carbon.m` (expect `carbon ok`) |
| metalgldrv's CGL-over-EGL adapter (Mac, against a metalgldrv macOS build) | header of `host/probe/test_gldrv.m` (expect `gldrv ok`) |

### Steam

| Check | Command |
|---|---|
| Steam client setup: Valve's manifest, unpacking, compared with Valve's own install (downloads ~412 MB once) | header of `host/probe/test_steam_setup.swift` (expect `steam setup ok`) |
| Big Picture fingers as Chromium touches (`host/ShackSteamTouch.m`, fake CEF structs) | `clang -fobjc-arc host/ShackSteamTouch.m host/probe/test_steam_touch.m -framework Foundation -o /tmp/t && /tmp/t` (expect `steam touch ok`) |
| Silent Steam: which launch questions are answered, and its places in a Steam build's `steamui.dylib` (run it on the build in `host/steam_client_osx.manifest` when that changes) | header of `host/probe/test_steam_silent.m` (expect `steam silent ok`) |
| Semaphores and shared memory for Steam, across MacShack and MacShack Play (`shims/SteamClient/SteamIPC.c`) | `clang host/probe/test_steam_ipc.c shims/SteamClient/SteamIPC.c -o /tmp/t && /tmp/t` (expect `steam ipc ok`) |
| Steam's pthread keys beyond the process's 512 (`shims/SteamClient/SteamTSD.c`) | `clang host/probe/test_steam_tsd.c shims/SteamClient/SteamTSD.c -o /tmp/t && /tmp/t` (expect `steam tsd ok`) |
| An Intel game's Steam API under AArchX (Steam running) | header of `prep/aarchx/check_steam_api.c` (expect `steam api ok` with the same hash as Rosetta) |

New users get Steam from `host/SteamSetup.swift` (onboarding's last page, or **Set up Steam** on the first screen). A
Steam copied in by hand (no setup stamp) is never replaced unless someone taps **Update to latest Steam** or **Repair
Steam** in Settings, or launches with `--steam-setup`.

### Memory and Metal

| Check | Command |
|---|---|
| Memory tier (userspace swap) | `clang -Ihost host/ShackSwap.c host/probe/test_swap.c -o /tmp/t && /tmp/t` |

Hooks of `new*`/`copy*` selectors must return their +1 object untouched (`RETAINED` in `host/ShackMetal.m`), or a
game thread without an autorelease pool leaks everything.

### JIT

| Check | Command |
|---|---|
| JIT script (Node standard library only) | `node host/probe/test_jit_script.js` |
| Objective-C JIT compile check | `xcrun --sdk iphoneos clang -target arm64-apple-ios26.0 -fobjc-arc -fsyntax-only -Wall -Wextra play/ShackJIT.m` |

The built-in JIT: with `Documents/StikJIT/pairingFile.plist` on the device, a game that needs JIT starts the
`MacShackJIT` extension (`jithelper/`, StikJIT framework in `vendor/StikJIT`), which runs `host/probe/macshack-jit.js`
against MacShack Play; its log is in `Documents/Logs/play-mac.txt` (Windows: `play-run.txt`). Without a pairing file, run
the same script in StikDebug (Enable Script). Either way the device must stay unlocked and LocalDevVPN must be active.

What the JIT design rests on (tested on iPhone 17 Pro Max, iOS 27):

- Debugger-allocated RX memory plus a `vm_remap` RW alias survives repeated rewrites, including after the debugger
  detaches. This proves the allocator, not that Mono's same-address code manager can use it. Both same-address rewrite
  paths fail: ordinary RW mmap never acquires execute, and debugger-allocated RX loses maximum execute when changed to
  RW (a later `mprotect` to RX fails with `EACCES`). A blanket prepare-on-flush hook is therefore not an option, and
  Unity's Mono is rebuilt or trapped instead (below).
- `CS_DEBUGGED` is not proof of a live debugger connection or of executable memory. Read back VM protections and
  execute known code: `mprotect` can return success while execute permission is stripped.
- Stock StikDebug/StikJIT preparation writes `0x69` at each page start; it must not be applied to already-written code
  without preserving those bytes. MacShack's script reads and writes back the existing byte and checks each debugger
  response.

### Unity Mono

| Check | Command |
|---|---|
| Rebuild a runtime with the dual-mapped code manager | `prep/unity-mono/build.sh <commit>` (the revision comes from `strings libmonobdwgc-2.0.dylib \| grep explicit/`) |
| A game's stock runtime under `host/ShackTrapJIT.c` | [prep/unity-mono/trapjit/README.md](prep/unity-mono/trapjit/README.md) (expect `stress ok 40038350616`) |
| A rebuilt runtime on the Mac | [prep/unity-mono/README.md](prep/unity-mono/README.md), "Verify on the Mac" |

Revisions with no rebuild run on their own Mono: `host/ShackTrapJIT.c` replays its stores into the pool. Its decoder
handles STR/STUR/STP (general and SIMD registers), STXR/STXP/STLR, CAS and the LSE atomics; any other store logs
`[ShackTrapJIT] unhandled instruction`.

### AArchX (Intel games)

Build steps, the AArchX test suites and MacShack's `check_*` programs are in
[prep/aarchx/README.md](prep/aarchx/README.md). `prep/aarchx/smoke.sh [game...]` runs the Intel games in its own list
on the Mac for 30 s each, from the Mac's Steam library (`STEAM_LIBRARY` names a second library's `steamapps/common`). After editing `vendor/AArchX`, regenerate
`prep/aarchx/macshack.patch` with the command given there.

### Windows games (MacShack Play)

On a device, `--windows-setup` sets Windows games up without tapping (Documents/Logs/windows-setup.log). A kit not
yet released can be tried by copying `windows-kit/build/macshack-windows-kit-<N>.zip` into MacShack's
`Library/Caches/WindowsSetup` first, once `host/WindowsKit.swift` pins its sha256.

| Check | Command |
|---|---|
| Set up Windows games against the pinned downloads: verify, lay out both engines (the D3DMetal one converted from the kit's GPTK files), apply the ntdll patch, list what to sign (downloads Madeira and Valve's files once) | header of `host/probe/test_windows_setup.swift` (expect `windows setup ok`) |
| Steam Play switched on and off on a scratch Steam folder, with and without the D3DMetal engine | `clang -fobjc-arc -Ihost host/ShackSteamPlay.m host/probe/test_steam_play.m -framework Foundation -o /tmp/t && CFFIXED_USER_HOME=$(mktemp -d) /tmp/t` (expect `steam play ok`; the scratch home skips the patch table, which only matches the Steam build MacShack pins, not a Mac's newer one) |
| A Steam library on an external drive for MacShack's Steam, on a made-up one: which games it gets and why others not, MacShack's own library with its links and manifests, each game's tool, a drive that is missing, hangs, comes back elsewhere or drops out while Steam runs, the guard: nothing on the drive changes, updates and new games where the player allows them (on a small disk image), Steam's request to set space aside refused there, and every call this Mac's Steam changes files with is covered | `clang -fobjc-arc -Ihost host/ShackSteamDrive.m host/ShackSteamPlay.m host/vendor/fishhook.c host/probe/test_steam_drive.m -framework Foundation -o /tmp/t && /tmp/t` (expect `steam drive ok`) |
| MacShack's and MacShack Play's bundle ids, App Group and links, also as SideStore and AltStore rename them (`host/ShackPlay.h`) | `clang -fobjc-arc -Ihost host/probe/test_play_names.m -framework Foundation -o /tmp/t && /tmp/t` (expect `play names ok`) |
| MacShack and MacShack Play's Mach bridge | `clang -fobjc-arc -Ihost host/ShackPlayMach.m host/probe/test_play_mach.m -framework Foundation -o /tmp/t && /tmp/t` (expect `play mach ok`) |
| The silence that keeps MacShack and MacShack Play running in the background: on again after a call, Siri or other sound hardware | `M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Ihost host/ShackSilence.m host/probe/test_silence.m -framework Foundation -framework AVFAudio -o /tmp/t && /tmp/t` (expect `silence ok`) |
| What opens Steam's menu: View+Menu on a controller and Shift+Tab, once both are let go; not one button, two players' pads or the on-screen pad | `M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Ihost host/ShackGuide.m host/probe/test_steam_combos.m -framework Foundation -framework GameController -o /tmp/t && /tmp/t` |
| A game's sound goes on when a monitor or AirPods go or come and after a call: Madeira's engine and every way a Mac game plays (unit, queue, graph, OpenAL), and never more frames than the game's buffer | `M=$(xcrun --sdk macosx --show-sdk-path); C="clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -framework Foundation -framework AVFAudio -framework AudioToolbox"; $C -dynamiclib shims/AudioToolbox/ShackAudioToolbox.m -o /tmp/t.dylib && $C -Iplay play/PlaySound.m host/probe/test_sound_follows.m -o /tmp/t && /tmp/t /tmp/t.dylib` (expect `sound follows ok`) |
| MacShack goes on behind another app while Steam runs in it, and only then: silence on when it leaves the front, off when it is back or Steam quit | `M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Ihost host/ShackPlay.m host/probe/test_steam_stays.m -framework Foundation -framework UIKit -o /tmp/t && /tmp/t` (expect `steam stays ok`) |
| MacShack Play's record of switches to Steam's menu and back: each step, a main thread that stands still, a Play that iOS stopped | `M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Iplay play/PlaySwitches.m host/probe/test_play_switches.m -framework Foundation -framework UIKit -o /tmp/t && /tmp/t` (about 15 s; expect `play switches ok`) |
| Steam's popen answers (lsof, ps for Steam's Stop) | `clang shims/SteamClient/SteamProcess.c host/probe/test_steam_process.c -o /tmp/t && /tmp/t` (expect `steam process ok`) |
| The engine's own folder and executable path in Play | header of `host/probe/test_engine_bundle.m` (expect `engine bundle ok`) |
| Madeira's engine has every symbol Play uses, calls iOS where Play stands in between, and brings the Visual C++ runtime MacShack registers; the kit's D3DMetal makes its command lists as Play expects | `sh host/probe/test_engine_symbols.sh <Madeira-0.3.23.ipa>`, and once more with `windows-kit/build/kit/d3dmetal/Madeira` for a new kit (expect `engine symbols ok`) |
| A Windows game's default screen, a game's screen on a TV or monitor, the size a Unity game is asked for when its screen isn't the last one, launch-option settings, and the ones MacShack adds for a game on an external drive (less video memory, and still less once the drive was lost) and one that begins with 48 GB of address space, as Unreal Engine 5.8 and later do, with the 8 GB its engine then does without (`play/PlayOptions.m`) | `clang -fobjc-arc -Iplay -Ihost play/PlayOptions.m host/probe/test_play_options.m -framework Foundation -framework CoreGraphics -o /tmp/t && /tmp/t` (expect `play options ok`) |
| Direct3D 12 command lists on Apple's D3DMetal: smaller areas of addresses than it asks for, given back whole (`play/PlayD3DMetal.m`) | header of `host/probe/test_play_d3dmetal.m`, with its stand-in and, on macOS 27 with CrossOver, with the real D3DMetal (expect `play d3dmetal ok`) |
| Steam's Compatibility page shown, with MacShack Play's panel, and Resume in Steam's game menu, on the pinned client's script | header of `host/probe/test_steam_web.m` (expect `steam web ok`) |
| What Steam says of an achievement, written to `Documents/Logs/achievements.log`, on the pinned client's script (needs Node) | header of `host/probe/test_steam_achievements.m` (expect `steam achievements ok`) |
| MacShack Play's achievement cards from what MacShack leaves of it: order, several at once, an earlier game's, picture addresses, odd text, and its corner and style from Settings (Mac, no network) | header of `host/probe/test_achievement_cards.swift` (expect `achievement cards ok`) |
| The panel's settings as launch-option tokens | `node host/probe/test_compat_panel.js` (expect `compat panel ok`) |
| A hardware keyboard's keys as Windows virtual keys | `clang play/PlayKeys.c host/probe/test_play_keys.m -framework Foundation -o /tmp/t && /tmp/t` (expect `play keys ok`) |
| Madeira's app executable made a library that dyld loads (iOS simulator) | header of `host/probe/test_engine_library.m` (expect `engine library ok`) |
| Steam Play patch sites for another Steam build (needs capstone) | `python3 prep/steam-onehost/steamplay_sites.py <steamclient.dylib>`, then update `kSites` in `host/ShackSteamPlay.m` |
| The Windows kit zip (maintainers) | `windows-kit/release.sh` (see [windows-kit/README.md](windows-kit/README.md)), then pin the printed sha256 in `host/WindowsKit.swift` |
| On the device | launch with `--play-steam-wine` (expect `PASS` in `Documents/Logs/play-run.txt`) or `--play-run cube-x64.exe` |

### Heroic

| Check | Command |
|---|---|
| Node as a guest: nodejs.org's `node` run in this process; its exit ends Node only | header of `host/probe/test_node_guest.m` (expect `node guest ok (status 3)`, then `node guest ok (status 5)`) |
| Heroic's host: the channel with a fake Node, host calls (disk.space too), store tools with a fake runner (and free space in their env), kill, protocol, the end; a game a tool starts (one at a time, kill quits it, a kill before it is marked keeps it from starting), game.start and game.quit, Play's query for a Windows game (its engine and an Epic game's install folder too), Epic's exchange code and account (id, display name) masked in the tools' log, the host's Amazon file (a 0600 file, values masked) and Play's run link and query and MacShack Play's report (Wine's `+seh` `code=` lines kept), `MACSHACK_PLAY_D3DM` for Node only with the D3DMetal engine | `clang -fobjc-arc -Ihost host/ShackHeroic.m host/probe/test_heroic_channel.m -framework Foundation -framework Security -o /tmp/t && /tmp/t` (expect `heroic channel ok`) |
| MacShack Play's setup steps for Heroic's games: macshack-setup.json to engine requests, the cmd script, the results written back, reading the host's Amazon file and writing and clearing the registry values (the folders' Windows paths, the file deleted, the note); dead links of an earlier engine removed from a prefix. And for Local Games: where a point of the picture is on the Windows screen, which window has the 3D picture, whether there is one, and which window stays black | `clang -fobjc-arc -Iplay -Ihost play/PlaySetup.m host/probe/test_play_setup.m -framework Foundation -o /tmp/t && /tmp/t` (expect `play setup ok`) |
| The launch note for Mac games a store starts (Steam's and Heroic's): MacShack's options, the tile's settings, the known fix, no Steam key in Heroic's | `clang -fobjc-arc -Ihost host/ShackMacLaunchNote.m host/probe/test_mac_launch_note.m -framework Foundation -o /tmp/t && /tmp/t` (expect `mac launch note ok`) |
| The Heroic kit: its stand-ins, the zip, its start (an iPhone's 80% zoom too) and a GOG and Epic Windows and Mac launch against a fake host, with and without the D3DMetal engine | `heroic-kit/test_shell.sh`, then `heroic-kit/test_build.sh` (expect `heroic kit start ok`, `heroic kit launch ok`, `heroic kit build ok`) |
| The kit's Python (Python 3.14 or later, for `compression.zstd`: a 3.14+ `python3` first on `PATH`, such as Homebrew's, not macOS's own): the store tools' run on threads (legendary's shared-memory cap, a call's segments released, a call waiting for its game), the stand-ins, the Mac Epic and Amazon checks' masking (Amazon's name and entitlement id too, quoted forms with escapes) (its rules compared with `host/ShackMask.h`) | `heroic-kit/python/fetch_tools.sh`, then `cd heroic-kit/python && python3 -I -m unittest discover -s tests` (expect `OK`) |
| The embedded Python (`host/ShackPython.m`) against Homebrew's Python framework: the kit's `macshack_run` started once, gogdl run, a cancel, `host_start_game`, HOME given to calls only | header of `host/probe/test_python.m` (expect `python ok gogdl 1.4.1`; its header has the iOS simulator variant) |
| Heroic's screens (`host/HeroicView.swift`) against a built kit in the iOS simulator, with a stand-in for Node: the page's bridge and preload, invokes, electron-store, a `<webview>`, `session.clear`, page zoom and the host-call dialogs | header of `host/probe/test_heroic_view.swift`, after `heroic-kit/build.sh` (expect `heroic view ok` in `Documents/heroic-view.txt`) |
| pycryptodomex built for iOS (legendary's AES): arm64 iOS libraries, its loader patch finding them as the app's frameworks, AES-GCM on the Mac | `prep/python/fetch_pycryptodomex.sh`, then `prep/python/test_pycryptodomex_ios.sh` (expect `pycryptodomex ios ok`) |
| Epic on the Mac with your own test sign-in: legendary lists your library, a download is stopped, resumed and recorded as installed, and its launch reaches the host with Epic's exchange code | `heroic-kit/epic_test_signin.sh` once, then `heroic-kit/test_epic_mac.sh <app>` (expect `epic mac ok`; with no app it lists your games) |
| Amazon on the Mac with your own test sign-in, made once in your own browser (the address and code are never shown) | `heroic-kit/amazon_test_signin.sh` (expect `Done: Amazon test sign-in saved.`) |
| Amazon on the Mac: nile syncs and lists your library, a download is stopped, resumed and recorded as installed, and its launch reaches the host with the five Amazon variables | `heroic-kit/test_amazon_mac.sh <id>` (expect `amazon mac ok`; with no id it lists your games; without the sign-in it skips) |
| The kit zip (maintainers) | `heroic-kit/build.sh` from a committed tree (SOURCE names its git tree id), then pin the printed sha256 in `host/HeroicKit.swift`, commit, and upload `build/heroic-kit/heroic-kit-<N>.zip` to a release `heroic-kit-<N>` tagged at the commit that holds that tree (the one that gets pushed) |
| On the device | launch with `--heroic` (Heroic at start, from the set-up kit). An unreleased kit is taken from `Library/Caches/HeroicSetup` once `host/HeroicKit.swift` pins its sha256 |

Heroic's pre-launch setup steps for a game (GOG install scripts, registry keys, Epic's `reg add`) reach `macshack-setup.json`
but cannot run yet: Madeira (0.3.23) has no x86_64 `cmd.exe` (see `play/MacShackPlay.m`), so Play marks them failed and
starts the game. Don't document them as working.

## Rules for changes

- **Game-specific patches are a last resort** (none at the moment). They live in `prep/patch_<game>_*.py`, verify the
  original bytes before writing and are idempotent. Check: copy the Mac original to a scratch path, run the script
  twice, and expect `patched N site(s)`, then `already patched`.
- **Fix shims, not games.** A shim that fakes a system object must expose exactly the real object's properties and side
  effects (run loop sources, initial values): games probe them and trust the answer.
- **Keep changes to other projects' code as patches.** They live under `prep/` (`prep/aarchx/macshack.patch`,
  `prep/zsign-*.patch`, `prep/unity-mono/dualmap.patch`, `heroic-kit/patches/heroic/`), applied to the pinned upstream source, never as commits
  inside `vendor/*`. Mark each AArchX change `MacShack:`.
- **`windows-kit/` is GPL-3.0 and stays separate.** Nothing in it is compiled into MacShack or MacShack Play; the
  device downloads its release zip. Changes to NotProton's code are patches there
  (`windows-kit/lsteamclient/macshack-unixlib.patch`). Changing `windows-kit/` means a new kit release (`KIT_VERSION`
  + 1) and its sha256 pinned in `host/WindowsKit.swift`. Valve's Windows files are never committed or put in the kit.
- **`heroic-kit/` is GPL-3.0 and stays separate.** Nothing in it is compiled into MacShack or MacShack Play; the device
  downloads its release zip. Changes to Heroic's code are patches there (`heroic-kit/patches/heroic/`). Any change under
  `heroic-kit/` (comments and its README too) changes the git tree id its zip's SOURCE names, so it means a new kit
  release (`KIT_VERSION` + 1, or a rebuild before the first push) and its sha256 pinned in `host/HeroicKit.swift`.
- When a game's state changes, update the list in [docs/compat-status.md](docs/compat-status.md) and its note in
  [docs/compat-notes.md](docs/compat-notes.md), with the date.
- One commit per finding; the message says what broke and why the change fixes it.
- No game content in the repository, ever.

## Debugging a game

See [docs/compat-playbook.md](docs/compat-playbook.md): where the logs are, a symptom-to-cause triage table, launch
arguments, and the bring-up method for native and Intel games.
