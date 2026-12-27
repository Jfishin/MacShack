#import "ShackSteamWeb.h"
#import "ShackPlay.h"
#import <unistd.h>
#if TARGET_OS_IOS
#import "ShackHooks.h"
#import <UIKit/UIKit.h>
#endif

// The Compatibility page of the Steam client MacShack pins (1788652215: steamui/chunk~2dcc5aaf7.js). Each `find` is
// Valve's own script text and must be there exactly `count` times; they are the places NotProton changes for the same
// page ("force tool": the one whose tool chooser is #AppProperties_CompatilibityForceTool). %PANEL% and %FACTS% in a
// replacement are steam-compat-panel.js and ShackSteamWebFacts.
static NSString *const kMarker = @"#AppProperties_CompatilibityForceTool";
static NSString *const kBetaMarker = @"#AppProperties_Compat_SelectTool";   // Valve's newer page: not handled (see ShackSteamWebPatch)
typedef struct { const char *what, *find, *replace; int count; } WebGate;
static const WebGate kGates[] = {
    // Settings > Compatibility's Steam Play section: (0,T.CI)() is "Steam Play is available", false on a Mac
    {"Steam Play settings section", "function ue(e){return(0,T.CI)()?", "function ue(e){return true?", 1},
    // Properties > Compatibility, for a game and for a non-Steam shortcut
    {"Compatibility tab", "(0,f.CI)()&&o.push({title:(0,A.we)(\"#AppProperties_CompatibilityPage\")",
     "true&&o.push({title:(0,A.we)(\"#AppProperties_CompatibilityPage\")", 2},
    // Settings' Compatibility entry (still hidden on SteamOS: !(0,f.rf)())
    {"Settings entry", "Compatibility:{visible:t&&(0,f.CI)()&&!(0,f.rf)()", "Compatibility:{visible:t&&true&&!(0,f.rf)()", 1},
    // The page itself: MacShack Play's panel after Steam's own sections. (0,a.PA) is the page's observer wrapper, so the
    // panel redraws when the game's launch options change; i is the JSX runtime and c Steam's field components.
    {"Compatibility page",
     "Rt=(0,a.PA)(e=>(0,i.jsxs)(c.nB,{children:[(0,i.jsx)(\"div\",{className:K().HiddenIfNotLast,"
     "children:(0,A.we)(\"#AppProperties_CompatibilityNoOptions\")}),(0,i.jsx)(It,{...e}),(0,i.jsx)(xt,{...e})]}));",
     "MacShackPlayOptions=(0,a.PA)(e=>(%PANEL%)(e,i,c,%FACTS%)),"
     "Rt=(0,a.PA)(e=>(0,i.jsxs)(c.nB,{children:[(0,i.jsx)(\"div\",{className:K().HiddenIfNotLast,"
     "children:(0,A.we)(\"#AppProperties_CompatibilityNoOptions\")}),(0,i.jsx)(It,{...e}),(0,i.jsx)(xt,{...e}),"
     "(0,i.jsx)(MacShackPlayOptions,{...e})]}));", 1},
    // A Windows game is not "for another OS" here
    {"wrong-OS flag", "get is_invalid_os_type(){return this.most_available_per_client_data.is_invalid_os_type}",
     "get is_invalid_os_type(){return false}", 1},
    // ...but its banner still shows until the game is installed
    {"wrong-OS banner", "s.is_invalid_os_type&&(0,n.jsx)(U,{})",
     "!s.local_per_client_data?.installed&&s.most_available_per_client_data?.is_invalid_os_type&&(0,n.jsx)(U,{})", 1},
    {"wrong-OS text", "(0,h.we)(\"#GameList_Entry_Invalid_OSType2\")", "\"Installs and runs the Windows version in MacShack Play.\"", 1},
};
enum { kGateCount = sizeof kGates / sizeof *kGates };

// Steam's page for a running game (ShackSteamMenu.h). All or nothing, like the page above.
static const WebGate kMenuGates[] = {
    // On a Mac Steam brings the game to the front only when the game has an overlay window; it has none here, so Resume
    // did nothing.
    {"Resume", "0!=n.length&&(n.forEach(e=>e.NavigateToRunningApp()),SteamClient.Apps.RaiseWindowForGame(e.gameid))",
     "(n.forEach(e=>e.NavigateToRunningApp()),SteamClient.Apps.RaiseWindowForGame(e.gameid))", 1},
    // Steam leaves the page by one step back when the game ends. Its link opened the page again on each return from the
    // game, so that step led to the same page, for a game that was gone (MOTORSLICE and Mina, 12-26): opened once now.
    {"the page's link", "function({navigate:e,url:t,rgURLParts:r}){const i=Number(r[0]||d.oy.MainRunningAppID);return e.AppOverlay.Root(i)}",
     "function({instance:e,rgURLParts:r}){const i=Number(r[0]||d.oy.MainRunningAppID);return e.MenuStore.CloseSideMenus(),e.NavigateToStandaloneAppRunningControls(i)}", 1},
};
static NSString *const kMenuMarker = @"open/apprunningcontrols";
NSData *ShackSteamWebPatchGameMenu(NSData *script, NSString **why) {
    if (why) *why = nil;
    if (!memmem(script.bytes, script.length, kMenuMarker.UTF8String, kMenuMarker.length)) return nil;
    NSMutableData *out = [script mutableCopy];
    for (size_t g = 0; g < sizeof kMenuGates / sizeof *kMenuGates; g++) {
        const WebGate *gate = &kMenuGates[g];
        size_t n = strlen(gate->find);
        const char *s = out.bytes, *end = s + out.length, *at = memmem(s, out.length, gate->find, n);
        if (!at || memmem(at + n, end - at - n, gate->find, n)) {
            if (why) *why = [NSString stringWithFormat:@"%s: not there exactly once (Steam's script changed)", gate->what];
            return nil;
        }
        [out replaceBytesInRange:NSMakeRange(at - s, n) withBytes:gate->replace length:strlen(gate->replace)];
    }
    return out;
}

NSData *ShackSteamWebPatch(NSData *script, NSString *panel, NSString *facts, NSString **why) {
    if (why) *why = nil;
    const char *s = script.bytes, *end = s + script.length;
    if (!memmem(s, script.length, kMarker.UTF8String, kMarker.length)) {
        // NotProton serves Valve's newer page a tool list through code hooks (its compatsvc.c); iOS has no such hooks.
        if (why && memmem(s, script.length, kBetaMarker.UTF8String, kBetaMarker.length)) *why = @"this Steam has Valve's newer Compatibility page, which MacShack does not patch";
        return nil;
    }
    typedef struct { const char *at; int gate; } Hit;
    NSMutableData *hits = [NSMutableData data];
    for (int g = 0; g < kGateCount; g++) {
        size_t n = strlen(kGates[g].find);
        int found = 0;
        for (const char *p = s; (p = memmem(p, end - p, kGates[g].find, n)); p += n, found++) [hits appendBytes:&(Hit){p, g} length:sizeof(Hit)];
        if (found == kGates[g].count) continue;
        if (why) *why = [NSString stringWithFormat:@"%s: expected %d, found %d (Steam's script changed)", kGates[g].what, kGates[g].count, found];
        return nil;
    }
    Hit *hit = hits.mutableBytes;
    size_t count = hits.length / sizeof(Hit);
    qsort_b(hit, count, sizeof(Hit), ^int(const void *a, const void *b) { return ((const Hit *)a)->at < ((const Hit *)b)->at ? -1 : 1; });
    NSMutableData *out = [NSMutableData dataWithCapacity:script.length + panel.length + 4096];
    const char *from = s;
    for (size_t i = 0; i < count; i++) {
        if (hit[i].at < from) { if (why) *why = @"two search strings overlap"; return nil; }
        [out appendBytes:from length:hit[i].at - from];
        NSString *replace = [[@(kGates[hit[i].gate].replace) stringByReplacingOccurrencesOfString:@"%PANEL%" withString:panel]
                             stringByReplacingOccurrencesOfString:@"%FACTS%" withString:facts];
        [out appendData:[replace dataUsingEncoding:NSUTF8StringEncoding]];
        from = hit[i].at + strlen(kGates[hit[i].gate].find);
    }
    [out appendBytes:from length:end - from];
    return out;
}

NSString *ShackSteamWebFacts(CGSize points, CGFloat scale, NSInteger hz) {
    CGSize native = CGSizeMake(MAX(points.width, points.height) * scale, MIN(points.width, points.height) * scale);
    NSMutableArray *sizes = [NSMutableArray array];
    void (^add)(CGSize, NSString *) = ^(CGSize size, NSString *note) {
        [sizes addObject:@{@"data": [NSString stringWithFormat:@"%dx%d", (int)size.width, (int)size.height],
                           @"label": [NSString stringWithFormat:@"%d x %d (%@)", (int)size.width, (int)size.height, note]}];
    };
    // Madeira's "This screen's shape" group; the default size is the panel's "Automatic".
    add(ShackPlayScreenAt(points, 944 * 656), @"this screen, lighter");
    if (1920 * 1080 < native.width * native.height) add(ShackPlayScreenAt(points, 1920 * 1080), @"this screen, sharper");
    if (native.width * native.height <= 3840 * 2160) add(native, @"this screen, native");
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"sizes": sizes, @"hz": @(hz)} options:0 error:nil];
    return [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
}

static BOOL gOn;
static NSString *gPanel, *gFacts;   // Steam Play's

int ShackSteamWebOpen(const char *path) {
    static _Thread_local int inside;   // reading the script below opens it again, through the same hooks
    size_t n = path ? strlen(path) : 0;
    if (inside || !gOn || n < 4 || strcmp(path + n - 3, ".js")) return -1;
    const char *rest = strstr(path, "/steamui/");
    if (!rest || !strncmp(rest + 9, "localization/", 13) || !strncmp(rest + 9, "libraries/", 10)) return -1;   // NotProton's rule
    inside = 1;
    NSData *script = [NSData dataWithContentsOfFile:@(path)];
    inside = 0;
    if (!script) return -1;
    // Each change stands alone: one that Valve's next script breaks does not take the other with it.
    NSString *why = nil;
    NSData *page = gPanel ? ShackSteamWebPatch(script, gPanel, gFacts, &why) : nil;
    if (why) NSLog(@"[MacShack] Steam Play: %s has no Compatibility page: %@", rest + 9, why);
    NSData *menu = ShackSteamWebPatchGameMenu(page ?: script, &why), *patched = menu ?: page;
    if (why) NSLog(@"[MacShack] Steam's menu: %s left as it is: %@", rest + 9, why);
    if (!patched) return -1;
    // As NotProton: a temporary file with no name left, so nothing of it stays behind.
    char name[PATH_MAX];
    strlcpy(name, [NSTemporaryDirectory() stringByAppendingPathComponent:@"steamui-XXXXXX"].fileSystemRepresentation, sizeof name);
    int fd = mkstemp(name);
    if (fd < 0) return -1;
    unlink(name);
    const char *bytes = patched.bytes;
    for (size_t done = 0; done < patched.length;) {
        ssize_t wrote = write(fd, bytes + done, patched.length - done);
        if (wrote <= 0) { close(fd); return -1; }
        done += (size_t)wrote;
    }
    lseek(fd, 0, SEEK_SET);
    NSLog(@"[MacShack] %s served with:%s%s", rest + 9, page ? " the Compatibility page and MacShack Play's settings;" : "", menu ? " the game menu" : "");
    return fd;
}

#if TARGET_OS_IOS
void ShackSteamWebInstall(BOOL steamPlay) {
    gOn = YES;
    ShackHooksSetOpenAnswer(ShackSteamWebOpen);
    if (!steamPlay) return;
    NSString *path = [NSBundle.mainBundle pathForResource:@"steam-compat-panel" ofType:@"js"];
    NSString *panel = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!panel) { NSLog(@"[MacShack] Steam Play: steam-compat-panel.js is not in the app, no Compatibility page"); return; }
    UIScreen *screen = UIScreen.mainScreen;
    gFacts = ShackSteamWebFacts(screen.bounds.size, screen.scale, screen.maximumFramesPerSecond);
    gPanel = panel;
}
#endif
