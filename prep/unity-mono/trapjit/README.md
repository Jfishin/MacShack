# Mac check for host/ShackTrapJIT.c (stock Mono, no rebuild; .NET's CoreCLR)

`harness.c` (DYLD_INSERT_LIBRARIES) sets up the phone's memory model around the host's real `ShackTrapJIT.c`: a
dual-mapped pool in `SHACK_JIT_POOL`, executable mmaps served from it, execute permission dropped everywhere else
(`mprotect` succeeds without it, as on the phone), SIGBUS/SIGSEGV kept first (as `shack_fault` does). TrapJIT is its own
library so the harness's rules reach its calls too. `embed.c` runs an .exe on a game's shipped `libmonobdwgc-2.0.dylib`
the way Unity embeds it.

```bash
clang -arch arm64 -O2 -Ihost -dynamiclib host/ShackTrapJIT.c host/vendor/fishhook.c -install_name /tmp/libtrap.dylib -o /tmp/libtrap.dylib
clang -arch arm64 -O2 -Ihost -dynamiclib prep/unity-mono/trapjit/harness.c /tmp/libtrap.dylib -o /tmp/tj.dylib
clang -arch arm64 -O2 prep/unity-mono/trapjit/embed.c -o /tmp/embed
mcs -out:/tmp/bench.exe prep/unity-mono/trapjit/bench.cs; mcs -out:/tmp/stress.exe prep/unity-mono/trapjit/stress.cs
# <mbe> = a dir with lib/libmono-native.dylib (symlink to the game's Frameworks copy) and etc -> <Game>/Contents/MonoBleedingEdge/etc
DYLD_INSERT_LIBRARIES=/tmp/tj.dylib /tmp/embed <Game>/Contents/Frameworks/libmonobdwgc-2.0.dylib \
  <Game>/Contents/Resources/Data/Managed <mbe> /tmp/stress.exe        # expect: stress ok 40038350616
# A MonoKickstart game (Mono linked into <Game>.bin.osx), the game itself:
cd <Game>.app/Contents/MacOS && DYLD_INSERT_LIBRARIES=/tmp/tj.dylib ./<Game>.bin.osx   # expect: [ShackTrapJIT] stock Mono ...
```
Run `embed` and the game directly, not through /bin/sh or perl (SIP strips DYLD_* from them; perl can set it again in
`$ENV` before `exec`). `bench.exe <assemblies…>` JITs every method. The stress test needs `System.Linq.Expressions`,
which some Unity builds strip (Last Moon's: TypeLoadException); Hollow Knight's Managed has it.

2026-09-27, Slots & Daggers' Mono `3ac25215`: stress ok; bench 54,541 methods 1.35 s native vs 2.8 s trapped
(~13 traps per method, ~2 us each; the generated code is identical). Found on the way: Unity passes `MAP_JIT` on every
mono_valloc (data too), so only `PROT_EXEC` maps go to the pool, or hazard pointers trap 400k times; the replay must
not use `stlr` for unaligned stores (alignment fault). Device: Slots & Daggers (~42 fps) and Death Must Die (~55 fps,
Unity 2021.3.11) played on their own runtimes.

2026-10-28, Terraria 1.4.5.8 (MonoKickstart, mainline Mono 6.13 in `Terraria.bin.osx`, arm64): title screen with the
pool as the only executable memory (22 MB used after 35 s). Before TrapJIT knew `*.bin.osx`, the strict harness stopped
it at its first compiled method (`runtime_invoke_void`); the old harness let Mono `mprotect` its own pages executable.
Hollow Knight's Mono: stress ok with the strict harness.

2026-11-14, Dungeon Munchies 2 (.NET 10 single-file, CoreCLR in `App1`, arm64): title screen under the harness with a
1 GB pool, the game itself:
```bash
cd "<Game>.app/Contents/MacOS" && SteamAppId=<id> TJ_POOL_MB=1024 DYLD_INSERT_LIBRARIES=/tmp/tj.dylib ./App1
# expect: [ShackTrapJIT] .NET (CoreCLR): code stores into the 1024 MB pool ...   (SteamAppId: else it restarts through Steam)
```
Found on the way: CoreCLR reserves its code range in one piece, 1 GB of `MAP_JIT` without access, after trying sizes
near itself with an address hint (a smaller pool: "Failed to create CoreCLR, HRESULT: 0x80070008"). It keeps data in
that range too: assemblies' files mapped with `MAP_FIXED`, loader heaps and each stub page's data page, made
read-write with `mprotect`. Left as pool pages, compiled code's own writes to them fault, and CoreCLR's Mach exception
handler turns those into managed exceptions before any signal (it does pass on faults from its C++ code, which is how
the code pages' stores still reach the replay). So a data page is made writable where it is and leaves the pool (a mapped
file's bytes are read into it); nothing is mapped over the pool, which the phone may not allow. Slots & Daggers'
kind of check for Mono, rerun after the change: SNØ (Unity, stock Mono) starts and plays under the harness.

On the iPad the same day: iOS refuses to map anything over the debugger-prepared pool (`mmap(MAP_FIXED)` there, of a
file or anonymous: "Permission denied"), which is why data pages are made in place, and with that the game starts and
draws. To run it from the Mac: `xcrun devicectl device process launch --device <id> --terminate-existing <bundle id>
-- --steam-run -applaunch <appid>`, then copy `Documents/Logs` off (the game's log is mirrored when it ends).
