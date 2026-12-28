#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// A Windows game's screen when nothing chose one: the device screen's landscape shape at about 1280x720's pixel count,
// both sides multiples of 8 (the rule Madeira 0.2.0's app uses). `screenPoints`: the screen's size in points, either way up.
// `windows`: a game that may run in a window (Local Games) gets 1500x1000's: the engine doesn't show a plain window as large
// as the screen, and what hangs over the screen's edges can't be tapped. Then one of 1366x768 fits on every device.
CGSize ShackPlayDefaultScreen(CGSize screenPoints, BOOL windows);

// The same on a TV or monitor of `display` pixels, so the picture fills it: its shape at about `pixels` pixels, never more than
// it has. `chosen`: the size the player chose, zero for none. One of the device's own shape (`device`, in points) means "the
// whole screen" and becomes the display's shape with as many pixels; any other stays.
CGSize ShackPlayDisplayScreen(CGSize display, CGSize device, CGSize chosen, double pixels);
// `pixels` for a game with no size chosen: the screen's own, 1440 lines at most.
double ShackPlayDisplayPixels(CGSize display);

// A Unity game keeps the resolution of its last run, and on a screen of another shape draws that one with black bars. So when
// `screen` ("WxH") isn't the one of its last run, which `folder` (the game's data folder) remembers, its arguments ask for this
// one; else, and for any other program, they stay as they are: what the player picked in the game holds on the same screen.
// `usual`: the screen it had before there was anything to remember.
NSString *_Nullable ShackPlayUnityArguments(NSString *exe, NSString *_Nullable arguments, NSString *screen, NSString *usual, NSString *folder);
// The game has run on it, long enough to have saved it.
void ShackPlayRememberScreen(NSString *screen, NSString *folder);

// A Steam game's settings: the KEY=VALUE tokens of its launch options (NotProton's store; Properties > Compatibility
// writes them, host/steam-compat-panel.js), space-separated, as MacShack lifted them from the tool's arguments.
// MacShack's own become the engine request: MACSHACK_SCREEN=WxH -> screen, MACSHACK_SCALING=fill|stretch -> scaling,
// MACSHACK_FPS=30|40|60|max|uncapped -> fpsMode (Madeira's 3, 4, 1, 0, 2). MACSHACK_SYNC=
// madsync|wine, MACSHACK_BIGRESERVE=1, MACSHACK_NVIDIA=1 and MACSHACK_OLDNVIDIA=1 become what Madeira's app sets for the same switches: lines
// in a per-game madeira.cfg at `configPath` (named in MADEIRA_CFG_GAME; removed when there are none) and environment.
// MACSHACK_BIGBLOCK=1 (0: never) keeps 48 GB of address space free in one piece for the game (ShackPlayOptionsFor).
// MACSHACK_VRAM=512...8192: the MB of video memory the game is told it may use (Madeira's vram-mb; 3251 on a 16 GB iPad).
// MACSHACK_SWAP=1024...16384: the MB of a file on the device (ShackPlaySwapFile) that holds the game's big blocks of memory, which iOS can
// then write out when memory runs low (Madeira's swap-mb with swap-mode 2). It can cost speed, and did not keep an external drive connected
// under Onimusha: Way of the Sword (2 GB in the file, still 8 GB in memory, iPad, 2026-12-28): only by choice.
// D3DM_ENABLE_METALFX=1 counts only on the D3DMetal engine (MACSHACK_ENGINE, set before).
// Every other token is the engine's own variable, handed to `set` as it is. A value MacShack does not know is ignored.
void ShackPlayApplyOptions(NSString *_Nullable tokens, NSMutableDictionary *request, NSString *_Nullable configPath,
                           void (*set)(const char *name, const char *value));

// `options`, a game's settings as above, and before them what the program `exe` needs and they don't say:
// MACSHACK_BIGBLOCK=1 for a game made with Unreal Engine 5.8 or later, by the memory allocator's name in its program (read
// through once), and for any game that the engine has refused such a block, by its log `log` (nil: only by the program). `folder`
// is the game's data folder (pfx in it), which remembers that. `say` gets a line for Play's report when there is something to say.
NSString *_Nullable ShackPlayOptionsFor(NSString *exe, NSString *_Nullable options, NSString *folder, NSString *_Nullable log, void (^say)(NSString *line));

// `options` of a game on an external drive: 2048 MB of video memory, unless they name another size. iPadOS reads the drive
// through a small process of its own (UVFSService), ends that when memory runs low, and the drive is gone until it is plugged in
// again (iPad, 12-26 and 12-27, with Elta at 7 GB, 3.2 of them graphics). A game on the device has no such process to lose.
// `folder` is the game's data folder: 1024 once the drive was lost while it ran, which ShackPlayDriveDropped writes down there
// (NO: it did already, or there is no such folder).
NSString *ShackPlayDriveOptions(NSString *_Nullable options, NSString *_Nullable folder);
BOOL ShackPlayDriveDropped(NSString *_Nullable folder);
NSString *ShackPlaySwapFile(void);
// The file's size in MB: `wanted`, or less so that 10 GB of the device's `available` MB stay free. 0: no room for one.
size_t ShackPlaySwapMB(size_t wanted, size_t available);

// mmap for Madeira's engine under a game that needs every address (MACSHACK_BIGBLOCK). At its start the engine keeps 8 GB
// without access for a web browser's JavaScript engine: those it is refused. Every other request goes to iOS as it is.
void *ShackPlayEngineMap(void *_Nullable at, size_t size, int protection, int flags, int file, off_t offset);

// The engine's code pool in MB: `wanted`, or what `held` MB allow (MadeiraEngine.m): 32 less, for what else is mapped meanwhile.
size_t ShackPlayPoolMB(size_t wanted, size_t held);
// Less than the whole 896 MB: Elta Demo filled the 800 it got, and Windows' network DLLs did not load (iPad, 12-27). Play is
// then worth a second start, which finds another layout.
BOOL ShackPlayPoolIsShort(size_t held);
// Whether the space held leaves 512 MB for the pool beside a program that loads only at `image`.
BOOL ShackPlayPoolFitsBeside(uintptr_t held, size_t heldSize, uintptr_t image, size_t imageSize);
// The pool's MB beside such a program: 512, or for a big one (ShackPlayImageIsBig) up to 896 of what is free from `held` to `image`.
size_t ShackPlayPoolBesideMB(uintptr_t held, uintptr_t image, size_t imageSize);
BOOL ShackPlayImageIsBig(size_t imageSize);

NS_ASSUME_NONNULL_END
