#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

// A Windows game's screen when nothing chose one: the device screen's landscape shape at about 1280x720's pixel count,
// both sides multiples of 8 (the rule Madeira 0.2.0's app uses). `screenPoints`: the screen's size in points, either way up.
// `windows`: a game that may run in a window (Local Games) gets 1500x1000's: the engine doesn't show a plain window as large
// as the screen, and what hangs over the screen's edges can't be tapped. Then one of 1366x768 fits on every device.
CGSize ShackPlayDefaultScreen(CGSize screenPoints, BOOL windows);

// A Steam game's settings: the KEY=VALUE tokens of its launch options (NotProton's store; Properties > Compatibility
// writes them, host/steam-compat-panel.js), space-separated, as MacShack lifted them from the tool's arguments.
// MacShack's own become the engine request: MACSHACK_SCREEN=WxH -> screen, MACSHACK_SCALING=fill|stretch -> scaling,
// MACSHACK_FPS=30|40|60|max|uncapped -> fpsMode (Madeira's 3, 4, 1, 0, 2). MACSHACK_SYNC=
// madsync|wine, MACSHACK_BIGRESERVE=1 and MACSHACK_NVIDIA=1 become what Madeira's app sets for the same switches: lines
// in a per-game madeira.cfg at `configPath` (named in MADEIRA_CFG_GAME; removed when there are none) and environment.
// MACSHACK_BIGBLOCK=1 (0: never) keeps 48 GB of address space free in one piece for the game (ShackPlayOptionsFor).
// Every other token is the engine's own variable, handed to `set` as it is. A value MacShack does not know is ignored.
void ShackPlayApplyOptions(NSString *_Nullable tokens, NSMutableDictionary *request, NSString *_Nullable configPath,
                           void (*set)(const char *name, const char *value));

// `options`, a game's settings as above, and before them what the program `exe` needs and they don't say:
// MACSHACK_BIGBLOCK=1 for a game made with Unreal Engine 5.8 or later. Reads that game's program through once.
NSString *_Nullable ShackPlayOptionsFor(NSString *exe, NSString *_Nullable options);

NS_ASSUME_NONNULL_END
