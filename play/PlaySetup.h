#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// A Heroic game's setup steps in MacShack Play. Heroic runs some commands through Wine before a game's first launch
// (GOG's redistributables and the game's own installer steps, registry keys); MacShack has no Wine outside Play, so the
// kit queues them in <compat>/macshack-setup.json (heroic-kit/shell/wine.ts) as {argv, env, cwd} with unix paths, and
// Play runs them in the game's prefix right before the game, in order, in the same engine start (the engine loads once
// per Play process): one cmd script, then the game.

// The steps not yet tried (no "done"), as engine requests in order. Each has prefix and entry (its index in the file).
// A program: run (its Windows path), args (the rest as a Windows command line), dir (its working folder, when it maps).
// `reg add <key> [/v name | /ve] [/t type] [/d data] [/f] [/reg:32|64]`: reg, the same as .reg text (Madeira ships
// regedit but no reg.exe), and run regedit. Unix paths, as argv[0], whole arguments, cwd, or a Z:\ path after an
// argument's =, become Windows paths through `links`: pairs of unix folder and the Windows folder it is reached as,
// tried in order (Wine cannot open the App Group's folders through Z:). Heroic's Wine environment is not carried: it
// describes Heroic's Wine, not Play's. A step that does not map has failed (error, no run). A step that runs one of
// GOG's redistributables (under Heroic's tools/redist/gog) is skipped (skip, no run), as the kit no longer queues them.
NSArray<NSDictionary *> *PlaySetupRequests(NSString *setupPath, NSString *prefix, NSArray<NSArray<NSString *> *> *links);

// The cmd script for `requests`, then the game: each step from its folder, its exit status into
// <statusDir>\status-<entry>.txt, then started.txt, then the game (gameCommand, a whole command line) from gameDir.
// Before a step the script writes <statusDir>\begun-<entry>.txt, so a step that ends the whole session (the engine runs
// every Windows program of a launch in one process) is told from one never reached. The script keeps its own log,
// <statusDir>\setup-log.txt (PlaySetupLogName): writeFile gets it first with each step's command line, as cmd cannot
// echo every command line safely, then the script appends that it runs, each step's output, cmd's errors and exit status,
// and the game's start and end; Play copies it into its report. Registry steps' text goes into
// <statusDir>\setup-<entry>.reg (writeFile gets the Windows name and the bytes). CRLF lines.
extern NSString *const PlaySetupLogName;
NSString *PlaySetupScript(NSArray<NSDictionary *> *requests, NSString *statusDir, NSString *gameDir, NSString *gameCommand,
                          void (^writeFile)(NSString *windowsName, NSData *bytes));

// Writes the results back: a step that exited 0 or was skipped leaves the file; every other step of the attempt stays
// with "done": false and is not tried again (Heroic's own retry, a new install, writes it anew): one that failed, one
// that began (`began`, may be nil) and whose session ended during it, and one never reached. Whatever kept the script
// from a step would keep the game from starting at every launch, and the game must start. statusFor gives a step's
// exit status, or nil. So a setup whose steps all worked leaves []. Returns a line for Play's log per step.
NSString *PlaySetupRecord(NSString *setupPath, NSArray<NSDictionary *> *requests, NSNumber *_Nullable (^statusFor)(NSDictionary *request),
                          BOOL (^_Nullable began)(NSDictionary *request));

// The engine's wait for a game's first frame (120 s, play/MadeiraEngine.m) counts from *clock. While a launch's setup
// steps run (`waitFor`, their started.txt, is not there yet) the clock moves along to now: a silent installer draws
// nothing, and a slow one under translation can take minutes. nil (Steam Play, Local Games, a Heroic launch with no
// steps): the clock stays where it started, as before. YES once 120 s have passed on it.
BOOL PlayFirstFrameOverdue(CFAbsoluteTime now, CFAbsoluteTime *clock, NSString *_Nullable waitFor);

// A point of the program's picture (0...1 from its top left) as a pixel of the Windows screen: in `shown`, the part of the
// screen that the picture is, and always on the screen.
CGPoint PlayScreenPoint(double x, double y, CGRect shown, CGSize screen);

// A window of the program, as the engine lists them (Madeira's Winios.h: struct winios_census_window).
struct PlayWindow {
    unsigned long long hwnd;
    int x, y, w, h;
    unsigned process, painted;   // how often it painted
    unsigned char visible, metal, shownOnce, restored, caption;   // metal: a 3D picture is presented into it
    char program[264];
};
_Static_assert(sizeof(struct PlayWindow) == 304, "winios_census_window layout");

// What one look at them leaves for the next; all zero at the start.
struct PlayWindows {
    unsigned long long shown[64], game;   // those on screen in the order they came; the one with the 3D picture
    int count;
    CFAbsoluteTime since;   // the first frame of that picture
    BOOL away;              // the plain windows are to be off the picture: only launchers left open, no message box
    BOOL flat;              // no 3D picture yet, or none any more: only plain windows, if any
    unsigned painted;       // PlayUnshownWindow's: how often the windows as large as the screen had painted
};

// Looks at them (64 at most; `swapchain`: some window has one, be it a child window, which is not in the list; `drew`: the
// picture, of size `picture`, went on since the last look) and returns the window that is the game's though the engine does
// not know it, or 0. The engine draws every window but that one over the picture.
unsigned long long PlayLookAtWindows(struct PlayWindows *known, const struct PlayWindow *_Nullable windows, int count,
                                     BOOL swapchain, BOOL drew, CGSize picture, CFAbsoluteTime now);

// Whether one of them covers the Windows screen and none that does painted since the last look: without 3D the engine takes
// no picture from such a window (Madeira 0.3.4's winios_CreateWindowSurface), so it stays black. Of a window larger than the
// screen the engine takes the part on it, and it rounds out to multiples of 128 (win32u's get_surface_rect). A window that was
// smaller before keeps the count of what it painted then.
BOOL PlayUnshownWindow(struct PlayWindows *known, const struct PlayWindow *_Nullable windows, int count, CGSize screen);

// The variables nile sets when it starts an Amazon game (FUEL_DIR, AMAZON_GAMES_SDK_PATH, AMAZON_GAMES_FUEL_ENTITLEMENT_ID,
// AMAZON_GAMES_FUEL_PRODUCT_SKU, AMAZON_GAMES_FUEL_DISPLAY_NAME) for the game's Wine process. The host writes them to a file (<compat>/macshack-amazon.json, mode 0600)
// rather than into the launch URL, so the account's display name and entitlement id stay out of every log; Play reads
// the file, sets what it holds, and deletes it. Values are never logged. Returns only those five keys with string
// values. FUEL_DIR and AMAZON_GAMES_SDK_PATH are unix paths and become Windows paths through `links` (as for setup
// steps); one that maps nowhere is left out and counted in *leftOut (may be NULL). A missing or unparsable file, or one
// that is not an object, gives an empty dictionary.
NSDictionary<NSString *, NSString *> *PlayAmazonEnvironment(NSString *path, NSArray<NSArray<NSString *> *> *links, NSUInteger *_Nullable leftOut);

// FUEL_DIR's parent folder (nile's .../SDK/Amazon Games Services) from the file, when it is inside `home`; nil when the
// file has no string FUEL_DIR or it is elsewhere (Play then links nothing and leaves the folder keys out).
NSString *_Nullable PlayAmazonFuelParent(NSString *path, NSString *home);

// The five names, in one place.
NSArray<NSString *> *PlayAmazonKeys(void);

// Sets or clears variables for the game's Windows process in the prefix's registry (HKCU\Environment, <prefix>/user.reg),
// as the engine filters the Unix environment. Removes every "NAME"= line of `names` (compared case-insensitively, as Wine
// does) inside an [Environment] section (other keys' same-named lines stay), then, when `values` is not empty, appends an
// [Environment] section with one escaped REG_SZ line per value (Wine merges a repeated key and keeps the last). A missing
// user.reg is created with Wine's header when there are values, and left alone when there are none; so is one with nothing
// to remove (it is not rewritten). The write is atomic and keeps the file's permissions.
// Returns nil on success, or a short error that holds no values.
NSString *_Nullable PlayRegistryEnvironment(NSString *prefix, NSArray<NSString *> *names, NSDictionary<NSString *, NSString *> *_Nullable values);

// Removes a prefix's links into MacShack's Windows engine that lead nowhere, and returns how many. The engine links its
// files into the prefix at every start under the names it ships; Madeira 0.3.4 renamed some to lower case, and in a
// prefix from 0.2.0 the old WLDAP32.dll link, now dead, was found before the new wldap32.dll (Queen's Domain: c0000135).
// Real files, live links and links elsewhere stay.
NSUInteger PlayRemoveDeadEngineLinks(NSString *prefix);

NS_ASSUME_NONNULL_END
