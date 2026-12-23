// Silent Steam (ShackSteamSilent.h). How the client behaves without Chromium, measured on a Mac (2026-12-23):
// - tier0's CreateSimpleProcess refuses the helper; startup then waits up to 120 s for it and goes on without. The wait
//   (steamui's only caller of its kind) sleeps with ThreadSleep and, in newer builds, reads Plat_MSTime64: for calls from
//   inside it the sleep returns at once and the clock jumps, so it ends at once.
// Steam's UI is a web page that runs the client through named commands ("User.StartLogin"), which the client's
// controllers register by name in every build. What the page does that nothing else does is done here with the same
// commands, found by those names:
// - User.StartLogin once it is up: signs in the remembered account. (Newer builds begin that early by themselves,
//   1788652215 does not.)
// - Apps.ContinueGameAction: a launch (steam://rungameid) stops twice for the page's word (ShowInterstitials,
//   CreatingProcess); Steam's log line for each names the action to answer.
#import "ShackSteamSilent.h"
#import "vendor/fishhook.h"
#import <fcntl.h>
#import <libkern/OSByteOrder.h>
#import <mach-o/dyld.h>
#import <mach-o/fat.h>
#import <mach-o/loader.h>
#import <stdatomic.h>
#import <sys/mman.h>
#import <sys/stat.h>
#import <unistd.h>

// --- finding the places ---

typedef struct { const uint32_t *code; uint32_t at, count; } text_t;   // __text: its words, its offset from the header
static int32_t branchTarget(const text_t *t, uint32_t i) {   // a bl's target, from the header; -1 if not a bl
    uint32_t w = t->code[i];
    if (w >> 26 != 0x25) return -1;
    return (int32_t)(t->at + i * 4) + ((int32_t)(w << 6) >> 6) * 4;
}
static int64_t pageAddress(const text_t *t, uint32_t i) {   // adrp + add right after it: the address, from the header; -1 if not
    uint32_t a = t->code[i], b = i + 1 < t->count ? t->code[i + 1] : 0;
    if ((a & 0x9f000000) != 0x90000000 || (b & 0xffc00000) != 0x91000000 || (b >> 5 & 31) != (a & 31)) return -1;
    int64_t pages = (int64_t)((uint64_t)((a >> 5 & 0x7ffff) << 2 | (a >> 29 & 3)) << 43) >> 43;
    return (int64_t)((t->at + i * 4) & ~0xfffu) + pages * 4096 + (b >> 10 & 0xfff);
}
static BOOL missing(NSString **why, NSString *what) { if (why) *why = [what stringByAppendingString:@" not found"]; return NO; }

// The command a controller registers under a name, `table->add("User.StartLogin", {.., controller, function, 0}, ..)`:
// its function, and where the app singleton keeps that controller. used: the code that takes the name's address.
static BOOL findCommand(const text_t *t, uint32_t used, ShackSteamCommand *command, uint32_t *getter, NSString **why) {
    // The function: the last code address stored in a delegate (adrp, add x8; stp x8, xzr, [x0, #0x10]) before the name.
    // The registering function has one for each command of the controller; the lowest of them starts the controller's code.
    uint32_t first = UINT32_MAX, end = used, start = used;
    while (start > 2 && used - start < 4096 && t->code[start] != 0xd65f03c0) start--;
    while (end < t->count && end - used < 4096 && t->code[end] != 0xd65f03c0) end++;
    *command = (ShackSteamCommand){0};
    for (uint32_t i = end; i-- > start + 2;) {
        if (t->code[i] != 0xa9017c08) continue;
        int64_t f = pageAddress(t, i - 2);
        if (f < t->at || f >= t->at + (int64_t)t->count * 4) continue;
        if (!command->function && i < used && used - i < 16) command->function = (uint32_t)f;
        first = MIN(first, (uint32_t)f);
    }
    if (!command->function) return missing(why, @"a command's function");
    // The controller: everywhere steamui does `app()->controller->method()` with one of its methods, the same getter
    // and offset show up.
    uint32_t last = t->at + used * 4;
    struct { uint32_t app, offset, votes; } seen[16] = {0};
    uint32_t votes = 0, best = 0;
    for (uint32_t i = 0; i + 1 < t->count; i++) {
        uint32_t load = t->code[i + 1];
        if (branchTarget(t, i) <= 0 || (load & 0xffc003ff) != 0xf9400000) continue;   // bl app; ldr x0, [x0, #offset]
        for (uint32_t j = i + 2; j < MIN(i + 16, t->count); j++) {
            if ((t->code[j] & 0xffe0ffff) == 0xaa0003e0) break;   // mov x0, xN: the call is on something else
            int32_t target = branchTarget(t, j);
            if (target < 0 && t->code[j] >> 26 == 5) target = (int32_t)(t->at + j * 4) + ((int32_t)(t->code[j] << 6) >> 6) * 4;   // a tail call
            if (target < 0) continue;
            if ((uint32_t)target < first || (uint32_t)target >= last) break;
            uint32_t app = (uint32_t)branchTarget(t, i), offset = (load >> 10 & 0xfff) * 8;
            votes++;
            for (uint32_t k = 0; k < 16; k++) {
                if (seen[k].votes && (seen[k].app != app || seen[k].offset != offset)) continue;
                seen[k].app = app; seen[k].offset = offset;
                if (++seen[k].votes > seen[best].votes) best = k;
                break;
            }
            break;
        }
    }
    if (seen[best].votes < 3 || seen[best].votes * 10 < votes * 8)
        return missing(why, [NSString stringWithFormat:@"a command's controller (%u of %u uses agree)", seen[best].votes, votes]);
    *getter = seen[best].app; command->controller = seen[best].offset;
    return YES;
}

BOOL ShackSteamUIFind(const void *image, ShackSteamUIPlaces *p, NSString **why) {
    const struct mach_header_64 *h = image;
    if (h->magic != MH_MAGIC_64 || h->cputype != CPU_TYPE_ARM64) return missing(why, @"arm64 code");
    text_t t = {0};
    const char *strings = NULL;
    uint32_t stringsAt = 0;
    uint64_t stringsSize = 0;
    const struct load_command *lc = (const void *)(h + 1);
    for (uint32_t c = 0; c < h->ncmds; c++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        const struct segment_command_64 *seg = (const void *)lc;
        if (lc->cmd != LC_SEGMENT_64 || strcmp(seg->segname, "__TEXT")) continue;   // mapped as in the file
        const struct section_64 *s = (const void *)(seg + 1);
        for (uint32_t i = 0; i < seg->nsects; i++) {
            uint32_t at = (uint32_t)(s[i].addr - seg->vmaddr);
            if (!strncmp(s[i].sectname, "__text", 16)) t = (text_t){(const void *)((const char *)h + at), at, (uint32_t)(s[i].size / 4)};
            if (!strncmp(s[i].sectname, "__cstring", 16)) { strings = (const char *)h + at; stringsAt = at; stringsSize = s[i].size; }
        }
    }
    if (!t.count || !strings) return missing(why, @"code");
    // The strings, then the code that uses each (once).
    const char *const names[3] = {"Timed out waiting for webhelper init", "User.StartLogin", "Apps.ContinueGameAction"};
    int64_t want[3];
    uint32_t used[3] = {0};
    for (int n = 0; n < 3; n++) {
        char whole[64];   // between two NULs: not the end of a longer string
        size_t length = strlen(names[n]);
        memcpy(whole + 1, names[n], length + 1);
        whole[0] = 0;
        const char *s = memmem(strings, stringsSize, whole, length + 2);
        if (!s) return missing(why, @(names[n]));
        want[n] = stringsAt + (s + 1 - strings);
    }
    for (uint32_t i = 0; i + 1 < t.count; i++) {
        int64_t a = pageAddress(&t, i);
        if (a < 0) continue;
        for (int n = 0; n < 3; n++)
            if (a == want[n]) { if (used[n]) return missing(why, [@"one use of " stringByAppendingString:@(names[n])]); used[n] = i; }
    }
    for (int n = 0; n < 3; n++) if (used[n] < 64) return missing(why, [@"the use of " stringByAppendingString:@(names[n])]);
    // The wait: `mov w1, #120000; bl wait` shortly before its "Timed out". It ends at its first ret or tail call.
    *p = (ShackSteamUIPlaces){0};
    for (uint32_t i = used[0] - 16; i < used[0]; i++)
        if (t.code[i] == 0x529a9801 && t.code[i + 1] == 0x72a00021 && branchTarget(&t, i + 2) > 0) p->waitStart = (uint32_t)branchTarget(&t, i + 2);
    if (p->waitStart < t.at || p->waitStart >= t.at + t.count * 4) return missing(why, @"the wait for Chromium");
    for (uint32_t i = (p->waitStart - t.at) / 4, end = MIN(i + 160, t.count); i < end && !p->waitEnd; i++)
        if (t.code[i] == 0xd65f03c0 || (t.code[i] & 0xfffffc1f) == 0xd61f0000) p->waitEnd = t.at + i * 4 + 4;
    if (!p->waitEnd) return missing(why, @"the end of the wait for Chromium");
    uint32_t apps[2];
    if (!findCommand(&t, used[1], &p->signIn, &apps[0], why) || !findCommand(&t, used[2], &p->goOn, &apps[1], why)) return NO;
    if (apps[0] != apps[1]) return missing(why, @"one owner of both commands");
    p->app = apps[0];
    return YES;
}

BOOL ShackSteamUIFindInFile(NSString *path, ShackSteamUIPlaces *places, NSString **why) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) || st.st_size < 4096) { if (fd >= 0) close(fd); return missing(why, @"steamui.dylib"); }
    const char *map = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (map == MAP_FAILED) return missing(why, @"steamui.dylib (mmap)");
    const char *image = map;
    const struct fat_header *fat = (const void *)map;
    if (fat->magic == OSSwapHostToBigInt32(FAT_MAGIC)) {
        const struct fat_arch *arch = (const void *)(fat + 1);
        for (uint32_t i = 0; i < OSSwapBigToHostInt32(fat->nfat_arch) && i < 8; i++)
            if (OSSwapBigToHostInt32(arch[i].cputype) == CPU_TYPE_ARM64) image = map + OSSwapBigToHostInt32(arch[i].offset);
    }
    BOOL ok = ShackSteamUIFind(image, places, why);
    munmap((void *)map, (size_t)st.st_size);
    return ok;
}

// --- a launch, step by step ---

ShackSilentStep ShackSteamSilentStep(NSString *line, NSString **words) {
    static NSRegularExpression *shape;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shape = [NSRegularExpression regularExpressionWithPattern:
            @"^GameAction \\[AppID (\\d+), ActionID (\\d+)\\] : LaunchApp (waiting for user response to|changed task to|failed with) (\\w+)(?: with)? \"(.*)\"\\s*$" options:0 error:nil];
    });
    ShackSilentStep step = {0};
    NSTextCheckingResult *m = [shape firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    if (!m) return step;
    NSString *(^part)(NSUInteger) = ^(NSUInteger i) { return [line substringWithRange:[m rangeAtIndex:i]]; };
    NSString *verb = part(3), *task = part(4), *detail = part(5), *say = nil;
    step.app = (uint32_t)part(1).longLongValue;
    step.action = (uint32_t)part(2).longLongValue;
    if ([verb hasPrefix:@"waiting"]) {
        if (!detail.length && [@[@"ShowInterstitials", @"CreatingProcess"] containsObject:task]) {   // what the UI answers by itself
            step.kind = ShackSilentStepAnswer;
            step.patience = [task isEqualToString:@"CreatingProcess"] ? 0 : 20;
            say = task;
        } else {
            step.kind = ShackSilentStepAsks;
            say = @{@"ShowEula": @"its license agreement", @"ShowLaunchOption": @"which way to start it",
                    @"ShowCDKey": @"its product key", @"ShowGameArgs": @"its launch options",
                    @"SynchronizingControllerConfig": @"controller settings that could not sync",
                    @"SynchronizingCloud": [detail isEqualToString:@"syncfailed"] ? @"Steam Cloud saves that could not sync"
                        : [detail isEqualToString:@"pendingcloudsessions"] ? @"a save still uploading from another device"
                        : @"which Steam Cloud save to keep"}[task]
                ?: [NSString stringWithFormat:@"something new (%@)", task];
        }
    } else if ([verb hasPrefix:@"failed"]) {
        step.kind = ShackSilentStepFailed;
        say = detail.length ? [NSString stringWithFormat:@"%@, %@", task, detail] : task;
    } else if ([task isEqualToString:@"Completed"]) {
        step.kind = ShackSilentStepDone;   // the game's start was reported before this line, when MacShack made one
        step.patience = 20;
    } else if ([task isEqualToString:@"Failed"]) {
        step.kind = ShackSilentStepNone;   // "failed with" says why, after or before it
    } else {
        step.kind = ShackSilentStepTask;
        // Steps that move files take their time, and while CreatingProcess MacShack itself prepares a game's first start
        // (minutes). An update or a check of the files takes as long as the game is big, and logs nothing on the way.
        // Everything else is over in a second or two.
        step.patience = [@[@"CreatingProcess", @"DownloadingDepots", @"VerifyingFiles"] containsObject:task] ? 0
            : [@[@"SynchronizingCloud", @"RunningInstallScript", @"ProcessingInstallScript"] containsObject:task] ? 120 : 20;
        say = @{@"SynchronizingCloud": @"Checking Steam Cloud saves…", @"DownloadingDepots": @"Updating the game…",
                @"RunningInstallScript": @"Running the game's install steps…", @"ProcessingInstallScript": @"Running the game's install steps…",
                @"VerifyingFiles": @"Checking the game's files…", @"CreatingProcess": @"Starting the game…",
                @"WaitingGameWindow": @"Starting the game…"}[task] ?: @"Preparing the game…";
    }
    if (words) *words = say;
    return step;
}

// --- the running client ---

static ShackSteamUIPlaces gPlaces;
static _Atomic(const char *) gUI;   // steamui.dylib's header, once loaded
static BOOL gActive;
static void (^gPerform)(dispatch_block_t);
static void (^gOpenURL)(NSString *);
static NSString *gLog;
static unsigned long long gLogStart;

static void say(NSString *line) { NSLog(@"[SilentSteam] %@", line); }
static atomic_bool gWaited;   // the wait for Chromium was reached: Steam's controllers exist, its main loop is next
static BOOL inWait(const void *ra) {
    const char *ui = gUI;
    if (!ui || (const char *)ra <= ui + gPlaces.waitStart || (const char *)ra > ui + gPlaces.waitEnd) return NO;
    gWaited = YES;
    return YES;
}

static void (*origThreadSleep)(unsigned);
static void silentThreadSleep(unsigned ms) { if (!inWait(__builtin_return_address(0))) origThreadSleep(ms); }
static uint64_t (*origMSTime)(void);
static uint64_t silentMSTime(void) {
    static _Atomic uint64_t jumps;
    uint64_t now = origMSTime();
    return inWait(__builtin_return_address(0)) ? now + 130000 * atomic_fetch_add(&jumps, 1) : now;   // each look is past the last one's deadline
}

// The launch being followed; all of it on gQueue.
static dispatch_queue_t gQueue;
static struct { uint32_t app; BOOL moved, playing; double since, asked, stuckAt, ticked; } gRun;   // stuckAt: when to stop waiting; 0 never
static atomic_bool gOpening;   // a launch request waits for Steam's main thread
static void (^gReport)(ShackSilentPhase, NSString *);
static BOOL gSignedIn;
static NSMutableDictionary<NSNumber *, NSString *> *gAsking;   // app: why its launch is still stopped

static void report(ShackSilentPhase phase, NSString *text) {
    void (^r)(ShackSilentPhase, NSString *) = gReport;
    say([NSString stringWithFormat:@"app %u: phase %ld %@", gRun.app, (long)phase, text ?: @""]);
    if (phase >= ShackSilentIdle) { gReport = nil; gRun.app = 0; }
    if (r) dispatch_async(dispatch_get_main_queue(), ^{ r(phase, text); });
}

// A command's function and its controller in the running client; on Steam's main thread. NULL: not there (yet).
static void *controllerOf(ShackSteamCommand command) {
    const char *ui = gUI;
    char *app = ui ? ((char *(*)(void))(ui + gPlaces.app))() : NULL;
    return app ? *(void **)(app + command.controller) : NULL;
}

static void respond(uint32_t action, NSString *answer) {
    gPerform(^{   // Steam's main thread, after the step that asked has returned
        void *controller = controllerOf(gPlaces.goOn);
        if (!controller) { say(@"no game-action controller"); return; }
        say([NSString stringWithFormat:@"answering action %u: %@", action, answer]);
        ((void (*)(void *, uint32_t, const char *))(gUI + gPlaces.goOn.function))(controller, action, answer.UTF8String);   // checks the id, and that it waits
    });
}

// User.StartLogin, the UI's first call once it is up: signs in the remembered account. Newer builds also start that
// themselves, early; it does nothing then (it returns unless no sign-in has begun).
static void signIn(void) {
    gPerform(^{
        static BOOL done;
        void *controller = done ? NULL : controllerOf(gPlaces.signIn);
        if (!controller) return;
        done = YES;
        say(@"User.StartLogin");
        ((void (*)(void *))(gUI + gPlaces.signIn.function))(controller);
    });
}

// Steam's UI has to take over (a dialog, or something it does not say). Asking the same Steam again would not help.
static void asks(NSString *why) { gAsking[@(gRun.app)] = why; report(ShackSilentAsks, why); }

static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }
static void follow(NSString *line) {   // gQueue
    NSString *words = nil;
    ShackSilentStep step = ShackSteamSilentStep(line, &words);
    if (step.kind == ShackSilentStepNone) return;
    if (!gRun.app || step.app != gRun.app) return;   // only what a pin asked for is answered
    gRun.moved = YES;
    gRun.stuckAt = step.patience ? now() + step.patience : 0;
    switch (step.kind) {
        case ShackSilentStepAnswer: {
            const char *test = getenv("SHACK_STEAM_ASK");   // a launch that waits, for tests: "ask" as a question, "stall" without a word
            if (test && !strcmp(test, "ask")) asks(@"Test: Steam asks something.");
            else if (!test) respond(step.action, words);
            break;
        }
        case ShackSilentStepAsks: asks([NSString stringWithFormat:@"Steam asks about %@.", words]); break;
        case ShackSilentStepFailed: report(ShackSilentFailed, [NSString stringWithFormat:@"Steam could not start the game (%@).", words]); break;
        case ShackSilentStepDone: break;   // ShackSteamSilentGame says when the game runs
        default: if (!gRun.playing) report(ShackSilentLaunching, words);
    }
}

// steamui's console lines (tier0's Msg), passed on; a launch's are followed.
static void (*origMsg)(const char *, ...);
static void silentMsg(const char *format, ...) {
    va_list args;
    va_start(args, format);
    char *line = NULL;
    int n = vasprintf(&line, format, args);
    va_end(args);
    if (n < 0) return;
    origMsg("%s", line);
    if (!strncmp(line, "GameAction [", 12)) {
        NSString *text = @(line);
        if (text) dispatch_async(gQueue, ^{ follow(text); });
    }
    free(line);
}

static void imageAdded(const struct mach_header *h, intptr_t slide) {
    const struct mach_header_64 *image = (const void *)h;
    const struct load_command *lc = (const void *)(image + 1);
    for (uint32_t c = 0; c < image->ncmds; c++, lc = (const void *)((const char *)lc + lc->cmdsize)) {
        if (lc->cmd != LC_ID_DYLIB) continue;
        const char *name = (const char *)lc + ((const struct dylib_command *)lc)->dylib.name.offset, *base = strrchr(name, '/');
        if (strcmp(base ? base + 1 : name, "steamui.dylib")) return;
        gUI = (const char *)h;
        rebind_symbols_image((void *)h, slide, (struct rebinding[]){{"ThreadSleep", silentThreadSleep, (void **)&origThreadSleep},
            {"Plat_MSTime64", silentMSTime, (void **)&origMSTime}, {"Msg", silentMsg, (void **)&origMsg}}, 3);
        say([NSString stringWithFormat:@"steamui.dylib loaded; hooks %s", origThreadSleep && origMSTime && origMsg ? "in place" : "MISSING"]);
        return;
    }
}

// Signed in: Steam says so in connection_log.txt, which it appends to (or starts again when it is long).
static void lookForSignIn(void) {
    NSFileHandle *f = [NSFileHandle fileHandleForReadingAtPath:gLog];
    if (!f) return;
    unsigned long long size = [f seekToEndOfFile];
    if (size < gLogStart) gLogStart = 0;
    [f seekToFileOffset:gLogStart];
    NSData *new = [f readDataToEndOfFile];
    gSignedIn = [new rangeOfData:[@"RecvMsgClientLogOnResponse() : processing complete" dataUsingEncoding:NSASCIIStringEncoding]
                         options:0 range:NSMakeRange(0, new.length)].location != NSNotFound;
    if (gSignedIn) say(@"signed in");
}

static void tick(void) {   // gQueue, twice a second while a launch is on its way
    if (!gRun.app || gRun.playing) return;
    double away = gRun.ticked ? now() - gRun.ticked : 0;
    if (away > 3) {   // iOS held MacShack, and Steam with it (another app was in front): that time does not count
        say([NSString stringWithFormat:@"back after %.0f s", away]);
        gRun.since += away;
        if (gRun.stuckAt) gRun.stuckAt += away;
    }
    gRun.ticked = now();
    if (!gSignedIn) lookForSignIn();
    if (!gSignedIn && gWaited) signIn();
    if (gSignedIn && !gRun.moved && now() - gRun.asked >= 1) {
        // Steam refuses launches ("ExecuteSteamURL rungameid : not allowed yet") until it has the account's licenses, a
        // moment after signing in, and drops them: asked again until the launch shows up.
        if (!gRun.asked) { gRun.since = now(); report(ShackSilentLaunching, @"Preparing the game…"); }
        gRun.asked = now();
        NSString *url = [NSString stringWithFormat:@"steam://rungameid/%u", gRun.app];
        if (!atomic_exchange(&gOpening, true)) gPerform(^{ gOpenURL(url); gOpening = false; });   // one at a time: a busy Steam would run them all
    }
    if (!gSignedIn && now() - gRun.since > 90) {
        asks(@"Steam did not sign in.");   // it may want the password or a code, or offer to start offline
        return;
    }
    if (gRun.asked && !gRun.moved && now() - gRun.since > 30) {
        asks(@"Steam did not start the game.");
        return;
    }
    if (gRun.stuckAt && now() > gRun.stuckAt) { asks(@"Steam seems to wait for something."); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), gQueue, ^{ tick(); });
}

BOOL ShackSteamSilentInstall(NSString *steamUI, NSString *log, void (^perform)(dispatch_block_t), void (^openURL)(NSString *), NSString **why) {
    if (!ShackSteamUIFindInFile(steamUI, &gPlaces, why)) return NO;
    gQueue = dispatch_queue_create("macshack.silent-steam", DISPATCH_QUEUE_SERIAL);
    gAsking = [NSMutableDictionary dictionary];
    gPerform = perform; gOpenURL = openURL; gLog = log;
    gLogStart = [[NSFileManager.defaultManager attributesOfItemAtPath:log error:nil] fileSize];
    gActive = YES;
    _dyld_register_func_for_add_image(imageAdded);
    return YES;
}
BOOL ShackSteamSilentActive(void) { return gActive; }

void ShackSteamSilentPlay(uint32_t app, void (^r)(ShackSilentPhase, NSString *)) {
    dispatch_async(gQueue, ^{
        if (gRun.app) { dispatch_async(dispatch_get_main_queue(), ^{ r(ShackSilentFailed, @"Steam is busy with another game."); }); return; }
        memset(&gRun, 0, sizeof gRun);
        gRun.app = app; gRun.since = now(); gReport = r;
        if (gAsking[@(app)]) { report(ShackSilentAsks, gAsking[@(app)]); return; }   // that launch still waits for its answer
        report(gSignedIn ? ShackSilentLaunching : ShackSilentStarting, nil);
        tick();
    });
}

void ShackSteamSilentForget(void) {
    if (gActive) dispatch_async(gQueue, ^{ gReport = nil; gRun.app = 0; });
}

void ShackSteamSilentGame(BOOL running) {
    if (!gActive) return;
    dispatch_async(gQueue, ^{
        if (!gRun.app) return;
        if (running) { if (!gRun.playing) { gRun.playing = YES; report(ShackSilentPlaying, nil); } }
        else report(ShackSilentIdle, nil);
    });
}
