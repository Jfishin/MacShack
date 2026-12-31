#import "ShackLoader.h"
#import "ShackSteamPlay.h"
#import "ShackSteamDrive.h"
#import "ShackSteamMenu.h"
#import "ShackSteamWeb.h"
#import "ShackPlay.h"
#import "ShackSteamClient.h"
#import "ShackSteamSilent.h"
#import "ShackSteamProbe.h"
#import "ShackHooks.h"
#import "ShackWatch.h"
#import "ShackMetal.h"
#import "ShackGameLaunch.h"
#import "ShackHeroic.h"
#import <stdatomic.h>
#import <unistd.h>

static NSError *err(NSString *msg) { return [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

static atomic_bool gSteamStarted;
BOOL ShackSteamClientStarted(void) { return gSteamStarted; }

// A game's frame cap and render scale: its own (`fpsCap.<Name>`, `renderScale.<Name>`: the game tile, the island menu;
// -1 / 0 = follow the default), else the defaults (`fpsCap`, `renderScale`: Settings, the Steam settings), else 60 fps
// (what Low Power Mode holds the panel to; uncapped native games ran the panel at 120 and heated the phone) and 2x
// (Tunic at Full Retina needed 10.4 ms of GPU a frame and fell to 30-40 under a 60 cap; 2x is 44% of the pixels and
// looks nearly the same at 460 ppi). x86 games: 60 even when the default is uncapped (translation already heats the
// phone; Hades uncapped reached "thermal serious").
int ShackGameFrameCap(NSString *name, BOOL translate) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    id own = [d objectForKey:[@"fpsCap." stringByAppendingString:name]], fallback = [d objectForKey:@"fpsCap"];
    if (own && [own intValue] >= 0) return [own intValue];
    int cap = fallback ? [fallback intValue] : 60;
    return translate && cap == 0 ? 60 : cap;
}
// Palworld (Unreal 5) at 2x drew its 1280x720 into the top left corner, whatever its settings said, and fills the screen at 1x (iPad, 12-27).
// ponytail: its default only, until a run at 2x shows why ([ShackAppKit] window frame, in its log).
double ShackGameRenderScale(NSString *name, NSString *app) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    double own = [d doubleForKey:[@"renderScale." stringByAppendingString:name]], fallback = [d doubleForKey:@"renderScale"];
    if (own > 0) return own;
    if ([[NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleIdentifier"] isEqual:@"com.pocketpair.palworld.mac"]) return 1;
    return fallback > 0 ? fallback : 2;
}
// The Steam client's own UI (Big Picture): `steamUI.fpsCap` (default 60) and `steamUI.renderScale` (default 2x: a third
// fewer pixels per side than the panel, still sharp for UI). Chromium draws a frame per display-link tick at this rate.
int ShackSteamUIFrameCap(void) {
    id cap = [NSUserDefaults.standardUserDefaults objectForKey:@"steamUI.fpsCap"];
    return cap ? [cap intValue] : 60;
}
double ShackSteamUIRenderScale(void) {
    double scale = [NSUserDefaults.standardUserDefaults doubleForKey:@"steamUI.renderScale"];
    return scale > 0 ? scale : 2;
}

@implementation ShackLoader

static NSString *steamUIPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Guests/SteamClient/Steam/Contents/MacOS/steamui.dylib"];
}
+ (BOOL)canStartSteamSilently {
    ShackSteamUIPlaces places;
    NSString *why = nil;
    if (ShackSteamUIFindInFile(steamUIPath(), &places, &why)) return YES;
    NSLog(@"[MacShack] this Steam cannot run silently: %@", why);
    return NO;
}
static void *fileCall(const char *name) { return !strcmp(name, "open") ? ShackHooksOpen() : ShackHookForGuestSymbol(name); }
+ (BOOL)launchSilentSteamWithError:(NSError **)error {
    return [self launchSteamClientWithArguments:@[@"-silent"] silent:YES error:error];
}
+ (BOOL)launchSteamClientWithArguments:(NSArray<NSString *> *)extra error:(NSError **)error {
    return [self launchSteamClientWithArguments:extra silent:NO error:error];
}

+ (BOOL)launchSteamClientWithArguments:(NSArray<NSString *> *)extra silent:(BOOL)silent error:(NSError **)error {
    NSString *home = NSHomeDirectory();
    NSString *bundle = [home stringByAppendingPathComponent:@"Library/Application Support/Steam/Steam.AppBundle/Steam"].stringByStandardizingPath;
    NSString *code = [home stringByAppendingPathComponent:@"Library/Guests/SteamClient/Steam"];
    NSString *macos = [bundle stringByAppendingPathComponent:@"Contents/MacOS"];
    NSString *exePath = [macos stringByAppendingPathComponent:@"steam_osx"];
    NSString *codePath = [code stringByAppendingPathComponent:@"Contents/MacOS/steam_osx"];
    if (![NSFileManager.defaultManager fileExistsAtPath:codePath]) {
        if (error) *error = err(@"Steam is not set up. Tap Set up Steam, or Settings > Repair Steam."); return NO;
    }
    // Steam and Heroic never share the process (ShackHeroic.h), even after Heroic ended: Node stays loaded. Claimed
    // before Heroic is checked, as Heroic's start claims before it checks Steam: of two starts at once, at least one sees
    // the other.
    BOOL startedBefore = atomic_exchange(&gSteamStarted, YES);
    if (ShackHeroic.shared.running || ShackHeroic.shared.everStarted) {
        if (!startedBefore) gSteamStarted = NO;
        if (error) *error = err(@"Quit Heroic first"); return NO;
    }
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("HOME", home.fileSystemRepresentation, 1);   // Steam's root is ~/Library/Application Support/Steam, as on a Mac
    setenv("TMPDIR", NSTemporaryDirectory().fileSystemRepresentation, 1);
    // What Steam.app's bootstrapper hands steam_osx; without them steam_osx sets them and re-execs itself (no exec on iOS).
    setenv("STEAM_CLIENT_CONFIG_FILE", [macos stringByAppendingPathComponent:@"steam.cfg"].fileSystemRepresentation, 1);
    setenv("STEAM_APP_BUNDLE_PATH", bundle.fileSystemRepresentation, 1);
    // Steam's SDL3 reads each pad through ShackHID's virtual Xbox pad (HIDAPI); its GameController (MFi) backend found the
    // same pad again under its own name, two controllers in Steam Input with one set of buttons (12-09). HIDAPI alone.
    setenv("SDL_JOYSTICK_MFI", "0", 1);
    chdir(macos.fileSystemRepresentation);
    ShackRedirectOutput([logs stringByAppendingPathComponent:@"steam_osx.log"]);
    NSLog(@"[MacShack] launching the Steam client: code=%@ data=%@", code, bundle);
    // Chromium appends to Steam's cef_log.txt across launches; a failure loop once grew it to GBs on the phone.
    NSString *steamLogs = [home stringByAppendingPathComponent:@"Library/Application Support/Steam/logs"];
    for (NSString *name in @[@"cef_log.txt", @"cef_log.previous.txt"]) {
        NSString *path = [steamLogs stringByAppendingPathComponent:name];
        if ([[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileSize] > 50 << 20) {
            NSLog(@"[MacShack] %@ is over 50 MB: removed", name);
            [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        }
    }
    // Steam Play only while Windows games are on (set up, and MacShack Play installed: Settings > Windows games); else
    // Steam stays stock and what an earlier setup added is taken out. Here, before steam_osx runs: it rewrites its VDF
    // files on exit.
    NSString *steamRoot = [home stringByAppendingPathComponent:@"Library/Application Support/Steam"];
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(ShackPlayHostBundleID())];
    // Steam's shared memory and named semaphores (libShackSteamClient), where a game's steamclient in MacShack Play
    // finds them (PlaySteam.m); what an earlier Steam left goes, as at a Mac's restart.
    NSString *ipc = [group.path ?: NSTemporaryDirectory() stringByAppendingPathComponent:@"SteamIPC"];
    [NSFileManager.defaultManager removeItemAtPath:ipc error:nil];
    setenv("SHACK_STEAM_IPC", ipc.fileSystemRepresentation, 1);
    BOOL steamPlay = ShackWindowsGamesOn();
    ShackSteamWebInstall(steamPlay);   // Resume in the game menu; with Steam Play also Properties > Compatibility
    if (steamPlay) ShackSteamPlaySetup(steamRoot, group);   // D3DMetal too, when set up
    else ShackSteamPlayRemove(steamRoot, group);
    ShackSteamPrepareHelperFiles(steamPlay);   // private images a newer MacShack added (steamclient_h, steamclient_g), steamclient as Steam Play wants it
    // The Steam library on the external drive, as ShackSteamDrivePrepare left it (AppModel, before this)
    ShackSteamDriveSetup(steamRoot, group, steamPlay && [ShackSteamPlayCheck([code stringByAppendingPathComponent:@"Contents/MacOS/steamclient.dylib"]) isEqualToString:@"already patched"]);
    ShackHooksInstall(bundle, exePath, code);
    if (silent) {   // before the client's hooks: they refuse Steam Helper once this is in place
        NSString *why = nil;
        if (!ShackSteamSilentInstall(steamUIPath(), [steamLogs stringByAppendingPathComponent:@"connection_log.txt"],
                                     ^(dispatch_block_t block) { ShackAppKitPerform(block); },
                                     ^(NSString *url) { NSLog(@"[MacShack] %@: %@", url, ShackAppKitOpenURL(url) ? @"handed to Steam" : @"Steam has no URL handler"); }, &why)) {
            if (error) *error = err([@"This Steam cannot start without its window: " stringByAppendingString:why ?: @""]);
            return NO;
        }
        ShackAppKitSetNoWindows(YES);
    }
    if (!silent) ShackSteamMenuInstall();
    ShackSteamDriveGuard(fileCall);
    ShackSteamClientInstall(bundle, code);   // Steam Helper (Chromium) in-process when steam_osx starts it
    [NSClassFromString(@"NSScreen") valueForKey:@"mainScreen"];   // prime the shim's screen metrics on the main thread
    ShackAppKitSetRenderScale(ShackSteamUIRenderScale());
    ShackMetalSetFrameCap(ShackSteamUIFrameCap());
    // Steam's own updater, file repair and universal-binary relaunch all start other programs, which iOS cannot.
    // --shack-watch (MacShack's, not Steam's): every 10 s the stacks of Steam's threads into the log (ShackWatch).
    NSArray *args = [@[@"-noverifyfiles", @"-nobootstrapupdate", @"-skipinitialbootstrap", @"-norepairfiles", @"-noarchrestart"]
                     arrayByAddingObjectsFromArray:[extra filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF != '--shack-watch'"]]];
    ShackWatchStart([extra containsObject:@"--shack-watch"]);
    NSLog(@"[MacShack] args %@", [args componentsJoinedByString:@" "]);
    if (!ShackStartGuest(codePath, exePath, args, nil, NULL, error)) return NO;
    ShackPlaySteamStarted();
    return YES;
}
@end
