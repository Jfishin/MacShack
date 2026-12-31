#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <CoreGraphics/CoreGraphics.h>
#if TARGET_OS_IPHONE
#import <os/proc.h>
#endif

NS_ASSUME_NONNULL_BEGIN

// MacShack Play (docs/windows-games.md). MacShack and the Play app share the
// App Group group.<MacShack's bundle id>; MacShack registers a Mach service named inside it (the sandbox allows
// `<group>.*` names), Play looks it up and says hello, and the reply carries a session port Play then uses: a port right
// crossing between two apps, as Steam's ipcserver port will.

typedef struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
    mach_msg_port_descriptor_t port;   // the hello reply's session port; null otherwise
    int32_t kind;                      // ShackPlayHello / Ping / JIT
    int32_t pid;                       // the sender's
    uint64_t value;                    // echoed back unless the handler sets it
} ShackPlayMessage;

// Ping replies carry ShackPlayQuit in `value` when Steam asked the game to stop (it wins), else ShackPlayJITFailed when
// MacShack's JIT extension failed for this program's Play process; JIT's reply carries ShackPlayJITByHand when there is no
// pairing file to start it with (the player starts JIT in StikDebug); Exited carries the exit status.
// SteamIPC's reply carries a send right to MacShack's Steam ipcserver (com.valvesoftware.steam.ipctool), or null; Pads's
// one to the page of memory Play writes its pads' state to, for Steam Input (ShackPadLink.h), or null.
enum { ShackPlayHello = 1, ShackPlayPing = 2, ShackPlayJIT = 3, ShackPlayExited = 4, ShackPlaySteamIPC = 5, ShackPlayPads = 6 };
enum { ShackPlayQuit = 1, ShackPlayJITFailed = 2, ShackPlayJITByHand = 3 };
// An Exited status: start this program once more, in a new Play (its address space came out short, MadeiraEngine.m). Not its end.
enum { ShackPlayAgain = -3 };
// The process Steam sees for whatever runs in MacShack Play (MacShack's stand-in pid; Play's Steam images report it too).
enum { ShackPlaySteamPid = 1000003 };

// MacShack: registers `name` and answers each request on `queue`; `handle` may change the reply (kind, pid and value
// preset; a port right in `port`, name and disposition). A hello's reply carries the session port (ponytail: one for every client, one Play at a time); `gone`
// (optional, on `queue`) runs when every client's session right is gone: MacShack Play's process ended, however it
// ended. Returns the bootstrap result (0 = registered).
kern_return_t ShackPlayServe(const char *name, dispatch_queue_t queue,
                             void (^handle)(const ShackPlayMessage *request, ShackPlayMessage *reply),
                             void (^_Nullable gone)(void));
// Play: looks `name` up and says hello; on success *session is MacShack's session port (a send right).
kern_return_t ShackPlayConnect(const char *name, mach_port_t *session);
// One request and its reply, each leg within timeoutMs. MACH_SEND_INVALID_DEST: the server is gone;
// MACH_RCV_TIMED_OUT: it did not answer (suspended or busy).
kern_return_t ShackPlayCall(mach_port_t port, int32_t kind, uint64_t value, int timeoutMs, ShackPlayMessage *reply);
const char *ShackPlayError(kern_return_t kr);   // bootstrap and Mach codes as text

// A Windows game's screen of the device's own shape: `screenPoints` (either way up) as landscape at about `pixels`
// pixels, both sides multiples of 8 (the rule Madeira 0.2.0's app uses). Play's default (PlayOptions.m) and the sizes
// Properties > Compatibility offers (ShackSteamWeb.m).
static inline CGSize ShackPlayScreenAt(CGSize screenPoints, double pixels) {
    double aspect = MAX(screenPoints.width, screenPoints.height) / MAX(MIN(screenPoints.width, screenPoints.height), 1);
    double h = round(sqrt(pixels / aspect) / 8) * 8;
    return CGSizeMake(round(h * aspect / 8) * 8, h);
}

// The two apps' bundle ids: MacShack's X and Play's X.play. SideStore and AltStore sign them as X.<team id> and
// X.play.<team id>, with the App Group group.X.<team id>; the URL schemes in the Info.plists stay X and X.play.
static inline NSString *ShackPlayTeamSuffix(NSString *bundleID) {   // ".<team id>" or ""
    NSRange r = [bundleID rangeOfString:@"\\.[A-Z0-9]{10}$" options:NSRegularExpressionSearch];
    return r.location == NSNotFound ? @"" : [bundleID substringWithRange:r];
}
static inline NSString *ShackPlayMacShackID(NSString *ownBundleID) {   // MacShack's id, from either app's
    NSString *team = ShackPlayTeamSuffix(ownBundleID), *base = [ownBundleID substringToIndex:ownBundleID.length - team.length];
    return [[base hasSuffix:@".play"] ? base.stringByDeletingPathExtension : base stringByAppendingString:team];
}
static inline NSString *ShackPlayMacShackScheme(NSString *macshackBundleID) {
    return [macshackBundleID substringToIndex:macshackBundleID.length - ShackPlayTeamSuffix(macshackBundleID).length];
}
static inline NSString *ShackPlayScheme(NSString *macshackBundleID) { return [ShackPlayMacShackScheme(macshackBundleID) stringByAppendingString:@".play"]; }
static inline NSString *ShackPlayBundleID(NSString *macshackBundleID) {
    return [ShackPlayScheme(macshackBundleID) stringByAppendingString:ShackPlayTeamSuffix(macshackBundleID)];
}
static inline NSString *ShackPlayGroup(NSString *macshackBundleID) { return [@"group." stringByAppendingString:macshackBundleID]; }
// Steam's achievements for Play's card: a file each in this folder of the App Group, then this Darwin notification.
static inline NSURL *ShackPlayCards(NSURL *group) { return [group URLByAppendingPathComponent:@"Achievements" isDirectory:YES]; }
static inline NSString *ShackPlayCardNotice(NSString *macshackBundleID) { return [ShackPlayGroup(macshackBundleID) stringByAppendingString:@".achievement"]; }
static inline NSString *ShackPlayService(NSString *macshackBundleID) { return [ShackPlayGroup(macshackBundleID) stringByAppendingString:@".play"]; }

#if TARGET_OS_IPHONE
static inline uint64_t ShackPlayFootprint(void) {
    task_vm_info_data_t vm;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    return task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &n) == KERN_SUCCESS ? vm.phys_footprint : 0;
}
static inline uint64_t ShackPlayLimitMB(void) { return (ShackPlayFootprint() + os_proc_available_memory()) >> 20; }
static inline NSString *ShackPlayUsage(void) {
    return [NSString stringWithFormat:@"footprint %llu MB, available %llu MB, limit %llu MB", ShackPlayFootprint() >> 20,
            (uint64_t)os_proc_available_memory() >> 20, ShackPlayLimitMB()];
}
#endif

// MacShack only (host/ShackPlay.m): opens MacShack Play in `mode` ("mac": the Mac game of the launch note, query name;
// "run": a Windows program, query exe and, for a Steam game, install, compat, appid, args, options (its settings,
// play/PlayOptions.h); for a Heroic game the same without appid, plus workdir (the folder it starts in, inside install)
// and setup (its macshack-setup.json, steps run first: play/PlaySetup.h); or jitMB, seconds, hud; "probe": the bridge
// checks (`--play-probe`), query minutes; "drive": a folder on an external drive is chosen there too, query library and folder) with
// drive in the query: the game is in that library on an external drive (ShackDrive.h), which Play opens first (ENODEV: it can't). With MacShack's
// side of the bridge and silent audio that keeps MacShack (and Steam) running in the background while the program is out. `ended` (optional, on the bridge's queue) gets its exit status: -1 when Play's process ended
// without reporting one. One program at a time: another while one is out gets EAGAIN at once. Documents/Logs/
// play-<mode>.txt has MacShack's lines, then Play's report when MacShack is back in front.
void ShackPlayStart(NSString *mode, NSDictionary<NSString *, NSString *> *query, void (^_Nullable ended)(int status));
// Keeps MacShack running in the background with no program out: iOS ends it within seconds otherwise, and with it a
// launch silent Steam is on, or the saves Steam uploads after a game.
void ShackPlayHold(BOOL on);
// Steam runs in this process: until it quits, MacShack goes on while another app is in front. Suspended with Steam, it is
// killed (0xdead10cc: Steam holds file locks then), and the player comes back to a MacShack that starts from the beginning.
void ShackPlaySteamStarted(void);
// The screen doesn't sleep while anyone here wants it on: what ends first doesn't let it sleep under the others. Main thread.
void ShackKeepScreenOn(BOOL on, NSString *who);
// A program that this MacShack started is out in MacShack Play. Any thread.
BOOL ShackPlayBusy(void);
// MacShack is in front only until that program's Play starts once more (ShackPlayAgain): nobody came back from the game.
BOOL ShackPlayStartsAgain(void);
// A program is out and its Play has not asked for JIT yet, which it does once it has the address space it needs.
BOOL ShackPlayMayStartAgain(void);
// ShackPlayCards while a program is out and MacShack behind it; in front, Steam shows its own toast. Any thread.
NSURL *_Nullable ShackPlayCardsWanted(void);
// Steam's Stop: the program's next ping tells MacShack Play to quit.
void ShackPlayRequestQuit(void);
// The program that is out, in front again. Not while the link that starts it is still on its way: once another one has taken
// MacShack out of the front, iOS refuses that one.
void ShackPlayShow(void);
// MacShack only: a game did not start, in plain words. Logged, and posted on the main queue as ShackGameNotStarted
// (object: the words) for Local Games and for the MacShack menu over Big Picture.
void ShackGameNotStarted(NSString *why);
extern NSString *const ShackPlayMissing;   // the words when MacShack Play is not installed
// MacShack only (host/ShackPlayMac.m), Local Games: Documents/Games/<name>.app runs in MacShack Play. Its data is copied
// into the App Group's Games (a clone on the same volume), its code prepared and signed for Play into the App Group's
// Guests, its settings written as Play's launch note (ShackGameLaunch.h). Returns once Play is asked to open, or the game
// did not start (ShackGameNotStarted); `ended` (optional, on the bridge's queue) gets its exit status. Any queue but main.
// A game on the external drive (ShackDrive.h, open already): driveApp, its .app there, which runs from where it is; place, which
// game of which library that is, the library first; its .args is beside its record, LocalGames/<name>.app in the App Group.
void ShackPlayMacRun(NSString *name, NSString *_Nullable driveApp, NSString *_Nullable place, void (^_Nullable ended)(int status));
// MacShack's bundle id, read at load (once a guest runs, mainBundle answers for the guest). Play's: ShackPlayBundleID.
NSString *ShackPlayHostBundleID(void);
// Windows games are set up: Windows/setup.json in the App Group (host/WindowsSetup.swift writes it last). Any thread.
BOOL ShackWindowsGamesSetUp(void);
// Steam Play is on: Windows games set up and MacShack Play installed (it answers its URL scheme). Main thread
// (UIApplication canOpenURL); ShackLoader asks it before each Steam start.
BOOL ShackWindowsGamesOn(void);

NS_ASSUME_NONNULL_END
