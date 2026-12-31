#import <Foundation/Foundation.h>
#import <mach/mach.h>

// Steam's client images for this process (play/PlaySteam.m): hands `ipc` (MacShack's ipcserver, from the bridge) to
// libShackSteamClient, copies the set MacShack signed for Play out of the App Group and makes them see Steam's
// stand-in pid. Returns the folder holding steamclient.dylib (STEAM_COMPAT_CLIENT_INSTALL_PATH for lsteamclient), or
// nil with *error.
NSString *PlaySteamPrepare(NSURL *group, mach_port_t ipc, NSString **error);
// A Mac game's own Steam API (a game Steam started, in MacShack Play): Play's steamclient set as above, seeing `pid`
// (Steam's stand-in for the game); each image under codeRoot that loads Valve's steamclient.dylib gets Play's signed
// steamclient_g, Steam's ipcserver through libShackSteamClient, and its SteamAPI_Init result logged. Call after the
// game's hooks are in and before its images load. Returns a report line.
NSString *PlaySteamForGame(NSURL *group, mach_port_t ipc, NSString *codeRoot, pid_t pid);
// An Intel game's own Steam API (AArchX): Valve's x86 steamclient from Steam's folder, translated, answered with `pid`,
// Steam alive while MacShack's ipcserver port is, and libShackSteamClient's IPC. Call before the game's main.
NSString *PlaySteamForTranslatedGame(NSURL *group, mach_port_t ipc, pid_t pid);
