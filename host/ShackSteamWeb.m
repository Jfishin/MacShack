#import "ShackSteamWeb.h"
#import "ShackPlay.h"
#import <unistd.h>
#import <fcntl.h>
#import <notify.h>
#import <stdatomic.h>
#import <sys/stat.h>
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

// What Steam says when an achievement unlocks or moves on, for Documents/Logs/achievements.log and MacShack Play's card:
// subscribed where Steam's page subscribes for its own toasts. `event` is the running game's notice, only logged;
// `notification` the one Steam's toast and unlock sound come from, and the card, if the player lets Steam show such toasts
// in a game (`show`: the switches Steam's ProcessNotification asks). console.log, not console.error: Steam reports each
// console.error to Valve. ASCII, in pieces ("+]": more follows): the log they go through cuts nothing seen so far, but its
// longest line has 532 characters.
#define ACHIEVEMENT_TAG "[MacShack achievement"
#define ACHIEVEMENT_SCRIPT \
    "/*MacShack*/((type,proto,mode,show)=>{" \
    "const say=t=>{t=t.replace(/[^ -~]/g,c=>\"\\\\u\"+c.charCodeAt(0).toString(16).padStart(4,\"0\"));" \
    "for(;t.length>300;t=t.slice(300))console.log(\"" ACHIEVEMENT_TAG "+]\"+t.slice(0,300));console.log(\"" ACHIEVEMENT_TAG "]\"+t)}," \
    "tell=(what,f)=>{try{const r=f();r&&say(what+\" \"+JSON.stringify(r))}catch(e){say(what+\" not read: \"+e)}}," \
    "on=(what,f)=>{try{f();say(\"subscribed to \"+what)}catch(e){say(\"NOT subscribed to \"+what+\": \"+e)}};" \
    "on(\"events\",()=>SteamClient.GameSessions.RegisterForAchievementNotification(e=>tell(\"event\",()=>({ui:mode(),...e}))));" \
    "on(\"notifications\",()=>SteamClient.Notifications.RegisterForNotifications((id,t,data)=>tell(\"notification\"," \
    "()=>t==type&&{ui:mode(),show:show(w.rV.clientSettings),...proto.deserializeBinary(data).toObject()})))" \
    "})(u.uM.ok,u.R8,()=>v.oy.MainInstanceUIMode," \
    "s=>!!s.achievement_notification_toast&&!s.disable_all_toasts&&!s.disable_toasts_in_game)/*MacShack*/,"
static const WebGate kAchievementGates[] = {
    // u.uM.ok and u.R8 above are this entry's: the achievement notification's number and its message
    {"achievement notification", "[u.uM.ok]:{proto:u.R8,fnTray:de,showToast:Ce(\"achievement_notification_toast\")",
     "[u.uM.ok]:{proto:u.R8,fnTray:de,showToast:Ce(\"achievement_notification_toast\")", 1},
    {"notification settings", "function Ce(e){return()=>w.rV.clientSettings[e]}", "function Ce(e){return()=>w.rV.clientSettings[e]}", 1},
    {"notification subscription", "Init(){SteamClient.Notifications.RegisterForNotifications(this.OnNotification),",
     "Init(){" ACHIEVEMENT_SCRIPT "SteamClient.Notifications.RegisterForNotifications(this.OnNotification),", 1},
};
static NSString *const kAchievementMarker = @"(\"NotificationStore\")";

static NSData *patchOnce(NSData *script, NSString *marker, const WebGate *gates, size_t count, NSString **why) {
    if (why) *why = nil;
    if (!memmem(script.bytes, script.length, marker.UTF8String, marker.length)) return nil;
    NSMutableData *out = [script mutableCopy];
    for (const WebGate *gate = gates; gate < gates + count; gate++) {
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
NSData *ShackSteamWebPatchGameMenu(NSData *script, NSString **why) {
    return patchOnce(script, kMenuMarker, kMenuGates, sizeof kMenuGates / sizeof *kMenuGates, why);
}
NSData *ShackSteamWebPatchAchievements(NSData *script, NSString **why) {
    return patchOnce(script, kAchievementMarker, kAchievementGates, sizeof kAchievementGates / sizeof *kAchievementGates, why);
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

static NSString *gAchievementLog;
static void achievementNote(NSString *line) {   // one line, appended, with the time MacShack wrote it
    if (!gAchievementLog) return;
    static NSDateFormatter *clock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ clock = [NSDateFormatter new]; clock.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; clock.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS"; });
    FILE *f = fopen(gAchievementLog.fileSystemRepresentation, "a");
    if (!f) return;
    fprintf(f, "%s %s\n", [clock stringFromDate:NSDate.date].UTF8String, line.UTF8String);
    fclose(f);
}

// Steam's page has no way to write a file; its console.log lines go to Steam's logs/webhelper_js.txt at once, which also has
// the player's name in it and lies where devicectl can't reach. Ours are copied out of it, without anyone's Steam id.
void ShackSteamWebFollowAchievements(NSString *steamLog, NSString *ours, void (^said)(NSString *line)) {
    gAchievementLog = ours;
    dispatch_queue_t queue = dispatch_queue_create("macshack.achievements", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
    __block unsigned long long at = [NSFileManager.defaultManager attributesOfItemAtPath:steamLog error:nil].fileSize;
    NSMutableString *begun = [NSMutableString string];   // an event's pieces so far
    NSRegularExpression *who = [NSRegularExpression regularExpressionWithPattern:@"7656119[0-9]{10}|(?<=userdata/)[0-9]+" options:0 error:nil];
    void (^look)(void) = ^{
        unsigned long long size = [NSFileManager.defaultManager attributesOfItemAtPath:steamLog error:nil].fileSize;
        if (size < at) at = 0;   // Steam started it again
        if (size == at) return;
        NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:steamLog];
        [file seekToFileOffset:at];
        NSData *new = [file readDataToEndOfFile];
        NSRange end = [new rangeOfData:[NSData dataWithBytes:"\n" length:1] options:NSDataSearchBackwards range:NSMakeRange(0, new.length)];
        if (end.location == NSNotFound) return;   // a line is still being written
        at += end.location + 1;
        NSString *text = [[NSString alloc] initWithData:[new subdataWithRange:NSMakeRange(0, end.location)] encoding:NSISOLatin1StringEncoding];   // ours are ASCII
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            NSRange tag = [line rangeOfString:@ACHIEVEMENT_TAG];
            NSString *rest = tag.location == NSNotFound ? @"" : [line substringFromIndex:NSMaxRange(tag)];
            BOOL more = [rest hasPrefix:@"+]"];
            if (!more && ![rest hasPrefix:@"]"]) continue;
            [begun appendString:[[rest substringFromIndex:more ? 2 : 1] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\r"]]];
            if (more) continue;
            NSString *whole = [who stringByReplacingMatchesInString:begun options:0 range:NSMakeRange(0, begun.length) withTemplate:@"<id>"];
            begun.string = @"";
            achievementNote(whole);
            if (said) said(whole);
        }
    };
    // As soon as Steam writes, so the card comes with the sound; and once a second for a log that is new or started again.
    static dispatch_source_t timer;
    __block dispatch_source_t watch;
    __block ino_t watched = 0;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{
        struct stat st;
        if (stat(steamLog.fileSystemRepresentation, &st) == 0 && st.st_ino != watched) {
            if (watch) dispatch_source_cancel(watch);
            watch = nil;
            int fd = open(steamLog.fileSystemRepresentation, O_EVTONLY);
            if (fd >= 0) {
                watched = st.st_ino;
                watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND, queue);
                dispatch_source_set_event_handler(watch, look);
                dispatch_source_set_cancel_handler(watch, ^{ close(fd); });
                dispatch_resume(watch);
            }
        }
        look();
    });
    dispatch_resume(timer);
}

BOOL ShackSteamWebLeaveCard(NSString *line, NSURL *folder, NSString *notice) {
    static NSString *const kind = @"notification ";
    if (![line hasPrefix:kind]) return NO;
    NSData *json = [[line substringFromIndex:kind.length] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *said = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    if (![said isKindOfClass:NSDictionary.class] || ![said[@"show"] isEqual:@YES]) return NO;
    static _Atomic unsigned count;   // two in one millisecond keep their order
    NSString *name = [NSString stringWithFormat:@"%013lld-%06u.json", (long long)(NSDate.date.timeIntervalSince1970 * 1000), atomic_fetch_add(&count, 1)];
    [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil];
    if (![json writeToURL:[folder URLByAppendingPathComponent:name] atomically:YES]) return NO;
    notify_post(notice.UTF8String);
    return YES;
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
    NSData *menu = ShackSteamWebPatchGameMenu(page ?: script, &why);
    if (why) NSLog(@"[MacShack] Steam's menu: %s left as it is: %@", rest + 9, why);
    NSData *events = ShackSteamWebPatchAchievements(menu ?: page ?: script, &why), *patched = events ?: menu ?: page;
    if (why) achievementNote([NSString stringWithFormat:@"NOT subscribed: %s left as it is: %@", rest + 9, why]);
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
    NSLog(@"[MacShack] %s served with:%s%s%s", rest + 9, page ? " the Compatibility page and MacShack Play's settings;" : "",
          menu ? " the game menu;" : "", events ? " the achievement log" : "");
    if (events) achievementNote([NSString stringWithFormat:@"%s served with the subscription", rest + 9]);
    return fd;
}

#if TARGET_OS_IOS
void ShackSteamWebInstall(BOOL steamPlay) {
    gOn = YES;
    ShackHooksSetOpenAnswer(ShackSteamWebOpen);
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    ShackSteamWebFollowAchievements([NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Steam/logs/webhelper_js.txt"],
                                    [documents stringByAppendingPathComponent:@"Logs/achievements.log"], ^(NSString *line) {
        NSURL *folder = ShackPlayCardsWanted();
        if (folder && ShackSteamWebLeaveCard(line, folder, ShackPlayCardNotice(ShackPlayHostBundleID()))) achievementNote(@"card for MacShack Play");
    });
    achievementNote(@"Steam starts");
    if (!steamPlay) return;
    NSString *path = [NSBundle.mainBundle pathForResource:@"steam-compat-panel" ofType:@"js"];
    NSString *panel = path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!panel) { NSLog(@"[MacShack] Steam Play: steam-compat-panel.js is not in the app, no Compatibility page"); return; }
    UIScreen *screen = UIScreen.mainScreen;
    gFacts = ShackSteamWebFacts(screen.bounds.size, screen.scale, screen.maximumFramesPerSecond);
    gPanel = panel;
}
#endif
