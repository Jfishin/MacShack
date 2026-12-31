#import "ShackPlay.h"
#import "ShackPadLink.h"
#import "ShackJITHelper.h"
#import "ShackMask.h"
#import "ShackSilence.h"
#import "ShackSteamClient.h"
#import "../play/PlayDisplay.h"
#import <UIKit/UIKit.h>
#import <stdatomic.h>
#import <sys/resource.h>

// MacShack's side of MacShack Play (docs/windows-games.md): Play runs a Windows
// program (or the bridge checks, `--play-probe`) in front with Game Mode while MacShack, with Steam, keeps running in the background
// on silent audio and answers Play through their App Group's Mach service. Timestamped lines in
// Documents/Logs/play-<mode>.txt, rewritten after each line.

static NSString *g_bundleID, *g_logs;   // read at load: once a guest runs, mainBundle answers for the guest
__attribute__((constructor)) static void capturePlayPaths(void) {
    g_bundleID = NSBundle.mainBundle.bundleIdentifier;
    g_logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
}

static dispatch_queue_t g_queue;   // everything below runs on it
static NSMutableArray<NSString *> *g_report;
static CFAbsoluteTime g_start, g_awayAt;
static BOOL g_returned;            // Play's report merged for this program
static BOOL g_held;               // ShackPlayHold: silence without a program
static BOOL g_steam, g_behind;    // Steam runs in this process; another app is in front of MacShack
static NSURL *g_group;
static NSString *g_mode = @"run";
static _Atomic BOOL g_running;     // a program is out in MacShack Play
static void (^g_ended)(int status);
static _Atomic bool g_quit;        // Steam asked it to stop: ping replies say so
static _Atomic bool g_jitFailed;   // the JIT extension failed for this program's Play: ping replies say so
static unsigned g_starts;          // ShackPlayStart's count (g_queue): late callbacks and timers belong to their own start
static int g_pings;
static _Atomic long g_state = UIApplicationStateActive;   // from UIApplication's notifications
static BOOL g_alive;               // a Play process said hello and has not ended (its session right lives)
static BOOL g_met;                 // this program's Play process said hello
static BOOL g_opened;              // iOS took the link that starts this program
static NSURLComponents *g_link;    // that link
static _Atomic int g_again;        // how often it was used once more (ShackPlayAgain; Play knows when to stop)
static _Atomic BOOL g_between;     // and that next Play has not said hello yet
static _Atomic BOOL g_settled;     // the program's Play asked for JIT: it has its address space and goes on

static void note(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void note(NSString *format, ...) {
    va_list ap;
    va_start(ap, format);
    // Masked (ShackMask.h): a run's query and link carry the game's arguments, and an Epic game's hold its exchange code.
    NSString *line = ShackMaskSecrets([[NSString alloc] initWithFormat:format arguments:ap]);
    va_end(ap);
    [g_report addObject:[NSString stringWithFormat:@"%7.1f s  %@", CFAbsoluteTimeGetCurrent() - g_start, line]];
    NSLog(@"[MacShack] play-%@: %@", g_mode, line);
    [NSFileManager.defaultManager createDirectoryAtPath:g_logs withIntermediateDirectories:YES attributes:nil error:NULL];
    [[g_report componentsJoinedByString:@"\n"] writeToFile:[g_logs stringByAppendingPathComponent:[NSString stringWithFormat:@"play-%@.txt", g_mode]]
                                                atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static const char *stateName(void) {
    long state = atomic_load(&g_state);
    return state == UIApplicationStateActive ? "active" : state == UIApplicationStateInactive ? "inactive" : "background";
}

// Every 10 s while a program is out (the probe: every line; a game: each minute): still running (a gap means iOS
// suspended us), in which state, memory, CPU.
static void heartbeat(void) {
    static CFAbsoluteTime last;
    static double lastCPU;
    static unsigned tick;
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    double cpu = ru.ru_utime.tv_sec + ru.ru_utime.tv_usec / 1e6 + ru.ru_stime.tv_sec + ru.ru_stime.tv_usec / 1e6;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent(), wall = last ? now - last : 0;
    BOOL gap = wall > 15;
    if (g_running && (gap || [g_mode isEqualToString:@"probe"] || tick++ % 6 == 0))
        note(@"heartbeat: %s, %@, cpu %.0f%%, thermal %ld%@", stateName(), ShackPlayUsage(),
             wall > 0 ? 100 * (cpu - lastCPU) / wall : 0, (long)NSProcessInfo.processInfo.thermalState,
             gap ? [NSString stringWithFormat:@", GAP of %.0f s (MacShack was not running)", wall] : @"");
    last = now;
    lastCPU = cpu;
}

// While a program is out, or silent Steam works on one (ShackPlayHold), MacShack goes on in the background.
static void startSilence(void) {
    ShackSilenceStart(g_queue, ^(NSString *said) {
        if (g_running) note(@"keep-alive audio (playback, mix with others): %@", said);
        else NSLog(@"[MacShack] keep-alive audio: %@", said);   // no program: no report to write it in
    });
}
static void stopSilence(void) {   // it may be suspended again, once nothing needs it
    if (!g_running && !g_held && !(g_steam && g_behind)) ShackSilenceStop();
}

static void dropCards(void) {   // one game's achievements are not the next one's
    if (g_group) [NSFileManager.defaultManager removeItemAtURL:ShackPlayCards(g_group) error:NULL];
}

// The program's end, reported once: Play's own Exited, or Play's process gone without one (-1).
static void finish(int status) {
    if (!g_running) return;
    g_running = NO;
    note(@"MacShack Play's program ended (%d)", status);
    dropCards();
    ShackPadLinkEnd();
    stopSilence();
    if (g_ended) g_ended(status);
    g_ended = nil;
}

static void openPlay(NSURL *play, int stepsLeft, unsigned start);
static BOOL g_settle;    // the next link waits a moment longer (openPlay)
static void handle(const ShackPlayMessage *request, ShackPlayMessage *reply) {
    switch (request->kind) {
        case ShackPlayHello:
            g_alive = YES;
            g_met = YES;
            g_between = NO;
            note(@"hello from MacShack Play (pid %d): session port sent, MacShack %s", request->pid, stateName());
            break;
        case ShackPlayPing:
            reply->value = atomic_load(&g_quit) ? ShackPlayQuit : atomic_load(&g_jitFailed) ? ShackPlayJITFailed : 0;
            static uint64_t said;   // a non-zero answer is logged when it changes: Play pings every 2 s (each line rewrites the report)
            if ([g_mode isEqualToString:@"probe"] || (reply->value && reply->value != said))
                note(@"ping %d from Play, MacShack %s%@", ++g_pings, stateName(), reply->value == ShackPlayQuit ? @": quit" : reply->value ? @": JIT failed" : @"");
            said = reply->value;
            break;
        case ShackPlayJIT: {
            g_settled = YES;
            pid_t pid = request->pid;
            unsigned start = g_starts;
            if (![NSData dataWithContentsOfURL:ShackJITPairingFileURL()].length) {   // no failure: Play goes on waiting for a debugger
                note(@"JIT asked for Play pid %d: no pairing file, the player starts it in StikDebug", pid);
                reply->value = ShackPlayJITByHand;
                break;
            }
            note(@"JIT asked for Play pid %d, MacShack %s: starting the JIT extension", pid, stateName());
            ShackJITHelperStartForPID(pid, g_queue, ^(BOOL ok, NSString *log) {
                note(@"JIT extension for pid %d: %@\n%@", pid, ok ? @"ok" : @"FAILED", log);
                if (!ok && start == g_starts) atomic_store(&g_jitFailed, true);   // a later program's Play is not told
            });
            break;
        }
        case ShackPlayExited:
            if ((int)request->value == ShackPlayAgain && g_running && g_link) {
                g_between = YES;
                NSURLComponents *once = [g_link copy];
                NSURLQueryItem *count = [NSURLQueryItem queryItemWithName:@"again" value:@(++g_again).stringValue];
                once.queryItems = [once.queryItems arrayByAddingObject:count];
                note(@"MacShack Play came up short of address space: once more (%@)", count.value);
                NSURL *link = once.URL;
                g_met = g_opened = g_returned = NO;      // the second run has a report of its own
                g_settle = YES;
                if (atomic_load(&g_state) != UIApplicationStateBackground) g_awayAt = 0;
                openPlay(link, 100, g_starts);
                break;
            }
            finish((int)request->value);
            break;
        case ShackPlaySteamIPC:   // Steam's ipcserver, for Play's Steam images
            reply->port.name = ShackSteamClientIPCPort();
            reply->port.disposition = MACH_MSG_TYPE_MOVE_SEND;
            note(@"Steam's ipcserver port for Play: %@", MACH_PORT_VALID(reply->port.name) ? @"sent" : @"none (Steam not running?)");
            break;
        case ShackPlayPads:
            reply->port.name = ShackPadLinkPort();
            reply->port.disposition = MACH_MSG_TYPE_MOVE_SEND;
            note(@"the game's pads for Steam Input: %@", MACH_PORT_VALID(reply->port.name) ? @"page sent" : @"none (Steam not running?)");
            break;
    }
}

static void back(void) {   // MacShack in front again after Play: its report
    note(@"MacShack in front again after %.0f s away", CFAbsoluteTimeGetCurrent() - g_awayAt);
    NSString *play = g_group ? [NSString stringWithContentsOfURL:[g_group URLByAppendingPathComponent:[NSString stringWithFormat:@"play-%@-play.txt", g_mode]]
                                                        encoding:NSUTF8StringEncoding error:NULL] : nil;
    note(@"== MacShack Play's report\n%@\n== end of MacShack Play's report", play ?: @"(none in the App Group)");
}

static void observe(void) {   // main queue
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        atomic_store(&g_state, UIApplicationStateBackground);
        dispatch_async(g_queue, ^{
            if (!g_awayAt) g_awayAt = CFAbsoluteTimeGetCurrent();
            if (g_running) note(@"MacShack in the background");
        });
    }];
    [center addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        atomic_store(&g_state, UIApplicationStateInactive);
    }];
    [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        atomic_store(&g_state, UIApplicationStateActive);
        dispatch_async(g_queue, ^{
            if (g_awayAt && !g_returned) { g_returned = YES; back(); }
            g_behind = NO;
            stopSilence();
        });
    }];
    // At the last moment in front: iOS starts no sound for an app that is in the background already.
    [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        dispatch_async(g_queue, ^{
            g_behind = YES;
            if (g_steam) startSilence();
        });
    }];
    [center addObserverForName:@"ShackGuestExited" object:nil queue:nil usingBlock:^(NSNotification *n) {   // Steam quit
        dispatch_async(g_queue, ^{ g_steam = NO; stopSilence(); });
    }];
    atomic_store(&g_state, UIApplication.sharedApplication.applicationState);
}

NSString *ShackPlayHostBundleID(void) { return g_bundleID; }

NSString *const ShackPlayMissing = @"MacShack Play is not installed. Every game runs in MacShack Play: install it, then start the game again.";
void ShackGameNotStarted(NSString *why) {
    NSLog(@"[MacShack] game not started: %@", why);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:@"ShackGameNotStarted" object:why];
    });
}

BOOL ShackPlayBusy(void) { return g_running; }
NSURL *ShackPlayCardsWanted(void) {
    return g_running && atomic_load(&g_state) == UIApplicationStateBackground && g_group ? ShackPlayCards(g_group) : nil;
}
BOOL ShackPlayStartsAgain(void) { return g_running && g_between; }
BOOL ShackPlayMayStartAgain(void) { return g_running && !g_settled; }

void ShackPlayRequestQuit(void) {
    atomic_store(&g_quit, true);
}

// iOS hands a link for Play to Play's process if one is still there, and that process runs one program only and
// ignores it: the last one leaves once it is in the background (MacShack in front again), which takes a moment.
// ponytail: waits up to 10 s in 100 ms steps; a Play process still there then gets no link (it would ignore it) and
// the program ends with EBUSY instead of waiting forever.
static void openPlay(NSURL *play, int stepsLeft, unsigned start) {   // g_queue
    if (g_again && start == g_starts && atomic_load(&g_quit)) { finish(0); return; }   // stopped between two starts
    if (g_alive && stepsLeft > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), g_queue, ^{ openPlay(play, stepsLeft - 1, start); });
        return;
    }
    if (g_alive) {
        note(@"the last MacShack Play process is still there after 10 s: not started");
        finish(EBUSY);
        return;
    }
    if (atomic_load(&g_state) != UIApplicationStateActive) {   // only the app in front may open another: once the player is back
        if (g_running && start == g_starts) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), g_queue, ^{ openPlay(play, stepsLeft, start); });
        return;
    }
    // Right after the last process ended, iOS took the link, said "ok" and started nothing: the home screen (iPad, 2026-12-28, 0.3 s
    // after MacShack was back in front).
    if (g_settle) {
        g_settle = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), g_queue, ^{ if (g_running && start == g_starts) openPlay(play, stepsLeft, start); });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        // With the picture on a TV or monitor: Play's start screen waits for that instead of showing on the device first. Once
        // more (g_again): as the first time, for that screen may not be back yet.
        static BOOL there;
        NSURL *link = play;
        if (!g_again) there = PlayDisplayPixels().width > 0;
        if (there) {
            NSURLComponents *with = [NSURLComponents componentsWithURL:play resolvingAgainstBaseURL:NO];
            with.queryItems = [with.queryItems ?: @[] arrayByAddingObject:[NSURLQueryItem queryItemWithName:@"tv" value:@"1"]];
            link = with.URL;
        }
        [UIApplication.sharedApplication openURL:link options:@{} completionHandler:^(BOOL ok) {
            dispatch_async(g_queue, ^{
                note(@"open %@: %@", ShackMaskedURL(play), ok ? @"ok" : @"FAILED (MacShack Play not installed?)");
                if (!ok) { ShackGameNotStarted(ShackPlayMissing); finish(ENOENT); return; }
                g_opened = YES;
                int again = g_again;
                // A Play that never says hello (it did not start, or its signature expired): the program ends, so later
                // ones are not refused until MacShack restarts.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), g_queue, ^{
                    if (start != g_starts || again != g_again || g_met || !g_running) return;
                    note(@"MacShack Play did not say hello within 30 s: the program ends");
                    finish(ETIMEDOUT);
                });
            });
        }];
    });
}

static void setUp(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{   // the bridge and the watchers, for the process's life
        g_queue = dispatch_queue_create("macshack.play", DISPATCH_QUEUE_SERIAL);
        g_report = [NSMutableArray array];
        dispatch_async(dispatch_get_main_queue(), ^{ observe(); });
        dispatch_async(g_queue, ^{
            g_group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(g_bundleID)];
            NSString *service = ShackPlayService(g_bundleID);
            kern_return_t kr = ShackPlayServe(service.UTF8String, g_queue, ^(const ShackPlayMessage *request, ShackPlayMessage *reply) {
                handle(request, reply);
            }, ^{
                g_alive = NO;
                if (!g_met) return;   // the last program's Play leaving after the next program started: not this one's end
                if (g_running) note(@"MacShack Play's process ended without reporting its program's end");
                finish(-1);
            });
            NSLog(@"[MacShack] MacShack Play bridge: Mach service %@: %s (0x%x)", service, ShackPlayError(kr), kr);
            static dispatch_source_t timer;
            timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_queue);
            dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC, NSEC_PER_SEC);
            dispatch_source_set_event_handler(timer, ^{ heartbeat(); });
            dispatch_resume(timer);
        });
    });
}

void ShackPlayHold(BOOL on) {
    setUp();
    dispatch_async(g_queue, ^{
        g_held = on;
        if (on) startSilence(); else stopSilence();
    });
}

void ShackPlaySteamStarted(void) {
    setUp();
    dispatch_async(g_queue, ^{
        g_steam = YES;
        if (g_behind) startSilence();
    });
}

void ShackPlayShow(void) {
    setUp();
    dispatch_async(g_queue, ^{
        if (!g_opened) return;
        NSURL *play = [NSURL URLWithString:[ShackPlayScheme(g_bundleID) stringByAppendingString:@"://"]];
        dispatch_async(dispatch_get_main_queue(), ^{ [UIApplication.sharedApplication openURL:play options:@{} completionHandler:nil]; });
    });
}

void ShackKeepScreenOn(BOOL on, NSString *who) {
    static NSMutableSet<NSString *> *all;
    if (!all) all = [NSMutableSet set];
    if (on) [all addObject:who]; else [all removeObject:who];
    UIApplication.sharedApplication.idleTimerDisabled = all.count > 0;
}

void ShackPlayStart(NSString *mode, NSDictionary<NSString *, NSString *> *query, void (^ended)(int status)) {
    setUp();
    // A Mac game's frame cap picked in Play's island menu (PlayFrameCap): kept as the game's own when it ends.
    NSString *game = [mode isEqualToString:@"mac"] ? query[@"name"] : nil;
    if (game) {
        void (^inner)(int) = ended;
        ended = ^(int status) {
            NSURL *file = [g_group URLByAppendingPathComponent:@"Launch/fpsCap.txt"];
            NSString *cap = file ? [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:NULL] : nil;
            if (cap.length) {
                [NSUserDefaults.standardUserDefaults setInteger:cap.intValue forKey:[@"fpsCap." stringByAppendingString:game]];
                note(@"%@'s frame cap from Play's island menu: %d", game, cap.intValue);
            }
            if (inner) inner(status);
        };
    }
    dispatch_async(g_queue, ^{
        if (g_running) {
            ShackGameNotStarted(@"A game is still running in MacShack Play. Quit it first.");
            if (ended) ended(EAGAIN);
            return;
        }
        dropCards();   // MacShack itself ended during the last one
        g_mode = mode;
        g_running = YES;
        if (g_group) [NSFileManager.defaultManager removeItemAtURL:[g_group URLByAppendingPathComponent:@"Launch/fpsCap.txt"] error:NULL];
        g_ended = ended;
        atomic_store(&g_quit, false);
        atomic_store(&g_jitFailed, false);
        unsigned start = ++g_starts;
        [g_report removeAllObjects];
        g_start = CFAbsoluteTimeGetCurrent();
        g_awayAt = 0;
        g_returned = NO;
        g_met = g_opened = NO;
        note(@"MacShack play %@ %@: pid %d, %@", mode, query, getpid(), ShackPlayUsage());
        BOOL hello = NO;
        if (g_group) {
            [NSFileManager.defaultManager removeItemAtURL:[g_group URLByAppendingPathComponent:[NSString stringWithFormat:@"play-%@-play.txt", mode]] error:NULL];
            hello = [[NSString stringWithFormat:@"hello from MacShack pid %d", getpid()]
                     writeToURL:[g_group URLByAppendingPathComponent:@"play-probe-hello.txt"] atomically:YES
                       encoding:NSUTF8StringEncoding error:NULL];
        }
        note(@"App Group: %@", !g_group ? @"NO CONTAINER (entitlement missing?)" : hello ? g_group.path : @"container, but writing failed");
        startSilence();
        NSURLComponents *url = [NSURLComponents new];
        url.scheme = ShackPlayScheme(g_bundleID);
        url.host = mode;
        NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];
        [query enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { [items addObject:[NSURLQueryItem queryItemWithName:k value:v]]; }];
        // The Metal HUD: Play settles it when its window opens, from this link (the launch note is read too late).
        if (!query[@"hud"] && [NSUserDefaults.standardUserDefaults boolForKey:@"metalHUD"]) [items addObject:[NSURLQueryItem queryItemWithName:@"hud" value:@"1"]];
        url.queryItems = items;
        g_link = url;
        g_again = 0;
        g_between = NO;
        g_settled = ![mode isEqualToString:@"run"];   // only a Windows game starts again
        openPlay(url.URL, 100, start);
    });
}

BOOL ShackWindowsGamesSetUp(void) {
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(ShackPlayHostBundleID())];
    return group && [NSFileManager.defaultManager fileExistsAtPath:[group.path stringByAppendingPathComponent:@"Windows/setup.json"]];
}

BOOL ShackWindowsGamesOn(void) {
    NSURL *play = [NSURL URLWithString:[ShackPlayScheme(ShackPlayHostBundleID()) stringByAppendingString:@"://"]];
    return ShackWindowsGamesSetUp() && play && [UIApplication.sharedApplication canOpenURL:play];
}
