#import "MadeiraEngine.h"
#import "MacShackPlay-Swift.h"
#import "PlayActions.h"
#import "PlayDrive.h"
#import "PlayInput.h"
#import "PlayOptions.h"
#import "PlayPads.h"
#import "PlaySetup.h"
#import "PlaySteam.h"
#import "PlaySteamMenu.h"
#import "PlaySound.h"
#import "PlaySwitches.h"
#import "ShackDrive.h"
#import "ShackGameLaunch.h"
#import "ShackHome.h"
#import "ShackHooks.h"
#import "ShackJIT.h"
#import "ShackMask.h"
#import "ShackMetal.h"
#import "ShackPlay.h"
#import "PlayDisplay.h"
#import "ShackSilence.h"
#import "ShackTouchPad.h"
#import "ShackTranslated.h"
#import "ShackVAReport.h"
#import "ShackWatch.h"
#import <AVFAudio/AVFAudio.h>
#import <sys/stat.h>
#import <dlfcn.h>
#import <GameController/GameController.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <stdatomic.h>

// MacShack Play: the frontmost app games run in, so they get Game Mode (8 GB, CPU/GPU priority) while
// MacShack keeps Steam running in the background (docs/windows-games.md).
// MacShack (host/ShackPlay.m) opens <its bundle id>.play://run?exe=... (a Windows program with Madeira's engine,
// play/MadeiraEngine.m), ://probe?minutes=N (the bridge checks, `--play-probe`), ://mac?name=N (a Mac game MacShack
// prepared, host/ShackPlayMac.m) or ://drive (the external drive's folder is chosen here too, host/ShackDrive.h; no program).
// Either way Play meets MacShack through their App Group's Mach service and has it start
// JIT for this pid, reports to Documents/Logs/play-<mode>.txt and the App Group's play-<mode>-play.txt, then goes back to
// MacShack and exits once iOS moves it to the background, so each program gets a fresh process. Play ends through
// ShackExitProcess: once a Mac game's hooks are in, a plain exit is the game's.

static NSString *g_macshack;   // MacShack's bundle id
static NSString *g_mode = @"probe";
static dispatch_queue_t g_queue;
static NSMutableArray<NSString *> *g_report;
static CFAbsoluteTime g_start;
static NSURL *g_group;
static mach_port_t g_session;   // MacShack's session port, once the hello worked
static _Atomic bool g_finished;   // over: leave when iOS moves Play to the background
static _Atomic bool g_quitAsked;  // a Mac game was asked to quit (once)
static _Atomic bool g_gameStarted;  // the game's main was called (ShackStartGuest)
static _Atomic bool g_jitReady;     // its JIT pool is ready: a late word from MacShack's JIT extension changes nothing
static _Atomic bool g_noStart;      // it can't: JIT set-up failed, or this device has too little address space for it
static _Atomic bool g_jitByHand;    // MacShack has no pairing file: the player starts JIT in StikDebug
static BOOL g_steamForGame;      // a Mac game Steam started: its own Steam API (runMacGame)
static mach_port_t g_steamIPC;   // MacShack's Steam ipcserver, for it
static _Atomic bool g_background;   // Play is not in front (another app, e.g. MacShack for Steam's Stop)
static UILabel *g_status;   // main queue
static UIButton *g_home;    // main queue: the way to MacShack's Windows games screen, while no program has started
static NSString *g_frameworks;   // Play's Frameworks: the shims a Mac game links
static BOOL g_screenComing;   // main queue: MacShack had a TV or monitor, and it is not here yet: nothing on the device meanwhile
static NSString *g_gamePrefix;   // a Windows game's own prefix, set once before its engine starts: Stop clears its registry

static void note(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
static void note(NSString *format, ...) {   // from any queue
    va_list ap;
    va_start(ap, format);
    // Masked (host/ShackMask.h), as MacShack's own report is: the report carries the engine's log and the setup script's
    // log, which a game's arguments (an Epic game's exchange code) must not reach through.
    NSString *line = ShackMaskSecrets([[NSString alloc] initWithFormat:format arguments:ap]);
    va_end(ap);
    NSLog(@"[MacShack Play] %@", line);
    NSString *text;
    @synchronized (g_report) {
        [g_report addObject:[NSString stringWithFormat:@"%7.1f s  %@", CFAbsoluteTimeGetCurrent() - g_start, line]];
        text = [g_report componentsJoinedByString:@"\n"];
    }
    NSString *name = [NSString stringWithFormat:@"play-%@", g_mode];
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    [NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:[logs stringByAppendingPathComponent:[name stringByAppendingString:@".txt"]] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    if (g_group) [text writeToURL:[g_group URLByAppendingPathComponent:[name stringByAppendingString:@"-play.txt"]] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

// Words for the player while the game is not there yet; nil: none. Any queue.
static void say(NSString *_Nullable words) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [PlayOverlay setMessage:words];   // a Mac game's splash, which covers the rest
        [WindowsSplash setMessage:words];   // a Windows game's
        g_status.text = words;            // after it, or while it is on a TV: in the middle, between the touch controls
        g_status.textAlignment = NSTextAlignmentCenter;
        CGRect all = g_status.superview.bounds;
        g_status.frame = CGRectInset(all, all.size.width / 4, 0);
        g_status.autoresizingMask |= UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;   // StikDebug may open beside it
        g_status.hidden = !words;
    });
}

// What Game Mode gives the frontmost app: 6 GB at launch, 8 GB once it is on (about 2 s).
static void waitForGameMode(void) {   // g_queue
    for (int waited = 0; ; waited += 2) {
        note(@"limit after %d s: %@", waited, ShackPlayUsage());
        if (ShackPlayLimitMB() >= 7900 || waited >= 20) break;
        sleep(2);
    }
}

// The hello: MacShack's session port (a right that crossed between the apps); MacShack is in the background by now.
static BOOL meetMacShack(void) {   // g_queue
    g_group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(g_macshack)];
    dispatch_async(dispatch_get_main_queue(), ^{ ScreenPointer.group = g_group; });
    NSString *service = ShackPlayService(g_macshack);
    kern_return_t kr = ShackPlayConnect(service.UTF8String, &g_session);
    note(@"Mach service %@: %s (0x%x)%@", service, ShackPlayError(kr), kr,
         kr == KERN_SUCCESS ? [NSString stringWithFormat:@", session port 0x%x received", g_session] : @"");
    return kr == KERN_SUCCESS;
}

// MacShack starts its JIT extension for this pid; the pool setup then waits for the debugger, whoever attaches it.
static void askJIT(void) {   // g_queue
    ShackPlayMessage reply;
    kern_return_t kr = ShackPlayCall(g_session, ShackPlayJIT, 0, 5000, &reply);
    BOOL byHand = kr == KERN_SUCCESS && reply.value == ShackPlayJITByHand;
    note(@"JIT request: %s%@", ShackPlayError(kr), byHand ? @", no pairing file: the player starts it in StikDebug" : @"");
    atomic_store(&g_jitByHand, byHand);
    if (byHand && ![g_mode isEqualToString:@"probe"])   // whose report has the screen
        say(@"This game needs JIT. Enable it for MacShack Play in StikDebug, then come back here.");
}

// The five Amazon names out of a prefix's registry (nothing is written when none is there). A failure is noted: its
// status holds no values.
static void clearAmazon(NSString *_Nullable prefix) {
    NSString *status = prefix ? PlayRegistryEnvironment(prefix, PlayAmazonKeys(), nil) : nil;
    if (status) note(@"registry: %@", status);
}

static void stopEngine(void) {   // before Play ends with a Windows program still running
    NSString *said = MadeiraEngineStop();
    if (said.length) note(@"%@", [said stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]);
}

static void endPlay(void) {
    clearAmazon(g_gamePrefix);   // however the run ends: an Amazon game's settings must not stay in its prefix
    if ([g_mode isEqualToString:@"mac"]) ShackQuickExit(0);   // the game's teardown must not run while its threads do
    ShackExitProcess(0);
}

// Back to MacShack; this process ends when iOS moves it to the background (sceneDidEnterBackground:), or now when it
// is there already (MacShack in front for Steam's Stop: no background event will come). A timer would not do: a
// backgrounded app is suspended within moments.
static BOOL driveMessageUp(void);
static void backToMacShack(void) {   // any queue, once
    if (driveMessageUp() || atomic_exchange(&g_finished, true)) return;   // the message's button comes here again
    if (atomic_load(&g_background)) endPlay();
    NSURL *macshack = [NSURL URLWithString:[ShackPlayMacShackScheme(g_macshack) stringByAppendingString:@"://play-done"]];
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:macshack options:@{} completionHandler:^(BOOL ok) {
            note(@"open MacShack: %@", ok ? @"ok" : @"FAILED");
        }];
    });
}

static NSString *ping(BOOL *answered) {
    if (!MACH_PORT_VALID(g_session)) { *answered = NO; return @"no session"; }
    ShackPlayMessage reply;
    uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    kern_return_t kr = ShackPlayCall(g_session, ShackPlayPing, 0, 5000, &reply);
    double ms = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1e6;
    *answered = kr == KERN_SUCCESS;
    return *answered ? [NSString stringWithFormat:@"MacShack answered in %.2f ms", ms]
                     : [NSString stringWithFormat:@"MacShack DID NOT ANSWER: %s (0x%x) after %.0f ms", ShackPlayError(kr), kr, ms];
}

static void fill(uint64_t *words, size_t bytes, uint64_t seed) {   // xorshift: incompressible, the compressor cannot hide it
    uint64_t x = seed * 0x9E3779B97F4A7C15ull | 1;
    for (size_t i = 0; i < bytes / 8; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; words[i] = x; }
}

// The bridge checks: Game Mode, App Group, Mach, JIT, then memory toward the limit while MacShack must keep answering.
static void runProbe(NSUInteger minutes) {   // g_queue
    note(@"MacShack Play probe: pid %d, MacShack is %@, hold %lu min", getpid(), g_macshack, (unsigned long)minutes);
    waitForGameMode();
    BOOL met = meetMacShack();
    NSString *hello = g_group ? [NSString stringWithContentsOfURL:[g_group URLByAppendingPathComponent:@"play-probe-hello.txt"]
                                                         encoding:NSUTF8StringEncoding error:NULL] : nil;
    note(@"App Group %@: %@", ShackPlayGroup(g_macshack), !g_group ? @"NO CONTAINER (entitlement missing?)" : hello ?: @"container, but no hello from MacShack");
    BOOL answered = NO;
    for (int i = 1; i <= 5 && met; i++) note(@"ping %d: %@", i, ping(&answered));
    if (met) {
        askJIT();
        note(@"%@", [ShackJITCheck(128) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]);
    }
    const size_t step = 256ull << 20;
    NSMutableArray<NSValue *> *chunks = [NSMutableArray array];
    while (os_proc_available_memory() > step + (512ull << 20)) {
        void *p = mmap(NULL, step, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == MAP_FAILED) { note(@"climb: mmap failed: %s", strerror(errno)); break; }
        fill(p, step, chunks.count + 1);
        [chunks addObject:[NSValue valueWithPointer:p]];
        note(@"climb %lu MB: %@; %@", (unsigned long)chunks.count * 256, ShackPlayUsage(), ping(&answered));
        if (!answered && met) break;
    }
    note(@"climb stopped with %lu MB held", (unsigned long)chunks.count * 256);
    for (NSUInteger s = 10; s <= minutes * 60; s += 10) {   // hold like a game, pinging every 10 s
        sleep(10);
        note(@"hold %lu s: %@; %@", (unsigned long)s, ShackPlayUsage(), ping(&answered));
    }
    for (NSValue *chunk in chunks) munmap(chunk.pointerValue, step);
    note(@"freed: %@. Back to MacShack.", ShackPlayUsage());
    backToMacShack();
}

// GameController -> XInput's layout, as Madeira's GamepadInput does it.
static ShackPadState padState(GCExtendedGamepad *p) {
    ShackPadState s = {0};
    s.connected = 1;
    struct { GCControllerButtonInput *b; uint16_t bit; } map[] = {
        {p.dpad.up, 0x0001}, {p.dpad.down, 0x0002}, {p.dpad.left, 0x0004}, {p.dpad.right, 0x0008},
        {p.buttonMenu, 0x0010}, {p.buttonOptions, 0x0020}, {p.leftThumbstickButton, 0x0040},
        {p.rightThumbstickButton, 0x0080}, {p.leftShoulder, 0x0100}, {p.rightShoulder, 0x0200}, {p.buttonHome, 0x0400},
        {p.buttonA, 0x1000}, {p.buttonB, 0x2000}, {p.buttonX, 0x4000}, {p.buttonY, 0x8000},
    };
    for (size_t i = 0; i < sizeof map / sizeof *map; i++) if (map[i].b.isPressed) s.buttons |= map[i].bit;
    int16_t (^axis)(float) = ^int16_t(float v) { return (int16_t)(MIN(MAX(v, -1.f), 1.f) * 32767); };
    s.lx = axis(p.leftThumbstick.xAxis.value); s.ly = axis(p.leftThumbstick.yAxis.value);
    s.rx = axis(p.rightThumbstick.xAxis.value); s.ry = axis(p.rightThumbstick.yAxis.value);
    s.left_trigger = (uint8_t)(MIN(MAX(p.leftTrigger.value, 0.f), 1.f) * 255);
    s.right_trigger = (uint8_t)(MIN(MAX(p.rightTrigger.value, 0.f), 1.f) * 255);
    return s;
}

// Every pad, 120 times a second, to the engine when it changed (main queue: GameController objects live there).
static void startPads(void) {
    static NSTimer *timer;
    static ShackPadState sent[4];
    static BOOL had[4];
    timer = [NSTimer timerWithTimeInterval:1.0 / 120 repeats:YES block:^(__unused NSTimer *t) {
        NSArray<GCController *> *pads = [GCController.controllers filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(GCController *c, id _) { return c.extendedGamepad != nil; }]];
        for (NSUInteger i = 0; i < 4; i++) {
            BOOL has = i < pads.count;
            ShackPadState s = has ? padState(pads[i].extendedGamepad) : (ShackPadState){0};
            if (has == had[i] && (!has || !memcmp(&s, &sent[i], sizeof s))) continue;
            if (!MadeiraEnginePad((NSInteger)i, has ? &s : NULL)) continue;   // kept until the engine takes it
            // For play-input.txt: the buttons and which way each stick leans, when that changes (not every stick sample).
            #define LEAN(v) ((v) > 16000 ? '+' : (v) < -16000 ? '-' : '0')
            NSString *shape = !has ? @"disconnected" : [NSString stringWithFormat:@"buttons 0x%04X left %c%c right %c%c triggers %d %d (%@)", s.buttons,
                LEAN(s.lx), LEAN(s.ly), LEAN(s.rx), LEAN(s.ry), s.left_trigger > 64, s.right_trigger > 64, NSStringFromClass(pads[i].class)];
            static NSString *shapes[4];
            if (![shape isEqualToString:shapes[i]]) { shapes[i] = shape; ShackPlayInputNote([NSString stringWithFormat:@"pad %lu: %@", (unsigned long)i, shape]); }
            had[i] = has; sent[i] = s;
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

// MacShack's on-screen controller over the program while no physical pad is connected (host/TouchControls.swift): its pad
// is a GCController (host/ShackTouchPad.m), so startPads hands it to the program like any pad. Touches outside the
// controls stay the program's (mouse). It leaves too while the player is on a keyboard or mouse, and comes back with a
// finger on the picture (PlayInput.m). Main queue.
static void showTouchControls(UIView *over) {
    TouchControlsView *controls = [[TouchControlsView alloc] initWithFrame:over.bounds];
    controls.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    controls.letsTouchesBy = YES;
    [over addSubview:controls];
    // The controls start hidden and their pad unplugged, until a finger is on the picture or 1.5 s pass with no keyboard
    // or mouse (they showed for a moment at every start, 11-28; GameController reports a keyboard only after this runs).
    // From then on they behave as below.
    __block BOOL touched = NO, padSeen = NO;
    ShackPlayHardwareInputUsed(YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (!touched && !GCKeyboard.coalescedKeyboard && !GCMouse.mice.count) ShackPlayHardwareInputUsed(NO);   // touch only
    });
    void (^update)(NSNotification *) = ^(NSNotification *n) {
        BOOL physical = [GCController.controllers indexOfObjectPassingTest:^BOOL(GCController *c, NSUInteger i, BOOL *stop) {
            return c.extendedGamepad && ![NSStringFromClass(c.class) isEqualToString:@"ShackTouchPadController"];
        }] != NSNotFound;
        if (!ShackPlayHardwareInputInUse()) touched = YES;
        // On keyboard and mouse the controls only hide: their pad stays connected, at rest. Unplugging it under a running
        // game left Megabonk's menu moving down on its own (iPad, 11-13), with nothing else being sent. So do they over a
        // launcher, whose buttons they would cover: a finger is its mouse.
        // While a TV or monitor has the picture, the device has its own controls (ScreenControls.swift).
        controls.hidden = physical || ShackPlayHardwareInputInUse() || MadeiraEngineHasNoPicture() || PlayDisplayView() || g_screenComing;
        if (!physical && touched && !TouchControlsView.isKeys) padSeen = YES;   // with keys instead the game gets none; one that it had stays
        ShackTouchPadSetConnected((!physical && padSeen) || WindowsScreenControls.padPlugged);   // posts its own connect: update runs again and changes nothing
    };
    for (NSNotificationName name in @[GCControllerDidConnectNotification, GCControllerDidDisconnectNotification, ShackPlayHardwareInputChanged, MadeiraEngineScreenChanged, @"PadLayoutsDidChange"])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:update];
    update(nil);
}

// A Windows program's picture: on the device in g_view, on a TV or monitor in PlayDisplay's view.
@interface ShackPlayPicture : UIView
@end
@implementation ShackPlayPicture
+ (Class)layerClass { return CAMetalLayer.class; }
@end

@interface ShackPlayView : UIView
@property (strong) ShackPlayPicture *picture;   // below all else; its touches are this view's
@property (strong) CADisplayLink *link;
@property (strong) id<MTLCommandQueue> commands;
@property (readonly) CGRect pictureRect;
- (void)startClearing;
@end

static ShackPlayView *g_view;   // main queue: full screen; a Windows program draws into its picture's CAMetalLayer

static void placePicture(UIView *in) {
    g_view.picture.frame = in.bounds;
    [in insertSubview:g_view.picture atIndex:0];
}

static NSString *sizeText(CGSize s) { return [NSString stringWithFormat:@"%dx%d", (int)s.width, (int)s.height]; }
static CGSize sizeOf(NSString *text) {   // "WxH"; zero for nil
    NSArray<NSString *> *wh = [text componentsSeparatedByString:@"x"];
    return wh.count == 2 ? CGSizeMake(wh[0].doubleValue, wh[1].doubleValue) : CGSizeZero;
}
// A TV or monitor came, changed or went (view nil).
static void noteDisplay(UIView *view) {
    CGSize p = PlayDisplayPixels();
    if (view) note(@"external screen: %@ at %ld Hz", sizeText(p), (long)PlayGameHz());
    else note(@"external screen gone");
}

// Steam's menu on Guide, for a game Steam started. Any queue.
static void startSteamMenu(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        PlaySteamMenuStart(ShackPlayMacShackScheme(g_macshack), ^(NSString *line) { note(@"%@", line); });
    });
}

// The program's end for Steam (MacShack's stand-in process), once: before going back.
static void reportExit(int status) {
    static _Atomic bool sent;
    if (!MACH_PORT_VALID(g_session) || atomic_exchange(&sent, true)) return;
    ShackPlayMessage reply;
    note(@"exit %d reported to MacShack: %s", status, ShackPlayError(ShackPlayCall(g_session, ShackPlayExited, (uint64_t)status, 5000, &reply)));
}

// The game does not start: `why` for the report, `words` for the player, up long enough to read, then back to MacShack. `status`
// is its end for MacShack and Steam. Any queue, once.
static void doesNotStart(NSString *why, NSString *words, int status) {
    if (atomic_exchange(&g_noStart, true) || atomic_load(&g_finished)) return;
    note(@"%@: the game does not start", why);
    say(words);
    reportExit(status);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, words.length * NSEC_PER_SEC / 20), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ backToMacShack(); });
}

static void jitFailed(NSString *why) {
    doesNotStart([NSString stringWithFormat:@"JIT: %@: no JIT pool", why],
                 atomic_load(&g_jitByHand) ? @"JIT didn't start. Start the game again, then enable JIT for MacShack Play in StikDebug."
                                           : @"JIT didn't start. Keep the device unlocked and LocalDevVPN connected, then start the game again.", 126);
}

// Steam's achievements over the game (AchievementOverlay.swift). `app`: the game's Steam app id, if it has one.
static void showAchievements(NSString *app) {   // g_queue, after the hello
    if (!g_group) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [AchievementOverlay startWithFolder:ShackPlayCards(g_group) notice:ShackPlayCardNotice(g_macshack) app:app.integerValue
                                       over:PlayOverlay.controller.view ?: g_view say:^(NSString *line) { note(@"%@", line); }];
    });
}
static void testAchievements(void) {   // once the game has had a moment to draw
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [AchievementOverlay test]; });
}

// Steam's Stop (ShackPlayQuit) and, until the JIT pool is ready, a failed JIT start (ShackPlayJITFailed) reach Play
// through ping replies.
static void (^g_quit)(void);   // ends the game that runs
static void watchForQuit(void (^quit)(void)) {
    g_quit = quit;
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{
        ShackPlayMessage reply;
        if (ShackPlayCall(g_session, ShackPlayPing, 0, 2000, &reply) != KERN_SUCCESS) return;
        BOOL stop = reply.value == ShackPlayQuit;
        BOOL noJIT = reply.value == ShackPlayJITFailed && !atomic_load(&g_jitReady);
        if (!stop && !noJIT) return;
        dispatch_source_cancel(timer);
        if (stop) quit(); else jitFailed(@"MacShack's JIT extension failed");
    });
    dispatch_resume(timer);
}

// The prefix's Steam folder as NotProton stages it (its compat_run.sh bridge_files): Valve's Windows client files
// (Windows/engine/steam: steamclient64.dll, tier0_s64.dll, ...), which a game's steam_api loads and Play's ntdll detour
// points at lsteamclient. Copied when missing or changed.
static NSString *stagePrefixSteam(NSString *prefix) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *from = [MadeiraEngineDirectory() stringByAppendingPathComponent:@"steam"];   // Valve's files, steam.exe, ... (WindowsKit.swift)
    if (![fm fileExistsAtPath:from]) return @"prefix Steam folder: no Windows/engine/steam (Windows games not set up)";
    NSString *to = [prefix stringByAppendingPathComponent:@"drive_c/Program Files (x86)/Steam"];
    [fm createDirectoryAtPath:to withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableArray *staged = [NSMutableArray array];
    for (NSString *f in [fm contentsOfDirectoryAtPath:from error:nil]) {
        NSString *src = [from stringByAppendingPathComponent:f], *dst = [to stringByAppendingPathComponent:f];
        if ([fm contentsEqualAtPath:src andPath:dst]) continue;
        [fm removeItemAtPath:dst error:NULL];
        if ([fm copyItemAtPath:src toPath:dst error:NULL]) [staged addObject:f];
    }
    return [NSString stringWithFormat:@"prefix Steam folder: %@", staged.count ? [staged componentsJoinedByString:@", "] : @"up to date"];
}

// A game's Steam Input is Steam's work, in MacShack, which gets no pad input behind this app: it reads our pads' state.
static void sharePads(void) {
    ShackPlayMessage reply;
    kern_return_t kr = ShackPlayCall(g_session, ShackPlayPads, 0, 5000, &reply);
    note(@"%@", PlayPadsShare(kr == KERN_SUCCESS ? reply.port.name : MACH_PORT_NULL));
}

// MacShack's Steam for lsteamclient in this process (the Steam API in Windows games): Valve's steamclient set ready,
// its folder for the unix half.
static NSString *steamForWine(void) {   // g_queue, after the hello
    ShackPlayMessage reply;
    kern_return_t kr = ShackPlayCall(g_session, ShackPlaySteamIPC, 0, 5000, &reply);
    NSString *error = nil, *macos = PlaySteamPrepare(g_group, kr == KERN_SUCCESS ? reply.port.name : MACH_PORT_NULL, &error);
    if (!macos) return [@"Steam for lsteamclient: FAILED: " stringByAppendingString:error];
    setenv("STEAM_COMPAT_CLIENT_INSTALL_PATH", macos.fileSystemRepresentation, 1);
    return [@"Steam for lsteamclient: steamclient.dylib in " stringByAppendingString:macos];
}

// What `to` lacks of `from`, recursively (NotProton's merge_user_dir). Links are skipped: Wine's links to unix folders.
static void mergeMissing(NSString *from, NSString *to) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:from error:NULL]) {
        NSString *src = [from stringByAppendingPathComponent:name], *dst = [to stringByAppendingPathComponent:name];
        NSString *type = [fm attributesOfItemAtPath:src error:NULL].fileType;
        BOOL dir = NO;
        if ([type isEqualToString:NSFileTypeSymbolicLink]) continue;
        if (![fm fileExistsAtPath:dst isDirectory:&dir]) [fm copyItemAtPath:src toPath:dst error:NULL];
        else if (dir && [type isEqualToString:NSFileTypeDirectory]) mergeMissing(src, dst);
    }
}

// Steam Cloud keeps a Steam Play game's files under the prefix's users/steamuser (Proton's Wine user; Steam fills it
// before the launch), and Wine takes its user name from USER (HOME is iOS's). As NotProton's lay_out_proton_profile
// (whose Wine user is crossover): steamuser is the profile; an older one (Madeira's madeira) gives it what it lacks,
// stays beside it as <name>.previous, and its name becomes a link to steamuser.
static NSString *useSteamProfile(NSString *prefix) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *users = [prefix stringByAppendingPathComponent:@"drive_c/users"], *profile = [users stringByAppendingPathComponent:@"steamuser"];
    for (NSString *dir in @[@"Desktop", @"Documents", @"Downloads", @"Music", @"Pictures", @"Videos", @"Templates",
                            @"AppData/Local", @"AppData/LocalLow", @"AppData/Roaming"])
        [fm createDirectoryAtPath:[profile stringByAppendingPathComponent:dir] withIntermediateDirectories:YES attributes:nil error:NULL];
    setenv("USER", "steamuser", 1);
    NSMutableArray<NSString *> *merged = [NSMutableArray array];
    for (NSString *name in [fm contentsOfDirectoryAtPath:users error:NULL]) {
        NSString *old = [users stringByAppendingPathComponent:name];
        if ([@[@"steamuser", @"Public"] containsObject:name] || [name hasSuffix:@".previous"] ||
            ![[fm attributesOfItemAtPath:old error:NULL].fileType isEqualToString:NSFileTypeDirectory]) continue;
        mergeMissing(old, profile);
        if ([fm moveItemAtPath:old toPath:[old stringByAppendingString:@".previous"] error:NULL])
            [fm createSymbolicLinkAtPath:old withDestinationPath:@"steamuser" error:NULL];
        [merged addObject:name];
    }
    // After the merge: Steam Cloud's files under XP's folder names reach the Vista folders the game reads.
    return [NSString stringWithFormat:@"Wine user steamuser (Steam Cloud's profile)%@; %@", merged.count
            ? [NSString stringWithFormat:@"; merged %@ into it, kept as .previous", [merged componentsJoinedByString:@", "]] : @"",
            ShackWineProfileLinks(profile)];
}

// One plain file name: a value from the URL joined to a folder never leads outside it or to the folder itself
// ("a/b", "/x", "/", "..", "." are not names).
static BOOL plainName(NSString *name) {
    return name.length > 0 && ![name containsString:@"/"] && ![name isEqualToString:@"."] && ![name isEqualToString:@".."];
}

static void setOption(const char *name, const char *value) { setenv(name, value, 1); }

// A GPU trace on request, for a Windows game that draws wrong: with MTL_CAPTURE_ENABLED=1 in its launch options, an empty
// Documents/Logs/gputrace.request (devicectl copy to) captures about 300 ms of the game's Metal work, several frames, to
// Documents/Logs/frame-<n>.gputrace, opened in Xcode on the Mac. DXMT's own DXMT_CAPTURE_FRAME needs the frame counted in
// advance. Needs MetalCaptureEnabled in project.yml (MacShackPlay's info), off by default: with it every game shows iOS's "GPU capture
// enabled" notice. ponytail: a fixed 300 ms window; frame-exact needs a hook on the drawable, as ShackMetal.m has for Mac games.
static void watchGPUTrace(CAMetalLayer *layer) {
    if (!getenv("MTL_CAPTURE_ENABLED")) return;
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    static dispatch_source_t t;
    t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(t, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    // Also one every 60 s (GPUTRACE_EVERY=<seconds>, 0 for none): devicectl cannot reach the
    // device while some games run (12-04, Waltz and Jam), so the request file cannot be sent mid-game.
    double every = getenv("GPUTRACE_EVERY") ? atof(getenv("GPUTRACE_EVERY")) : 60;
    __block CFAbsoluteTime next = CFAbsoluteTimeGetCurrent() + every;
    dispatch_source_set_event_handler(t, ^{
        BOOL due = every > 0 && CFAbsoluteTimeGetCurrent() >= next;
        if (due) next = CFAbsoluteTimeGetCurrent() + every;
        if (![NSFileManager.defaultManager removeItemAtPath:[logs stringByAppendingPathComponent:@"gputrace.request"] error:NULL] && !due) return;
        // DXMT may take its device from MTLCopyAllDevices, a different object from the system default under the capture
        // layer (11-29: capturing the default recorded nothing); the three are logged.
        id<MTLDevice> all = MTLCopyAllDevices().firstObject, fallback = MTLCreateSystemDefaultDevice(), device = layer.device ?: all;
        note(@"GPU trace: layer %p, all[0] %p, default %p", layer.device, all, fallback);
        // Each capture in its own file, the newest finished one kept: a gameplay capture can hang and never finish
        // (12-04, Waltz and Jam at 5.7 GB), and replacing the last one up front lost the good one with it.
        static int n; static NSString *kept;
        NSString *path = [logs stringByAppendingPathComponent:[NSString stringWithFormat:@"frame-%d.gputrace", ++n]];
        MTLCaptureDescriptor *d = [MTLCaptureDescriptor new];
        d.captureObject = device; d.destination = MTLCaptureDestinationGPUTraceDocument; d.outputURL = [NSURL fileURLWithPath:path];
        NSError *e = nil;
        if (![MTLCaptureManager.sharedCaptureManager startCaptureWithDescriptor:d error:&e]) {
            note(@"GPU trace did not start: %@", e.localizedDescription);
            return;
        }
        note(@"GPU trace started");
        [NSThread sleepForTimeInterval:0.3];
        [MTLCaptureManager.sharedCaptureManager stopCapture];
        note(@"GPU trace written to Documents/Logs/%@", path.lastPathComponent);
        if (kept) [NSFileManager.defaultManager removeItemAtPath:kept error:NULL];
        kept = path;
    });
    dispatch_resume(t);
}

// A developer's copy into the App Group, which devicectl cannot reach: each file under Play's Documents/<folder>
// replaces that file under root before the game starts, once; the file it replaces is kept beside it as <name>.orig
// (the first time only). copy-in/<game folder>/<path>: Steam's library, for a Windows game (an instrumented DLL).
// copy-in-home/<path>: the shared home, for a Mac game (its settings in Library/Application Support/<company>/<game>).
static void copyIn(NSString *folder, NSString *common) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *in = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:folder];
    if (!common.length || ![fm fileExistsAtPath:in]) return;
    for (NSString *rel in [fm enumeratorAtPath:in].allObjects) {
        NSString *from = [in stringByAppendingPathComponent:rel], *to = [common stringByAppendingPathComponent:rel];
        BOOL dir = NO;
        if (![fm fileExistsAtPath:from isDirectory:&dir] || dir || [rel containsString:@".."]) continue;
        NSString *orig = [to stringByAppendingString:@".orig"];
        NSError *e = nil;
        if ([fm fileExistsAtPath:to] && ![fm fileExistsAtPath:orig]) [fm moveItemAtPath:to toPath:orig error:&e];
        else [fm removeItemAtPath:to error:nil];
        BOOL ok = !e && [fm moveItemAtPath:from toPath:to error:&e];
        note(@"%@: %@ -> %@: %@", folder, rel, to, ok ? @"done" : e.localizedDescription);
    }
}

// The shared home (the App Group's Home, where Heroic keeps its files) linked into the game's prefix at C:\macshack\home,
// as Wine cannot open the App Group's folders through Z:. Returns the unix folder, or nil without the App Group.
static NSString *linkHome(NSString *prefix) {
    NSString *ours = [[prefix stringByAppendingPathComponent:@"drive_c"] stringByAppendingPathComponent:@"macshack"];
    NSString *home = [g_group.path stringByAppendingPathComponent:@"Home"], *homeLink = [ours stringByAppendingPathComponent:@"home"];
    [NSFileManager.defaultManager createDirectoryAtPath:ours withIntermediateDirectories:YES attributes:nil error:NULL];
    unlink(homeLink.fileSystemRepresentation);
    if (home && symlink(home.fileSystemRepresentation, homeLink.fileSystemRepresentation)) note(@"home link failed: %s", strerror(errno));
    return home;
}

// A Heroic game's setup steps (play/PlaySetup.h): run in the game's prefix right before it, in this engine start (the
// engine loads once per Play process), as one cmd script that ends with the game. Play's launcher starts cmd as it
// starts steam.exe for a Steam game (windows-kit/helpers/launch.c: whole command lines, and the image-map guard and
// desktop children need). The game's folder is linked in as for any game; the shared home, where Heroic keeps the
// installers it downloads, is linked at C:\macshack\home, as Wine cannot open the App Group's folders through Z:. Returns
// the steps, or nil when none runs (the game then starts directly, as every later launch does).
static NSArray<NSDictionary *> *stageSetup(NSString *setupPath, NSMutableDictionary *request, NSString *install) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *driveC = [request[@"prefix"] stringByAppendingPathComponent:@"drive_c"], *ours = [driveC stringByAppendingPathComponent:@"macshack"];
    NSString *gameDir = [@"C:\\Program Files (x86)\\Steam\\steamapps\\common\\" stringByAppendingString:request[@"game"]];
    [fm createDirectoryAtPath:ours withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in [fm contentsOfDirectoryAtPath:ours error:NULL])
        if ([name hasPrefix:@"status-"] || [name hasPrefix:@"begun-"] || [name hasPrefix:@"setup-"] || [name isEqualToString:@"started.txt"])
            [fm removeItemAtPath:[ours stringByAppendingPathComponent:name] error:NULL];
    NSString *home = linkHome(request[@"prefix"]);
    NSArray *links = @[@[driveC, @"C:"], @[install, gameDir], @[home ?: @"/nonexistent", @"C:\\macshack\\home"]];
    NSArray<NSDictionary *> *steps = PlaySetupRequests(setupPath, request[@"prefix"], links);
    NSUInteger runnable = 0;
    for (NSDictionary *step in steps) if (!step[@"error"]) runnable++;
    note(@"setup: %lu step%@ from %@ (%lu runnable)", (unsigned long)steps.count, steps.count == 1 ? @"" : @"s", setupPath, (unsigned long)runnable);
    // The engine takes a launch's Windows programs from one folder, chosen by the first program's architecture: Play's
    // launcher is x86_64, so arm64ec-windows. Madeira 0.3.23 ships cmd.exe (and regedit.exe) in aarch64-windows only,
    // and the prefix has no system32 copies, so the launcher's CreateProcess of cmd failed and the game never started
    // (12-12, Death's Door). Without cmd there, the steps fail here and the game starts directly. MadeiraEngineDirectory
    // is this run's engine (runGame set MACSHACK_ENGINE first); the D3DMetal engine is a copy of the first with GPTK's
    // Direct3D dlls swapped in (WindowsKit.layOutD3DMetal), so it has the same Windows programs and the same answer.
    NSString *cmd = [MadeiraEngineDirectory() stringByAppendingPathComponent:@"arm64ec-windows/cmd.exe"];
    if (runnable && ![fm fileExistsAtPath:cmd]) {
        NSMutableArray<NSDictionary *> *failed = [NSMutableArray array];
        for (NSDictionary *step in steps) {
            NSMutableDictionary *f = [step mutableCopy];
            if (!step[@"error"]) f[@"error"] = @"this engine has no cmd.exe for x86_64 programs (arm64ec-windows) to run it";
            [failed addObject:f];
        }
        steps = failed;
        runnable = 0;
    }
    if (!runnable) {
        if (steps.count) note(@"%@", PlaySetupRecord(setupPath, steps, ^NSNumber *(NSDictionary *r) { (void)r; return nil; }, nil));
        return nil;
    }
    NSString *launcher = [ours stringByAppendingPathComponent:@"macshack-launch.exe"];
    [fm removeItemAtPath:launcher error:NULL];
    NSError *e = nil;
    if (![fm copyItemAtPath:[MadeiraEngineDirectory() stringByAppendingPathComponent:@"steam/macshack-launch.exe"] toPath:launcher error:&e]) {
        note(@"setup: no launcher (%@): the game starts without its setup", e.localizedDescription);
        return nil;
    }
    NSString *args = request[@"args"];
    NSString *game = [NSString stringWithFormat:@"\"%@\\%@\"%@", gameDir, request[@"run"], args.length ? [@" " stringByAppendingString:args] : @""];
    NSString *script = PlaySetupScript(steps, @"C:\\macshack", request[@"workdir"] ?: gameDir, game, ^(NSString *name, NSData *bytes) {
        [bytes writeToFile:[ours stringByAppendingPathComponent:name] atomically:YES];
    });
    if (![script writeToFile:[ours stringByAppendingPathComponent:@"setup.cmd"] atomically:YES encoding:NSUTF8StringEncoding error:&e]) {
        note(@"setup: script not written (%@): the game starts without its setup", e.localizedDescription);
        return nil;
    }
    setenv("MONO_MACSHACK_LAUNCH", "C:\\windows\\system32\\cmd.exe /c \"C:\\macshack\\setup.cmd\"", 1);
    setenv("MONO_MACSHACK_LAUNCH_DIR", gameDir.UTF8String, 1);
    [request removeObjectForKey:@"args"];
    request[@"run"] = @"C:\\macshack\\macshack-launch.exe";
    request[@"setupStarted"] = [ours stringByAppendingPathComponent:@"started.txt"];   // the first-frame clock starts there (MadeiraEngine.m)
    return steps;
}

// Writes the steps' results back once the script reaches the game (started.txt), so a session that ends any way keeps
// them, or else when the engine returns. The block returned is that last chance; it records once, then copies the
// script's own log (PlaySetupLogName: each step's command line, output and exit status, cmd's errors) into the report.
static void (^watchSetup(NSString *setupPath, NSArray<NSDictionary *> *steps, NSString *prefix))(void) {
    NSString *ours = [prefix stringByAppendingPathComponent:@"drive_c/macshack"];
    static atomic_bool recorded;
    atomic_store(&recorded, false);
    void (^record)(void) = ^{
        if (atomic_exchange(&recorded, true)) return;
        note(@"%@", PlaySetupRecord(setupPath, steps, ^NSNumber *(NSDictionary *r) {
            NSString *text = [NSString stringWithContentsOfFile:[ours stringByAppendingFormat:@"/status-%@.txt", r[@"entry"]] encoding:NSUTF8StringEncoding error:NULL];
            text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            return text.length ? @(text.intValue) : nil;
        }, ^BOOL(NSDictionary *r) {
            return [NSFileManager.defaultManager fileExistsAtPath:[ours stringByAppendingFormat:@"/begun-%@.txt", r[@"entry"]]];
        }));
    };
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(timer, ^{
        if (![NSFileManager.defaultManager fileExistsAtPath:[ours stringByAppendingPathComponent:@"started.txt"]]) return;
        note(@"setup: the steps are over, the game starts");
        record();
        dispatch_source_cancel(timer);
    });
    dispatch_resume(timer);
    return ^{
        dispatch_source_cancel(timer);
        record();
        // cmd writes in the console's code page; an installer's output can run long, so its end only.
        NSData *log = [NSData dataWithContentsOfFile:[ours stringByAppendingPathComponent:PlaySetupLogName]];
        BOOL ran = log && [log rangeOfData:[@"cmd runs the setup script" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, log.length)].location != NSNotFound;
        if (log.length > 8000) log = [log subdataWithRange:NSMakeRange(log.length - 8000, 8000)];
        NSString *text = log ? [[NSString alloc] initWithData:log encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:log encoding:NSISOLatin1StringEncoding] : nil;
        note(@"--- C:\\macshack\\%@%@\n%@", PlaySetupLogName, ran ? @"" : @" (cmd never ran the script)", text ?: @"(not written)");
    };
}

// iPadOS can close the drive under a big game (ShackPlayDriveOptions), which then hangs, or quits a second later: told here, and
// Play waits for the player's tap before it goes back. The next start of a Windows game (its folder on the device) asks for less.
static NSString *g_drivePath, *g_driveCompat;      // set once, before the game runs
static _Atomic int g_driveMessage;                 // 0: none, 1: up, 2: read
static _Atomic bool g_driveBack;                   // the game is over: the button goes back
static BOOL driveGone(void) {
    struct stat info;
    return g_drivePath && stat(g_drivePath.fileSystemRepresentation, &info);
}
static void driveMessageRead(void) {
    atomic_store(&g_driveMessage, 2);
    if (atomic_load(&g_driveBack)) backToMacShack();
}
static void tellDriveGone(int why) {   // any queue, once
    int none = 0;
    if (!atomic_compare_exchange_strong(&g_driveMessage, &none, 1)) return;
    BOOL less = ShackPlayDriveDropped(g_driveCompat);
    note(@"external drive: gone while the game runs (%s), %llu MB left for the game%@", strerror(why), (unsigned long long)os_proc_available_memory() >> 20,
         less ? @"; less graphics memory from its next start" : @"");
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *words = [@"Its connection was lost. iPadOS also closes a drive by itself when a big game leaves too little memory. The game can't go on without it.\n\n"
                           "Unplug the drive, plug it in again and start the game." stringByAppendingString:
                           less ? @" It then gets less graphics memory, unless you chose an amount yourself." :
                           @" If this keeps happening, the game needs too much memory to run from a drive: install it on this device."];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The external drive is gone" message:words preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            if (!atomic_load(&g_driveBack)) { if (g_quit) g_quit(); else atomic_store(&g_driveBack, true); }      // it still hangs there
            driveMessageRead();
        }]];
        UIViewController *over = PlayOverlay.controller ?: g_view.window.rootViewController;   // a Mac game's window replaces g_view, and its splash covers that
        while (over.presentedViewController) over = over.presentedViewController;
        if (over) [over presentViewController:alert animated:YES completion:nil];
        else driveMessageRead();
    });
}
static BOOL driveMessageUp(void) {
    if (atomic_load(&g_background) || atomic_load(&g_finished)) return NO;     // nobody would see it
    atomic_store(&g_driveBack, true);
    if (driveGone()) tellDriveGone(errno);                                     // the game was quicker than the look below
    return atomic_load(&g_driveMessage) == 1;
}
static void watchDrive(NSString *path, NSString *compat) {   // g_queue
    static dispatch_source_t timer;
    static int away;
    g_driveCompat = compat;
    g_drivePath = path;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{
        BOOL gone = driveGone();
        int why = errno;
        away = gone ? away + 1 : 0;
        if (away < 2 || atomic_load(&g_background)) return;                     // shown once Play is in front
        dispatch_source_cancel(timer);
        tellDriveGone(why);
    });
    dispatch_resume(timer);
}

// A game on the external drive (query drive): Play's own access to it, before anything reads the game. NO: MacShack is told.
static BOOL openDrive(NSDictionary<NSString *, NSString *> *query) {   // g_queue
    NSString *library = query[@"drive"];   // ShackDrive.h's id
    if (!library) return YES;
    NSError *error = nil;
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(g_macshack)];
    dispatch_async(dispatch_get_main_queue(), ^{ ScreenPointer.group = g_group; });
    NSURL *drive = group ? [ShackDrive openLibrary:library inGroup:group play:YES error:&error] : nil;
    char real[PATH_MAX];
    note(@"external drive: %@%@", drive.path ?: error.localizedDescription, !drive || realpath(drive.fileSystemRepresentation, real) ? @"" : @" (realpath can't follow it)");
    if (drive) { watchDrive(drive.path, query[@"compat"]); return YES; }
    if (meetMacShack()) reportExit(ENODEV);
    backToMacShack();
    return NO;
}

static BOOL isLocalGame(NSDictionary<NSString *, NSString *> *query) { return [query[@"compat"].stringByDeletingLastPathComponent.lastPathComponent isEqualToString:@"LocalGames"]; }
static NSString *gameName(NSDictionary<NSString *, NSString *> *query) { return (isLocalGame(query) ? query[@"compat"] : query[@"install"]).lastPathComponent; }   // nil: a test program

// A Windows game's start screen, with its picture: what LocalGames took from the program, or the art Steam keeps for it.
static void showSplash(NSDictionary<NSString *, NSString *> *query) {   // g_queue
    NSString *compat = query[@"compat"], *install = query[@"install"];
    if (!compat.length || !install.length) return;   // a test program
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL local = isLocalGame(query);
    NSString *picture = local ? [compat stringByAppendingPathComponent:@"icon.png"] : nil;
    if (!local && query[@"steam"].length && query[@"appid"].integerValue > 0) {
        NSURL *group = [fm containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(g_macshack)];
        NSURL *art = [group URLByAppendingPathComponent:[@"Home/Library/Application Support/Steam/appcache/librarycache/" stringByAppendingString:@(query[@"appid"].integerValue).stringValue]];
        NSArray<NSURL *> *files = art ? [fm enumeratorAtURL:art includingPropertiesForKeys:nil options:0 errorHandler:nil].allObjects : @[];
        for (NSString *name in @[@"library_600x900.jpg", @"library_capsule.jpg", @"header.jpg"])
            for (NSURL *file in files) if (!picture && [file.lastPathComponent isEqualToString:name]) picture = file.path;
    }
    if (![fm fileExistsAtPath:picture ?: @""]) picture = nil;
    NSString *name = gameName(query);
    dispatch_async(dispatch_get_main_queue(), ^{
        [WindowsSplash showWithName:name picture:picture on:PlayDisplayView() ?: g_view screenComing:g_screenComing];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:MadeiraEngineFirstPicture object:nil queue:nil usingBlock:^(NSNotification *n) { [WindowsSplash firstFrame]; }];
        // A launcher or a message needs the player. Many games show an empty window for a moment before they draw: not for that.
        [center addObserverForName:MadeiraEngineScreenChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
            if (MadeiraEngineHasNoPicture()) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (MadeiraEngineHasNoPicture()) [WindowsSplash endAfter:0];
            });
        }];
    });
}

static void keepRunning(void);
static void runGame(NSDictionary<NSString *, NSString *> *query) {   // g_queue
    // Before anything asks MadeiraEngineDirectory: which engine this run loads.
    if ([query[@"engine"] isEqualToString:@"d3dm"]) setenv("MACSHACK_ENGINE", "d3dm", 1); else unsetenv("MACSHACK_ENGINE");
    note(@"MacShack Play: %@ (pid %d), MacShack is %@, engine %@", query[@"exe"], getpid(), g_macshack, MadeiraEngineDirectory().lastPathComponent);
    if (!openDrive(query)) return;
    showSplash(query);
    if (!query[@"drive"]) copyIn(@"copy-in", [query[@"install"] stringByDeletingLastPathComponent]);
    // The test program (not an absolute path) and the result file are names in a folder of Play's own.
    NSString *exe = query[@"exe"] ?: @"cube-x64.exe", *resultName = query[@"result"];
    if ((resultName.length && !plainName(resultName)) || (![exe hasPrefix:@"/"] && !plainName(exe))) {
        note(@"refused: exe (unless an absolute path) and result must each be one plain file name");
        if (meetMacShack()) reportExit(EINVAL);   // as a program's end: MacShack and Steam's stand-in process stop waiting for it
        backToMacShack();
        return;
    }
    waitForGameMode();
    AVAudioSession *session = AVAudioSession.sharedInstance;   // mixable: MacShack's own (silent) audio keeps it running
    NSError *error = nil;
    BOOL audio = [session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault
                              options:AVAudioSessionCategoryOptionMixWithOthers error:&error] && [session setActive:YES error:&error];
    note(@"audio session (playback, mix with others): %@", audio ? @"active" : error.localizedDescription);
    PlaySoundFollow(^(NSString *line) { note(@"%@", line); });
    // <App Group>/LocalGames/<Name>. Its Stop is in MacShack, so Play must go on behind it, also with a program that is silent.
    BOOL isLocal = isLocalGame(query);
    if (isLocal) {
        keepRunning();
        [NSNotificationCenter.defaultCenter addObserverForName:MadeiraEngineScreenChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
            static BOOL told;
            if (MadeiraEngineStaysBlack() == told) return;
            told = !told;
            say(told ? @"Still black? The game may still be loading.\nWithout 3D it can't fill the whole screen here: in MacShack, hold its tile and tap "
                        "Stop, then try a larger Resolution there, or set the game to run in a window." : nil);
        }];
    }
    BOOL met = meetMacShack();
    // iOS lays out each process anew, and one in five leaves no large piece for the engine's code: a second one likely does.
    NSString *shortOf = query[@"compat"].length ? MadeiraEnginePoolSpaceIsShort(exe) : nil;
    BOOL again = met && shortOf && query[@"again"].intValue < MadeiraEngineStartsAgain(exe);
    if (shortOf) note(@"too little address space in one piece for the engine's code (%@)%@", shortOf, again ? @": Play starts once more" : @"");
    if (again) {
        reportExit(ShackPlayAgain);
        backToMacShack();
        return;
    }
    if (met) { askJIT(); watchForQuit(^{
        note(@"MacShack asked the program to stop");
        stopEngine();
        clearAmazon(g_gamePrefix);   // Stop ends Play without the run's own clear after the engine
        reportExit(0);
        if (atomic_load(&g_background)) ShackExitProcess(0);   // MacShack is in front already (its Stop): just end
        backToMacShack();
    }); }
    if (query[@"steam"].length) { note(@"%@", steamForWine()); sharePads(); startSteamMenu(); }
    if (met) showAchievements(query[@"appid"]);
    if (query[@"winedebug"].length) setenv("WINEDEBUG", query[@"winedebug"].UTF8String, 1);   // Wine's debug channels, for a diagnosis
    note(@"%@", ShackVAReport());
    NSString *install = query[@"install"], *compat = query[@"compat"];
    NSString *test = [MadeiraEngineDirectory() stringByAppendingPathComponent:exe];   // nil without the App Group
    BOOL testIsDirectory = NO,
         testIsFile = [NSFileManager.defaultManager fileExistsAtPath:test isDirectory:&testIsDirectory] && !testIsDirectory;
    NSMutableDictionary *request = [@{@"run": exe, @"hud": @(query[@"hud"] != nil)} mutableCopy];
    if (query[@"args"].length) request[@"args"] = query[@"args"];
    for (NSString *key in @[@"jitMB", @"seconds"]) if (query[key].length) request[key] = @(query[key].doubleValue);
    if (compat.length && install.length && [exe hasPrefix:[install stringByAppendingString:@"/"]]) {
        // A Steam game (Steam Play): its own prefix in its compatdata, its folder linked in, its Steam identity.
        request[@"game"] = install.lastPathComponent;
        request[@"gameDir"] = install;
        request[@"gameExe"] = exe;   // its header: a .exe fixed at its link base gets a smaller pool (MadeiraEngine.m)
        request[@"run"] = [[exe substringFromIndex:install.length + 1] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
        request[@"prefix"] = g_gamePrefix = [compat stringByAppendingPathComponent:@"pfx"];
        request[@"saveRegistry"] = @(isLocal);   // ponytail: Heroic's games need it too, once it has been seen working on a device
        note(@"%@", useSteamProfile(request[@"prefix"]));
        // The five Amazon names out of the registry first, for every start: an earlier game's values must not stay.
        clearAmazon(request[@"prefix"]);
        NSDictionary<NSString *, NSString *> *amazon = nil;
        NSUInteger leftOut = 0;
        if (query[@"amazon"].length) {
            // nile's variables for an Amazon game, from the file the host wrote (not the URL: the account's name and
            // entitlement id stay out of logs). The engine filters the Unix environment, so they go in the prefix's
            // registry; only nile's SDK folder is linked (C:\macshack\amazon), not the whole home. Counts only in the note.
            NSString *parent = g_group ? PlayAmazonFuelParent(query[@"amazon"], [g_group.path stringByAppendingPathComponent:@"Home"]) : nil;
            NSString *link = nil;
            if (parent) {
                NSString *ours = [[request[@"prefix"] stringByAppendingPathComponent:@"drive_c"] stringByAppendingPathComponent:@"macshack"];
                link = [ours stringByAppendingPathComponent:@"amazon"];
                [NSFileManager.defaultManager createDirectoryAtPath:ours withIntermediateDirectories:YES attributes:nil error:NULL];
                unlink(link.fileSystemRepresentation);
                if (symlink(parent.fileSystemRepresentation, link.fileSystemRepresentation)) {
                    note(@"amazon link failed: %s", strerror(errno));
                    parent = nil;
                }
            }
            amazon = PlayAmazonEnvironment(query[@"amazon"], parent ? @[@[parent, @"C:\\macshack\\amazon"]] : @[], &leftOut);
            [NSFileManager.defaultManager removeItemAtPath:query[@"amazon"] error:NULL];
        }
        // Written once the engine has seeded the prefix and before its Wine server starts (MadeiraEngine.m): a new
        // prefix's first start extracts Madeira's template, whose registry files would replace what is written now.
        NSString *prefix = request[@"prefix"];
        void (^write)(void) = ^{   // a strong block variable: copied off the stack, as it outlives this scope
            note(@"%@", ShackWineVCRuntime(prefix));
            const char *pad = getenv("MADEIRA_DINPUT_PAD");   // set from the game's options since
            if (pad && *pad == '1') note(@"%@", ShackWineXboxPad(prefix));
            if (!amazon) return;
            NSString *registry = PlayRegistryEnvironment(prefix, PlayAmazonKeys(), amazon);
            note(@"Amazon: %lu settings set (values not shown)%@%@", (unsigned long)(registry ? 0 : amazon.count),
                 leftOut ? [NSString stringWithFormat:@", %lu folder(s) left out", (unsigned long)leftOut] : @"",
                 registry ? [@"; registry: " stringByAppendingString:registry] : @"");
        };
        request[@"beforeServer"] = write;
        // Madeira's video decoder hands frames over in one format, and Media Foundation here has no converter (no
        // msvproc): it must be the one the game's sink asks for. GameMaker's (data.win beside the game) takes YUY2; with
        // ARGB32 its intro never ended (Victory Heat Rally). ARGB32 for the rest (Unity 6: Kami Quest). madeira.cfg's
        // env.* still win: Madeira reads them first.
        BOOL gameMaker = [NSFileManager.defaultManager fileExistsAtPath:[exe.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"data.win"]];
        setenv("MADEIRA_WG_VIDEO_FORMAT", gameMaker ? "yuy2" : "argb32", 1);
        setenv("MADEIRA_WG_64BIT", "1", 0);   // Madeira's ARM64EC winegstreamer for 64-bit games (it binds it only so)
        // A Heroic game that starts in a folder below its own (GOG's workingDir): Madeira's working folder there.
        NSString *workdir = query[@"workdir"];
        if ([workdir hasPrefix:[install stringByAppendingString:@"/"]])
            request[@"workdir"] = [NSString stringWithFormat:@"C:\\Program Files (x86)\\Steam\\steamapps\\common\\%@\\%@", request[@"game"],
                                   [[workdir substringFromIndex:install.length + 1] stringByReplacingOccurrencesOfString:@"/" withString:@"\\"]];
        if (query[@"appid"].length) {
            request[@"steamAppID"] = query[@"appid"];
            setenv("SteamAppId", query[@"appid"].UTF8String, 1);
            setenv("SteamGameId", query[@"appid"].UTF8String, 1);
        }
    } else if ([exe hasPrefix:@"/"]) {
        // Under a drive_c (Play's own prefix, Documents/wine): its C: path. Else Wine's Z:, which is /; Madeira 0.3.4
        // no longer opens a program there ("failed to open").
        NSRange c = [exe rangeOfString:@"/drive_c/"];
        NSString *path = c.length ? [@"C:/" stringByAppendingString:[exe substringFromIndex:NSMaxRange(c)]] : [@"Z:" stringByAppendingString:exe];
        request[@"run"] = [path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
    } else if (testIsFile) {
        // a test program (a file) from the kit (Windows/engine): Wine cannot open the App Group's folder via Z:
        NSString *driveC = [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
                             stringByAppendingPathComponent:@"wine"] stringByAppendingPathComponent:@"drive_c"];
        [NSFileManager.defaultManager createDirectoryAtPath:driveC withIntermediateDirectories:YES attributes:nil error:NULL];
        [NSFileManager.defaultManager removeItemAtPath:[driveC stringByAppendingPathComponent:exe] error:NULL];
        [NSFileManager.defaultManager copyItemAtPath:test toPath:[driveC stringByAppendingPathComponent:exe] error:NULL];
        request[@"run"] = [@"C:\\" stringByAppendingString:exe];
    }
    if (query[@"steam"].length) setenv("WINEDLLOVERRIDES", "steamclient=n;steamclient64=n;lsteamclient=b", 1);   // NotProton's
    // An app's free address space lies between 448 GB and the end of its map, 512 GB. On some devices that is 454: no room for the
    // 48 GB in one piece that some games begin with. The engine refused them there, too, which then says nothing.
    task_vm_info_data_t map; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    BOOL room = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&map, &count) != KERN_SUCCESS || map.max_address >= 512ull << 30;
    // A Steam game's settings (its launch options' KEY=VALUE tokens, Properties > Compatibility): the engine's own
    // variables are set before Play's defaults in MadeiraEngineRun, which never replace one that is set.
    // A test run's (--play-options) are the same tokens, without a per-game file.
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0], *options = query[@"options"];
    if (request[@"game"])
        options = ShackPlayOptionsFor(exe, options, compat, room ? [docs stringByAppendingPathComponent:@"madeira-log.txt"] : nil, ^(NSString *line) { note(@"%@", line); });
    if (request[@"game"] && query[@"drive"].length) options = ShackPlayDriveOptions(options, compat);
    ShackPlayApplyOptions(options, request, request[@"game"] ? [compat stringByAppendingPathComponent:@"macshack-game.cfg"] : nil, setOption);
    if (options.length) note(@"settings: %@", options);
    if (!room && [options containsString:@"MACSHACK_BIGBLOCK=1"]) {
        doesNotStart(@"no 48 GB of address space in one piece", @"This game can't run on this device. It wants more address space in one piece "
                     "than iOS gives an app here, as games made with Unreal Engine 5.8 or later do.", ENOMEM);
        return;
    }
    note(@"%@", PlayDisplayWait(0.3));
    __block CAMetalLayer *layer;
    dispatch_sync(dispatch_get_main_queue(), ^{
        layer = (CAMetalLayer *)g_view.picture.layer;   // its Metal HUD was settled before the layer was made (willConnectToSession)
        startPads();
        ShackPlayInputStart(g_view);   // a hardware keyboard, mouse, trackpad
        CGSize display = PlayDisplayPixels();
        if (request[@"game"] && display.width) {   // on a TV or monitor: its shape
            request[@"screen"] = sizeText(ShackPlayDisplayScreen(display, UIScreen.mainScreen.bounds.size, sizeOf(request[@"screen"]), ShackPlayDisplayPixels(display)));
        } else if (request[@"game"] && !request[@"screen"]) {   // nothing chose a size: this screen's shape, so the picture fills it
            CGSize size = ShackPlayDefaultScreen(UIScreen.mainScreen.bounds.size, isLocal);
            request[@"screen"] = sizeText(size);
        }
    });
    if (request[@"game"]) {
        note(@"screen %@", request[@"screen"]);
        __block CGSize device;
        dispatch_sync(dispatch_get_main_queue(), ^{ device = ShackPlayDefaultScreen(UIScreen.mainScreen.bounds.size, isLocal); PlayDisplayLetTurn(); });
        NSString *args = ShackPlayUnityArguments(exe, request[@"args"], request[@"screen"], sizeText(device), compat);
        if (args && ![args isEqual:request[@"args"]]) { request[@"args"] = args; note(@"another screen than last time: %@", args); }
        // The engine writes the registry, where the game keeps it, every 30 s.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ ShackPlayRememberScreen(request[@"screen"], compat); });
    }
    if (query[@"shim"].length) {
        // NotProton's launch (compat_run.sh): steam.exe with the program as its arguments; it sets ActiveProcess and
        // Steam's registry, logs on through steamclient64 (lsteamclient), starts the program and waits for it.
        // The command line goes whole to Play's launcher (windows-kit/helpers/launch.c), in MONO_MACSHACK_LAUNCH, with the
        // game's folder as the working folder: it makes the desktop that steam.exe and the game need and sets the
        // loader's guard before it starts steam.exe.
        NSString *args = request[@"args"], *dir = request[@"game"]
            ? [@"C:\\Program Files (x86)\\Steam\\steamapps\\common\\" stringByAppendingString:request[@"game"]] : @"C:\\";
        NSString *program = request[@"game"] ? [NSString stringWithFormat:@"%@\\%@", dir, request[@"run"]] : request[@"run"];
        setenv("MONO_MACSHACK_LAUNCH", [NSString stringWithFormat:@"\"C:\\Program Files (x86)\\Steam\\steam.exe\" \"%@\"%@", program,
                                        args.length ? [@" " stringByAppendingString:args] : @""].UTF8String, 1);
        setenv("MONO_MACSHACK_LAUNCH_DIR", dir.UTF8String, 1);
        [request removeObjectForKey:@"args"];
        request[@"run"] = @"C:\\Program Files (x86)\\Steam\\macshack-launch.exe";
        if (!request[@"steamAppID"] && query[@"appid"].length) request[@"steamAppID"] = query[@"appid"];
        request[@"wineDefaultShutdown"] = @YES;   // steam.exe exits once the game has (MadeiraEngine.m)
    }
    NSArray<NSDictionary *> *setup = request[@"game"] && query[@"setup"].length ? stageSetup(query[@"setup"], request, install) : nil;
    if (query[@"steam"].length)
        note(@"%@", stagePrefixSteam(request[@"prefix"] ?: [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
                                                            stringByAppendingPathComponent:@"wine"]));
    NSString *result = query[@"result"].length ? [[request[@"prefix"] ?: [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0]
                        stringByAppendingPathComponent:@"wine"] stringByAppendingPathComponent:@"drive_c"] stringByAppendingPathComponent:query[@"result"]] : nil;
    if (result) [NSFileManager.defaultManager removeItemAtPath:result error:NULL];
    watchGPUTrace(layer);
    void (^recordSetup)(void) = setup ? watchSetup(query[@"setup"], setup, request[@"prefix"]) : nil;
    BOOL testCard = [[options componentsSeparatedByString:@" "] containsObject:@"MACSHACK_ACHIEVEMENT_TEST=1"];
    request[@"poolReady"] = ^BOOL {
        atomic_store(&g_jitReady, true);
        if (atomic_load(&g_finished) || atomic_load(&g_noStart)) return NO;   // stopped, or JIT failed, while waiting
        say(nil);
        dispatch_async(dispatch_get_main_queue(), ^{ [WindowsSplash endAfter:60]; });   // whatever the program does by then
        if (testCard) testAchievements();
        return YES;
    };
    NSString *report = MadeiraEngineRun(request, layer);
    note(@"%@", report);
    clearAmazon(request[@"prefix"]);   // the game's settings out again
    if (recordSetup) recordSetup();
    if (result) note(@"C:\\%@:\n%@", query[@"result"], [NSString stringWithContentsOfFile:result encoding:NSUTF8StringEncoding error:NULL] ?: @"(not written)");
    if (!atomic_load(&g_jitReady) && [report containsString:@"no JIT pool"]) jitFailed(@"no debugger attached in time");
    if (atomic_load(&g_noStart)) return;   // jitFailed goes back, once its message has been read
    reportExit(0);
    backToMacShack();
}

// The home screen, while no program has started (Play opened by hand, or by MacShack's "Open MacShack Play"):
// whether Windows games are set up, and a button to MacShack's Windows games screen. Setup lives there: MacShack holds
// the signing certificate and Steam. Idempotent: the button is made once, the texts are read again each call (on coming
// back from MacShack after the setup).
static void showHome(UIView *view) {
    if (g_home.hidden) return;   // a run has the screen (start)
    BOOL ready = [NSFileManager.defaultManager fileExistsAtPath:[MadeiraEngineDirectory().stringByDeletingLastPathComponent stringByAppendingPathComponent:@"setup.json"]];
    g_status.text = ready ? @"MacShack Play\nWindows games are set up. Start them in MacShack: from Steam, Heroic or Local Games."
                          : @"MacShack Play\nWindows games are not set up yet.";
    if (!g_home) {
        g_home = [UIButton buttonWithType:UIButtonTypeSystem];
        g_home.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
        g_home.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin;
        [g_home addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            NSURL *url = [NSURL URLWithString:[ShackPlayMacShackScheme(g_macshack) stringByAppendingString:@"://windows-games"]];
            [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        }] forControlEvents:UIControlEventTouchUpInside];
        [view addSubview:g_home];
    }
    [g_home setTitle:ready ? @"Windows games in MacShack" : @"Set up Windows games" forState:UIControlStateNormal];
    [g_home sizeToFit];
    g_home.center = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMaxY(view.bounds) - 80);
}

// MacShack starts afresh (Steam runs once per process, and iOS lets no app restart itself): it opens this app, hears that
// it is here and ends, and is opened again.
static void bounce(void) {   // g_queue
    if (!meetMacShack()) { backToMacShack(); return; }   // MacShack stays as it is and says so when its wait is over
    reportExit(0);
    sleep(1);   // MacShack ends on that report
    backToMacShack();
}

// The game is asked to quit as the Mac's Quit does (it saves first); if it has not ended 15 s later Play ends it. Before
// its main was called (JIT set-up) there is nothing to save: Play ends now. From the island menu's Quit or Steam's Stop;
// any queue.
static void askGameToQuit(NSString *why) {
    if (atomic_load(&g_finished) || atomic_exchange(&g_quitAsked, true)) return;
    if (!atomic_load(&g_gameStarted)) {
        note(@"%@ before the game started: Play ends", why);
        reportExit(0);
        backToMacShack();
        return;
    }
    void (*quit)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "ShackAppKitRequestQuit");   // libShackAppKit
    note(@"%@: asking the game to quit%@", why, quit ? @"" : @" (no ShackAppKitRequestQuit)");
    if (quit) dispatch_async(dispatch_get_main_queue(), ^{ quit(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (atomic_load(&g_finished)) return;
        note(@"the game did not quit within 15 s: Play ends it");
        note(@"%@", ShackHomePrefsSync());
        reportExit(-2);
        backToMacShack();
    });
}
void PlayRequestGameQuit(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ askGameToQuit(@"the island menu's Quit"); });
}
int PlayFrameCap(void) { return ShackMetalFrameCap(); }
// MacShack reads the note when the game ends and keeps it as `fpsCap.<Name>` (ShackPlay.m): Play cannot write its settings.
void PlaySetFrameCap(int fps) {
    ShackMetalSetFrameCap(fps);
    note(@"frame cap %d from the island menu", fps);
    [@(fps).stringValue writeToURL:[g_group URLByAppendingPathComponent:@"Launch/fpsCap.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}
void PlayToggleKeyboard(void) {
    void (*toggle)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "ShackAppKitToggleKeyboard");   // libShackAppKit
    if (toggle) toggle();
}

// Silence (host/ShackSilence.h) from Play's start until the game's first frame (a Mac game's; for one of Local Games'
// Windows games as long as it runs), so Stop reaches Play while MacShack is in front during JIT set-up and loading. Then
// the game's own audio keeps Play running.
static void keepRunning(void) {   // g_queue
    ShackSilenceStart(dispatch_get_main_queue(), ^(NSString *said) { note(@"keep-alive audio (playback, mix with others): %@", said); });
    [NSNotificationCenter.defaultCenter addObserverForName:@"ShackGameFirstFrame" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        ShackSilenceStop();   // ShackMetal.m: the game draws, its own audio is up or coming
    }];
}

// The shims a game's own images link, loaded before the game.
static void loadShims(void) {
    for (NSString *n in @[@"AppKit", @"Carbon", @"CG", @"CV", @"IOKit", @"CoreAudio", @"AudioToolbox", @"OpenGL", @"Security", @"AVFoundation", @"System"]) {
        NSString *path = [g_frameworks stringByAppendingFormat:@"/libShack%@.dylib", n];
        if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL)) note(@"shim %@: %s", n, dlerror());
    }
}

static void showMacGameOn(UIView *view) {   // main queue
    void (*show)(UIView *) = (void (*)(UIView *))dlsym(RTLD_DEFAULT, "ShackAppKitSetDisplayView");   // libShackAppKit; not loaded yet: loadShims' caller
    if (show) show(view);
    [PlayOverlay drawPointer];
}
// On a TV or monitor a Mac game gets a virtual display (SHACK_DISPLAY_SIZE) of its shape, 1440 lines high at most, and no more
// pixels than its render scale gives it on the device.
static NSDictionary *launchForDisplay(NSDictionary *launch) {   // main queue
    CGSize display = PlayDisplayPixels(), device = UIScreen.mainScreen.bounds.size;
    if (!launch || !display.width) return launch;
    double scale = [launch[@"renderScale"] doubleValue], most = ShackPlayDisplayPixels(display);
    if (scale > 0) most = MIN(most, device.width * device.height * scale * scale);
    NSMutableDictionary *with = [launch mutableCopy];
    with[@"displaySize"] = sizeText(ShackPlayDisplayScreen(display, device, sizeOf(launch[@"displaySize"]), most));
    note(@"screen %@", with[@"displaySize"]);
    return with;
}

// A Mac game MacShack prepared for Play (host/ShackPlayMac.m), started from its launch note (ShackGameLaunch.m), its end
// reported to MacShack, then back.
static void runMacGame(NSDictionary<NSString *, NSString *> *query) {   // g_queue
    note(@"MacShack Play: Mac game %@ (pid %d), MacShack is %@", query[@"name"], getpid(), g_macshack);
    if (!openDrive(query)) return;   // before the splash, which shows the game's icon
    g_group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(g_macshack)];   // before the hello: the splash needs the note
    dispatch_async(dispatch_get_main_queue(), ^{ ScreenPointer.group = g_group; });
    NSDictionary *launch = g_group ? [NSDictionary dictionaryWithContentsOfURL:[g_group URLByAppendingPathComponent:@"Launch/current.plist"]] : nil;
    copyIn(@"copy-in-home", [g_group.path stringByAppendingPathComponent:@"Home"]);
    if (launch[@"app"]) dispatch_sync(dispatch_get_main_queue(), ^{   // the splash at once; the island menu and touch
        [PlayOverlay showWithName:query[@"name"] ?: @"" app:launch[@"app"] screenComing:query[@"tv"] != nil];   // controls with it, before the game looks for pads
        PlayDisplayStart(PlayOverlay.controller, ^(UIView *view) { noteDisplay(view); showMacGameOn(view); [PlayOverlay screenChanged:view]; });
    });
    keepRunning();
    PlaySoundFollow(^(NSString *line) { note(@"%@", line); });
    waitForGameMode();
    MadeiraEngineReleasePoolSpace();   // no Madeira pool will come: the space is the game's
    BOOL met = meetMacShack();
    if (met) watchForQuit(^{ askGameToQuit(@"Steam's Stop"); });
    if (!launch) {
        note(@"refused: no launch note");
        if (met) reportExit(EINVAL);
        backToMacShack();
        return;
    }
    note(@"%@", ShackVAReport());
    // The note's environment: MacShack's SHACK_* variables from a store's launch (Steam's or Heroic's), and Steam's own.
    NSDictionary<NSString *, NSString *> *env = [launch[@"env"] isKindOfClass:NSDictionary.class] ? launch[@"env"] : @{};
    for (NSString *key in env) if ([env[key] isKindOfClass:NSString.class]) setenv(key.UTF8String, env[key].UTF8String, 1);
    if ([launch[@"steam"] boolValue]) {   // a game Steam started: its own Steam API
        ShackPlayMessage reply;
        kern_return_t kr = met ? ShackPlayCall(g_session, ShackPlaySteamIPC, 0, 5000, &reply) : MACH_SEND_INVALID_DEST;
        if (met) sharePads();
        startSteamMenu();
        g_steamForGame = YES;   // PlaySteamForGame below, once the game's hooks are in
        g_steamIPC = kr == KERN_SUCCESS ? reply.port.name : MACH_PORT_NULL;
        note(@"Steam's launch environment: %lu variables; ipcserver port %@", (unsigned long)env.count, MACH_PORT_VALID(g_steamIPC) ? @"from MacShack" : @"NONE");
    }
    if (met) showAchievements(env[@"SteamAppId"]);
    [NSNotificationCenter.defaultCenter addObserverForName:@"ShackGuestExited" object:nil queue:nil usingBlock:^(NSNotification *n) {
        int code = [n.userInfo[@"code"] intValue];
        dispatch_async(g_queue, ^{ note(@"the game ended (%d)", code); note(@"%@", ShackHomePrefsSync()); reportExit(code); backToMacShack(); });
    }];
    loadShims();
    BOOL translate = [launch[@"translate"] boolValue], jit = translate || [launch[@"requiresJIT"] boolValue];
    note(@"%@", PlayDisplayWait(0.3));
    if (jit) dispatch_async(dispatch_get_main_queue(), ^{ [PlayOverlay setMessage:@"Getting JIT ready (a few seconds)…"]; });
    if (jit && met) askJIT();   // MacShack's JIT extension connects while the game is prepared below
    __block NSDictionary *ready;
    __block NSError *error;
    dispatch_sync(dispatch_get_main_queue(), ^{
        showMacGameOn(PlayDisplayView());
        ready = ShackGamePrepareProcess(launchForDisplay(launch), &error);
        if (ready && getenv("SHACK_DISPLAY_SIZE")) PlayDisplayLetTurn();   // else its size is the device's own
    });
    if (!ready) {
        note(@"not started: %@", error.localizedDescription);
        reportExit(126);
        backToMacShack();
        return;
    }
    if (g_steamForGame) note(@"%@", translate ? PlaySteamForTranslatedGame(g_group, g_steamIPC, [launch[@"steamPid"] intValue])
                                              : PlaySteamForGame(g_group, g_steamIPC, launch[@"code"], [launch[@"steamPid"] intValue]));
    // A Unity Mono game runs its compiled code from a pool the debugger prepares (ShackJIT.m, ShackTrapJIT.c);
    // the debugger stops this process meanwhile, not MacShack (Big Picture's sound plays on).
    if (jit) {
        int mb = [ready[@"jitMB"] intValue];
        note(@"JIT: waiting for the debugger to prepare a %d MB pool", mb);
        if (!ShackJITPoolSetup((size_t)mb << 20)) { jitFailed(@"no debugger attached in time"); return; }
        atomic_store(&g_jitReady, true);
        note(@"JIT pool ready");
        say(nil);
    }
    if (atomic_load(&g_finished) || atomic_load(&g_noStart)) return;   // quit, or JIT failed, while waiting
    ShackWatchStart([ready[@"watch"] boolValue]);
    atomic_store(&g_gameStarted, true);
    dispatch_async(dispatch_get_main_queue(), ^{ [PlayOverlay gameStarted]; });
    if (getenv("SHACK_ACHIEVEMENT_TEST") && !strcmp(getenv("SHACK_ACHIEVEMENT_TEST"), "1")) testAchievements();
    if (translate) {   // AArchX runs the game's x86 main on a thread of its own (ShackTranslated.m); its end posts ShackGuestExited
        NSError *e = nil;
        if (!ShackStartTranslated(ready[@"exePath"], ready[@"args"], &e)) { note(@"not started: %@", e.localizedDescription); reportExit(126); backToMacShack(); }
    } else dispatch_async(dispatch_get_main_queue(), ^{   // the main run loop turns while the game's initializers load
        NSError *e = nil;
        // The game's main thread is its main thread, as on a Mac (ShackHooksAdoptMainThread); after the game's own
        // settings, so a SHACK_APP_THREAD=main game (Unreal, .args) keeps UIKit's. Not in MacShack: Steam runs there.
        setenv("SHACK_APP_THREAD", "guest", 0);
        if (ShackStartGuest(ready[@"codePath"], ready[@"exePath"], ready[@"args"], nil, NULL, &e)) return;
        dispatch_async(g_queue, ^{
            note(@"not started: %@", e.localizedDescription);
            // dyld names only the first symbol a game lacks. Its executable is kept in Documents/Logs/not-started (one,
            // replaced by the next) so `prep/shackprep.py gaps` on a Mac can list them all (compat-playbook.md).
            if ([e.localizedDescription containsString:@"Symbol not found"]) {
                NSString *dir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"Logs/not-started"];
                [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
                [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
                NSError *copy = nil;
                [NSFileManager.defaultManager copyItemAtPath:ready[@"exePath"] toPath:[dir stringByAppendingPathComponent:[ready[@"exePath"] lastPathComponent]] error:&copy];
                note(@"executable kept for gaps: %@", copy.localizedDescription ?: @"Documents/Logs/not-started");
            }
            reportExit(126); backToMacShack();
        });
    });
}

// A folder on an external drive, chosen here too (ShackDrive.h). 0: done; ECANCELED: not.
static void setUpDrive(NSString *library, NSString *folder) {   // g_queue
    note(@"MacShack Play: the external drive's folder, chosen in MacShack: %@", folder);
    if (!meetMacShack() || !g_group || !library.length) { backToMacShack(); return; }
    say(@"Tap Open to let your games use this folder.");
    dispatch_async(dispatch_get_main_queue(), ^{
        PlayDriveChoose(g_view.window.rootViewController, g_group, library, folder, ^(int status, NSString *line) {
            dispatch_async(g_queue, ^{ note(@"%@", line); reportExit(status); backToMacShack(); });
        });
    });
}

static void start(UIOpenURLContext *context) {   // main queue: one program per process
    static BOOL started;
    NSURL *url = context.URL;
    NSString *mode = url.host;
    if (started || !([mode isEqualToString:@"probe"] || [mode isEqualToString:@"run"] || [mode isEqualToString:@"mac"] || [mode isEqualToString:@"back"] || [mode isEqualToString:@"drive"])) return;
    // iOS sets sourceApplication only for apps of the same team: MacShack opens Play for runs, so another app (or none
    // iOS names) gets nothing, and a program never starts from a link elsewhere. A bare <id>.play:// (no mode) only
    // shows the home, from anyone.
    NSString *source = context.options.sourceApplication;
    BOOL fromMacShack = [source isEqualToString:g_macshack];
    g_mode = fromMacShack ? mode : @"refused";   // note() names its file after the mode: an ignored link keeps off a run's
    note(@"opened by %@%@", source ?: @"(none)", fromMacShack ? @"" : @", not MacShack: ignored");
    if (!fromMacShack) return;   // the home screen stays up
    started = YES;
    g_home.hidden = YES;
    ScreenMouse.log = ^(NSString *line) { ShackPlayInputNote(line); };
    ScreenMouse.refused = ^{
        ShackPlayInputNote(@"pointer not locked 1 s after asking: the iPad is likely on Windowed Apps");
        ShackPlayInputLockRefused(PlayOverlay.controller.view);
    };
    ShackPlayInputNote([@"switch: Play starts: " stringByAppendingString:mode]);
    PlaySwitchesStart(^(NSString *line) { ShackPlayInputNote(line); });   // that file outlives the run, as the report does not
    NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems)
        if (item.value) query[item.name] = item.value;
    if ([mode isEqualToString:@"run"]) {
        g_status.hidden = YES;   // the program has the screen
        g_screenComing = query[@"tv"] != nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{   // PlayOverlay's screenWait
            if (!g_screenComing) return;
            g_screenComing = NO;
            [NSNotificationCenter.defaultCenter postNotificationName:MadeiraEngineScreenChanged object:nil];
        });
        [WindowsMenu startWithGame:gameName(query) on:g_view];     // first: whether this game has keys or a pad
        showTouchControls(g_view);
        dispatch_async(dispatch_get_main_queue(), ^{   // once its window shows
            PlayDisplayStart(g_view.window.rootViewController, ^(UIView *view) {
                noteDisplay(view); placePicture(view ?: g_view);
                [WindowsSplash moveTo:view ?: g_view];
                g_screenComing = NO;
                [WindowsScreenControls show:view != nil over:g_view];
                dispatch_async(dispatch_get_main_queue(), ^{   // showTouchControls looks again, once PlayDisplayView is gone too
                    [NSNotificationCenter.defaultCenter postNotificationName:MadeiraEngineScreenChanged object:nil];
                });
            });
        });
        dispatch_async(g_queue, ^{ runGame(query); });
    } else if ([mode isEqualToString:@"back"]) {
        g_status.text = @"Opening Steam…";
        dispatch_async(g_queue, ^{ bounce(); });
    } else if ([mode isEqualToString:@"drive"]) {
        dispatch_async(g_queue, ^{ setUpDrive(query[@"library"], query[@"folder"]); });
    } else if ([mode isEqualToString:@"mac"]) {
        g_status.hidden = YES;   // the game's window replaces this view; the island menu's own window brings controls later
        dispatch_async(g_queue, ^{ runMacGame(query); });
    } else {
        [g_view startClearing];
        NSUInteger minutes = query[@"minutes"].integerValue > 0 ? (NSUInteger)query[@"minutes"].integerValue : 10;
        dispatch_async(g_queue, ^{ runProbe(minutes); });
    }
}

@implementation ShackPlayView
// The probe's light GPU load, as a game would be: one clear per frame.
- (void)startClearing {
    CAMetalLayer *layer = (CAMetalLayer *)self.picture.layer;
    layer.device = MTLCreateSystemDefaultDevice();
    self.commands = [layer.device newCommandQueue];
    self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)];
    [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)frame:(CADisplayLink *)link {
    id<CAMetalDrawable> drawable = [(CAMetalLayer *)self.picture.layer nextDrawable];
    if (!drawable) return;
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = drawable.texture;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0.05, 0.1 + 0.05 * sin(CACurrentMediaTime()), 0.2, 1);
    id<MTLCommandBuffer> buffer = [self.commands commandBuffer];
    [[buffer renderCommandEncoderWithDescriptor:pass] endEncoding];
    [buffer presentDrawable:drawable];
    [buffer commit];
}

// Where the program's image is in this view: fit, fill or stretch, as the layer's gravity places it (MadeiraEngine.m).
// Plain windows (a message box) are drawn over it as the whole Windows screen, always fitted.
- (CGRect)pictureRect {
    CAMetalLayer *layer = (CAMetalLayer *)self.picture.layer;
    BOOL plain = MadeiraEngineShowsPlainWindows() || self.picture.superview != self;   // on a TV or monitor: this view is all of it
    CGSize b = self.bounds.size, f = MadeiraEngineShowsPlainWindows() ? MadeiraEngineScreen() : layer.drawableSize;
    NSString *gravity = plain ? kCAGravityResizeAspect : layer.contentsGravity;
    if (!f.width || !f.height) return CGRectZero;
    CGFloat sx = b.width / f.width, sy = b.height / f.height;
    if (![gravity isEqualToString:kCAGravityResize])
        sx = sy = [gravity isEqualToString:kCAGravityResizeAspectFill] ? MAX(sx, sy) : MIN(sx, sy);
    return CGRectMake((b.width - f.width * sx) / 2, (b.height - f.height * sy) / 2, f.width * sx, f.height * sy);
}

// Touches in the program's image, 0...1, as Madeira's mapTouch.
- (void)send:(NSInteger)phase touch:(UITouch *)touch event:(UIEvent *)event {
    // A mouse's or trackpad's click is the mouse (PlayInput.m), never a finger.
    if (touch.type == UITouchTypeIndirectPointer) { ShackPlayInputPointerTouch(touch, event.buttonMask); return; }
    ShackPlayHardwareInputUsed(NO);   // a finger: the on-screen controller comes back
    CGRect r = self.pictureRect;
    if (!touch || CGRectIsEmpty(r)) return;
    CGPoint p = [touch locationInView:self];
    MadeiraEngineTouch(phase, MIN(MAX((p.x - r.origin.x) / r.size.width, 0), 1), MIN(MAX((p.y - r.origin.y) / r.size.height, 0), 1));
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:0 touch:t.anyObject event:e]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:1 touch:t.anyObject event:e]; }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:2 touch:t.anyObject event:e]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:2 touch:t.anyObject event:e]; }
@end

@interface ShackPlaySceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation ShackPlaySceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    // The Metal HUD (a game's MTL_HUD_ENABLED=1 setting, or hud=1): Metal settles it for the process when its first
    // Metal layer is made, which is this view's below, so it is read from the link here. Set later it only showed on
    // the launch after (iPad, 11-13). Harmless from any app, so not checked against MacShack as start() does.
    BOOL hud = NO;
    for (UIOpenURLContext *context in options.URLContexts) {
        NSString *query = context.URL.query.stringByRemovingPercentEncoding ?: @"";
        hud |= [query containsString:@"MTL_HUD_ENABLED=1"] || [query containsString:@"hud=1"];
    }
    if (hud) setenv("MTL_HUD_ENABLED", "1", 1);
    [NSUserDefaults.standardUserDefaults setBool:hud forKey:@"MetalForceHudEnabled"];
    UIViewController *controller = [ShackPlayController new];   // locks the pointer for a program that hides its cursor
    g_view = [[ShackPlayView alloc] initWithFrame:self.window.bounds];
    g_view.backgroundColor = UIColor.blackColor;
    g_view.picture = [ShackPlayPicture new];
    g_view.picture.userInteractionEnabled = NO;
    g_view.picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    placePicture(g_view);
    controller.view = g_view;
    g_status = [[UILabel alloc] initWithFrame:CGRectInset(g_view.bounds, 40, 40)];
    g_status.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    g_status.numberOfLines = 0;
    g_status.textColor = UIColor.whiteColor;
    g_status.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];
    [g_view addSubview:g_status];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    showHome(g_view);   // start() below hides it when a program starts
    for (UIOpenURLContext *context in options.URLContexts) start(context);
}
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    for (UIOpenURLContext *context in contexts) start(context);
}
- (void)sceneDidEnterBackground:(UIScene *)scene {
    atomic_store(&g_background, true);
    // Left in the middle of choosing the drive's folder: suspended, Play would keep MacShack waiting.
    if (!g_finished && [g_mode isEqualToString:@"drive"]) { dispatch_sync(g_queue, ^{ reportExit(ECANCELED); }); endPlay(); }
    // The player leaves a message, and the game is over: suspended, Play would miss the next start.
    if (!g_finished && !g_noStart && !(g_driveBack && g_driveMessage == 1)) return;
    endPlay();
}
- (void)sceneWillEnterForeground:(UIScene *)scene {
    atomic_store(&g_background, false);
    if (g_view) showHome(g_view);
}
@end

@interface ShackPlayAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation ShackPlayAppDelegate
- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window { return PlayDisplayOrientations(); }
- (void)applicationWillTerminate:(UIApplication *)application { stopEngine(); }   // swiped away in the app switcher
@end

int main(int argc, char *argv[]) {
    MadeiraEngineHoldPoolSpace();   // before UIKit, Metal and Steam map anything
    ShackHomeEnsure();   // Play's Library folders: links into the shared home
    ShackHomePrefsSync();
    @autoreleasepool {
        g_macshack = ShackPlayMacShackID(NSBundle.mainBundle.bundleIdentifier);
        g_frameworks = NSBundle.mainBundle.privateFrameworksPath;
        g_queue = dispatch_queue_create("macshack.play", DISPATCH_QUEUE_SERIAL);
        g_report = [NSMutableArray array];
        g_start = CFAbsoluteTimeGetCurrent();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ShackPlayAppDelegate.class));
    }
}
