// The macOS Steam client's process layer on iOS.
// steam_osx starts its Chromium UI, Steam Helper, with tier0's CreateSimpleProcess (fork + exec, which iOS forbids):
// here it runs in-process instead, on the UIKit main thread (CEF insists on the real main thread), under a fake pid that
// kill/waitid/waitpid answer for. Chromium runs in one process with V8's interpreter (no JIT) and is told where its
// framework and bundle are; the helper's images see the helper's own argv.
#import "ShackPadLink.h"
#import "ShackHome.h"
#import "ShackSteamClient.h"
#import "ShackLoader.h"
#import "ShackMacLaunchNote.h"
#import <UIKit/UIKit.h>
#import "ShackHooks.h"
#import "ShackInstaller.h"
#import <objc/message.h>
#import <spawn.h>
#import <sys/event.h>
#import "ShackSteamProbe.h"
#import "ShackSteamPlay.h"
#import "ShackSteamDrive.h"
#import "ShackSteamSilent.h"
#import "ShackSteamTouch.h"
#import "ShackPlay.h"
#import "vendor/fishhook.h"
#import <crt_externs.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <stdatomic.h>
#import <sys/wait.h>

typedef int (*guest_main_t)(int, char **, char **, char **);
enum { kHelperPid = 1000001, kGamePid = 1000002, kWindowsPid = ShackPlaySteamPid, kToolPid = 1000004 };   // macOS and iOS pids stay below 100000: never a real process
static NSString *gBundle, *gCode;
static volatile int gHelperState;   // 0 not started, 1 running, 2 ended
static int gHelperArgc, gHelperStatus;
static char **gHelperArgv;
// A Mac game Steam started, running in MacShack Play (below): its stand-in process.
static struct { volatile int state; int status, kq; NSString *app; } gGame = { .kq = -1 };
// A Windows program Steam started through the Steam Play tool (ShackSteamPlay.m): it runs in MacShack Play (ShackPlay.m),
// this is its stand-in process. The tool's other verbs (install scripts, getcompatpath) end at once as kToolPid.
static struct { volatile int state; int status; } gWindows;   // 0 none yet, 1 running, 2 ended
BOOL ShackSteamClientGameRunning(void) { return gGame.state == 1 || gWindows.state == 1; }
static BOOL standIn(pid_t pid, int *state, int *status) {
    if (pid == kGamePid) { *state = gGame.state; *status = gGame.status; return YES; }
    if (pid == kWindowsPid) { *state = gWindows.state; *status = gWindows.status; return YES; }
    if (pid == kToolPid) { *state = 2; *status = 0; return YES; }
    return NO;
}

static pid_t (*origCreateSimpleProcess)(void *, uint32_t, char **, const char *);
static int (*origKill)(pid_t, int);
static int (*origWaitid)(idtype_t, id_t, siginfo_t *, int);
static pid_t (*origWaitpid)(pid_t, int *, int);
static int *(*origGetArgc)(void);
static char ***(*origGetArgv)(void);

static void say(NSString *line) {
    NSLog(@"[SteamClient] %@", line);
}

// The images that make up the helper "process": itself, Chromium, its private tier0/vstdlib/SDL3.
static BOOL callerIsHelper(const void *ra) {
    Dl_info info;
    if (gHelperState == 0 || !dladdr(ra, &info) || !info.dli_fname) return NO;
    NSString *name = @(info.dli_fname).lastPathComponent;
    return [name isEqualToString:@"Steam Helper.helper"] || [name isEqualToString:@"Chromium Embedded Framework"] ||
           [name isEqualToString:@"libtier0_h.dylib"] || [name isEqualToString:@"libvstdlib_h.dylib"] || [name isEqualToString:@"libSDLh.dylib"];
}
static int *steamGetArgc(void) { return callerIsHelper(__builtin_return_address(0)) ? &gHelperArgc : origGetArgc(); }
static char ***steamGetArgv(void) { return callerIsHelper(__builtin_return_address(0)) ? &gHelperArgv : origGetArgv(); }

static int steamKill(pid_t pid, int sig) {
    int state, status;
    if (standIn(pid, &state, &status)) {
        if (sig && state == 1) {   // Steam's Stop: the game in MacShack Play is asked to quit
            say([NSString stringWithFormat:@"kill(%s, %d): MacShack Play asks it to quit", pid == kGamePid ? "game" : "Windows program", sig]);
            ShackPlayRequestQuit();
        }
        if (state != 1) { errno = ESRCH; return -1; }
        return 0;
    }
    if (pid != kHelperPid) return origKill(pid, sig);
    if (sig) say([NSString stringWithFormat:@"kill(Steam Helper, %d): ignored", sig]);
    if (gHelperState != 1) { errno = ESRCH; return -1; }
    return 0;
}
static int steamWaitid(idtype_t type, id_t id, siginfo_t *info, int options) {
    int state, status;
    if (type == P_PID && standIn((pid_t)id, &state, &status)) {
        while (state == 1 && !(options & WNOHANG)) { sleep(1); standIn((pid_t)id, &state, &status); }
        if (info) memset(info, 0, sizeof *info);   // si_pid 0: still running
        if (state == 2 && info) { info->si_pid = (pid_t)id; info->si_code = CLD_EXITED; info->si_status = status; }
        return 0;
    }
    if (type != P_PID || id != kHelperPid) return origWaitid(type, id, info, options);
    while (gHelperState == 1 && !(options & WNOHANG)) sleep(1);
    if (info) memset(info, 0, sizeof *info);   // si_pid 0: still running
    if (gHelperState == 2 && info) { info->si_pid = kHelperPid; info->si_code = CLD_EXITED; info->si_status = gHelperStatus; }
    return 0;
}
static pid_t steamWaitpid(pid_t pid, int *status, int options) {
    int state, code;
    if (standIn(pid, &state, &code)) {
        while (state == 1 && !(options & WNOHANG)) { sleep(1); standIn(pid, &state, &code); }
        if (state == 1) return 0;
        if (status) *status = W_EXITCODE(code, 0);
        return pid;
    }
    if (pid != kHelperPid) return origWaitpid(pid, status, options);
    if (gHelperState == 1) return 0;
    if (status) *status = W_EXITCODE(gHelperStatus, 0);
    return pid;
}

// Steam Helper's windows (CBrowserComposerSystem::CreateOutputWindow, flags hidden|borderless) get SDL's macOS default
// backend, OpenGL, which iOS lacks: creation fails loading libGL. They draw with SDL's software renderer on the window
// surface, which SDL presents with a renderer of its own: asked for Metal, the window gets no OpenGL default.
// Rebound in the helper's image only, against its private SDL (libSDLh): an SDL property ID means nothing to the other.
static void *(*helperCreateWindow)(uint32_t props);
static int64_t (*helperGetNumber)(uint32_t props, const char *name, int64_t fallback);
static bool (*helperSetNumber)(uint32_t props, const char *name, int64_t value);
static void *helperCreateWindowWithProperties(uint32_t props) {
    int64_t flags = helperGetNumber(props, "SDL.window.create.flags", 0);
    helperSetNumber(props, "SDL.window.create.flags", (flags & ~(int64_t)0x2) | 0x20000000);   // -SDL_WINDOW_OPENGL +SDL_WINDOW_METAL
    void *window = helperCreateWindow(props);
    say([NSString stringWithFormat:@"Steam Helper window, SDL flags 0x%llx, on Metal: %@", flags, window ? @"created" : @"FAILED"]);
    return window;
}

// Steam Helper's own Steam API (linked into it) loads steamclient as a separate process would. steam_osx's steamclient,
// the same globals, failed its init (IPC names collide, one pid) and its cleanup's BShutdownIfAllPipesClosed shut down
// steam_osx's file writer (the sign-in in local.vdf was never saved again). It gets a private copy, steamclient_h,
// that knows itself as the helper's pid: SteamClient.Input's controller messages to Big Picture come through it.
// Without the copy (a Steam prepared before it) the helper goes without, as when its Steam API cannot start.
// Its "File exists" opens and "pid ... != 1000001, clearing client_port" are Steam's create-or-open and re-connect, not
// failures: it connects, Big Picture navigates with a pad, and Steam's config still saves (phone, 10-03).
static void *(*helperOrigDlopen)(const char *, int);
static pid_t helperPid(void) { return kHelperPid; }
static void *helperDlopen(const char *path, int mode) {
    const char *base = path ? strrchr(path, '/') : NULL;
    if (!base || strcmp(base, "/steamclient.dylib")) return helperOrigDlopen(path, mode);
    void *handle = helperOrigDlopen([gCode stringByAppendingPathComponent:@"Contents/MacOS/steamclient_h.dylib"].fileSystemRepresentation, mode);
    for (uint32_t i = 0; handle && i < _dyld_image_count(); i++)
        if ([@(_dyld_get_image_name(i)).lastPathComponent isEqualToString:@"steamclient_h.dylib"])
            rebind_symbols_image((void *)_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i),
                                 (struct rebinding[]){{"getpid", helperPid, NULL}, {"ThreadGetCurrentProcessId", helperPid, NULL}}, 2);
    static dispatch_once_t once;   // it retries every second when refused: said once
    dispatch_once(&once, ^{ say(handle ? @"Steam Helper's Steam API: its own steamclient_h" : @"Steam Helper's Steam API: no steamclient_h, refused"); });
    return handle;
}
// The helper finds CEF's functions with dlsym (CEF's library loader); its browsers are learned for touch (ShackSteamTouch.m).
static void *(*helperOrigDlsym)(void *, const char *);
static void *helperDlsym(void *handle, const char *name) {
    void *f = helperOrigDlsym(handle, name);
    return name && !strcmp(name, "cef_browser_host_create_browser") ? ShackSteamTouchCreateBrowser(f) : f;
}

// The helper image's own rebindings (above), applied once it is loaded.
static void rebindHelper(const struct mach_header_64 *h, intptr_t slide) {
    void *sdl = dlopen([gCode stringByAppendingPathComponent:@"Contents/MacOS/libSDLh.dylib"].fileSystemRepresentation, RTLD_NOW | RTLD_NOLOAD);
    helperGetNumber = sdl ? dlsym(sdl, "SDL_GetNumberProperty") : NULL;
    helperSetNumber = sdl ? dlsym(sdl, "SDL_SetNumberProperty") : NULL;
    helperCreateWindow = sdl ? dlsym(sdl, "SDL_CreateWindowWithProperties") : NULL;
    if (helperGetNumber && helperSetNumber && helperCreateWindow)
        rebind_symbols_image((void *)h, slide, (struct rebinding[]){{"SDL_CreateWindowWithProperties", helperCreateWindowWithProperties, NULL}}, 1);
    else say(@"Steam Helper: libSDLh not found, its windows keep asking for OpenGL");
    rebind_symbols_image((void *)h, slide, (struct rebinding[]){{"dlopen", helperDlopen, (void **)&helperOrigDlopen}}, 1);
    rebind_symbols_image((void *)h, slide, (struct rebinding[]){{"dlsym", helperDlsym, (void **)&helperOrigDlsym}}, 1);
}

// Loads a program image and finds its main (LC_MAIN); loaded(header, slide) runs before main is returned.
static guest_main_t loadMain(NSString *path, NSString **error, void (*loaded)(const struct mach_header_64 *, intptr_t)) {
    if (!dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL)) { *error = @(dlerror()); return NULL; }
    char want[PATH_MAX], have[PATH_MAX];
    if (!realpath(path.fileSystemRepresentation, want)) { *error = @"no such file"; return NULL; }
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        if (!realpath(_dyld_get_image_name(i), have) || strcmp(have, want)) continue;
        const struct mach_header_64 *h = (const void *)_dyld_get_image_header(i);
        if (loaded) loaded(h, _dyld_get_image_vmaddr_slide(i));
        const struct load_command *lc = (const void *)(h + 1);
        for (uint32_t c = 0; c < h->ncmds; c++, lc = (const void *)((const char *)lc + lc->cmdsize))
            if (lc->cmd == LC_MAIN) return (guest_main_t)((const char *)h + ((const struct entry_point_command *)lc)->entryoff);
    }
    *error = @"loaded but no LC_MAIN";
    return NULL;
}

static BOOL isHelperBrowser(char *const argv[]) {
    if (!argv || !argv[0] || strcmp(@(argv[0]).lastPathComponent.UTF8String, "Steam Helper")) return NO;
    for (int i = 1; argv[i]; i++) if (!strncmp(argv[i], "--type=", 7)) return NO;
    return YES;
}

static pid_t startHelper(char *const argv[], char *const envp[]) {
    if (gHelperState) { say(@"Steam Helper already started once in this process; refusing another"); return 0; }
    NSString *framework = [gBundle stringByAppendingPathComponent:@"Contents/MacOS/Frameworks/Chromium Embedded Framework.framework"];
    // CEF reads its main bundle's Info.plist, and turns crashpad on when Resources/crash_reporter.cfg is there. iOS lets
    // it start no crashpad_handler, so it snapshotted the whole process in-process at every non-fatal NOTREACHED and its
    // log grew by a GB in minutes: the main bundle it gets is a copy of Steam Helper.app's Info.plist alone.
    NSString *helperApp = [gCode stringByAppendingPathComponent:@"Contents/MacOS/Frameworks/Steam Helper.app"];
    [NSFileManager.defaultManager createDirectoryAtPath:[helperApp stringByAppendingPathComponent:@"Contents"] withIntermediateDirectories:YES attributes:nil error:nil];
    [NSFileManager.defaultManager removeItemAtPath:[helperApp stringByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
    [NSFileManager.defaultManager copyItemAtPath:[gBundle stringByAppendingPathComponent:@"Contents/MacOS/Frameworks/Steam Helper.app/Contents/Info.plist"]
                                          toPath:[helperApp stringByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
    // Chromium's log in MacShack's own Logs, one per launch (Steam's --log-file appends to its cef_log.txt forever).
    NSString *logs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Logs"];
    NSString *cefLog = [logs stringByAppendingPathComponent:@"cef.log"];
    rename(cefLog.fileSystemRepresentation, [logs stringByAppendingPathComponent:@"cef.prev.log"].fileSystemRepresentation);
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (int i = 0; argv[i]; i++) [args addObject:@(argv[i])];
    // The last of a repeated switch wins, so these override Steam's own --log-file.
    [args addObjectsFromArray:@[@"--single-process", @"--js-flags=--jitless", @"--no-sandbox", @"--disable-breakpad",
                                @"--disable-software-rasterizer",   // no SwiftShader: it needs JIT, and its failing retries hit NOTREACHED
                                [@"--framework-dir-path=" stringByAppendingString:framework],
                                [@"--main-bundle-path=" stringByAppendingString:helperApp],
                                [@"--log-file=" stringByAppendingString:cefLog]]];
    // GPU (when Steam was not started with -cef-disable-gpu): ANGLE on Metal in-process, frames handed over as IOSurfaces;
    // the remote-layer path (CAContext contextWithCGSConnection:, CALayerHost) is macOS WindowServer API.
    [args addObject:@"--use-angle=metal"];
    NSUInteger features = [args indexOfObjectPassingTest:^BOOL(NSString *a, NSUInteger i, BOOL *stop) { return [a hasPrefix:@"--disable-features="]; }];
    if (features == NSNotFound) [args addObject:@"--disable-features=RemoteCoreAnimationAPI"];
    else args[features] = [args[features] stringByAppendingString:@",RemoteCoreAnimationAPI"];   // one switch: the last would win
    gHelperArgc = (int)args.count;
    gHelperArgv = calloc(args.count + 1, sizeof *gHelperArgv);   // lives for the process
    for (NSUInteger i = 0; i < args.count; i++) gHelperArgv[i] = strdup(args[i].UTF8String);
    int envc = 0;
    while (envp && envp[envc]) envc++;
    char **env = calloc((size_t)envc + 1, sizeof *env);
    for (int i = 0; i < envc; i++) env[i] = strdup(envp[i]);
    say([@"Steam Helper in-process: " stringByAppendingString:[args componentsJoinedByString:@" "]]);
    gHelperState = 1;
    NSString *code = [gCode stringByAppendingPathComponent:@"Contents/MacOS/Steam Helper.helper"];
    // From a main run-loop block, not the main dispatch queue: Chromium's loop never returns, and while a main-queue
    // block runs the main queue drains nothing else, so every later hop to main (steam_osx hiding its bootstrapper
    // window) would wait forever. Nested run-loop passes inside a run-loop block still drain it.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        NSString *error = nil;
        guest_main_t entry = loadMain(code, &error, rebindHelper);
        if (!entry) { say([@"Steam Helper did not load: " stringByAppendingString:error]); gHelperStatus = 127; gHelperState = 2; return; }
        say(@"calling Steam Helper main on the main thread");
        gHelperStatus = entry(gHelperArgc, gHelperArgv, env, NULL);
        say([NSString stringWithFormat:@"Steam Helper main returned %d", gHelperStatus]);
        gHelperState = 2;
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
    return kHelperPid;
}

// tier0's process API: a process handle is its pid. Flags 0x8 execv(argv) and 0x10 execvp(argv) carry an argv.
static pid_t steamCreateSimpleProcess(void *argvOrCommand, uint32_t flags, char **envp, const char *cwd) {
    if ((flags & 0x18) && isHelperBrowser(argvOrCommand) && ShackSteamSilentActive()) {
        say(@"Steam Helper not started: silent Steam");
        return 0;
    }
    if ((flags & 0x18) && isHelperBrowser(argvOrCommand)) return startHelper(argvOrCommand, envp ? envp : *_NSGetEnviron());
    return origCreateSimpleProcess(argvOrCommand, flags, envp, cwd);   // its fork fails cleanly (libShackSteamClient)
}

// --- games Steam starts ---
// steamclient starts a Mac game with posix_spawn of its executable (TetherGeist) or an app bundle with NSWorkspace
// (Mina). A game in Steam's steamapps/common runs in MacShack Play, a fresh process per game: native and Unity games'
// code prepared and signed for Play into the App Group (an Intel game runs from its own folder under AArchX, nothing
// prepared), Steam's arguments and launch environment in the launch note (container paths spelled through the shared
// home: Play cannot read MacShack's container), Play opened. Steam watches the stand-in pid (kevent EVFILT_PROC,
// waitpid, kill) until Play reports the end; nothing of the game loads here, so another game may follow.
static int (*origKevent)(int, const struct kevent *, int, struct kevent *, int, const struct timespec *);

// The bundle that holds path, when path is a game's executable in Steam's library; else nil. Some Mac depots are the
// bundle itself (steamapps/common/<Game>/Contents/MacOS/..., no .app: Super Money Ring), which macOS runs as well.
static NSString *steamGameApp(const char *path) {
    NSString *p = @(path);
    NSRange common = [p rangeOfString:@"/steamapps/common/" options:NSCaseInsensitiveSearch];
    NSRange bundle = [p rangeOfString:@"/Contents/MacOS/"];
    return common.location != NSNotFound && bundle.location != NSNotFound && bundle.location > NSMaxRange(common)
        ? [p substringToIndex:bundle.location] : nil;
}

static NSString *viaSharedHome(NSString *value) {
    NSString *group = ShackHomeGroup();
    if (!group) return value;
    for (NSString *home in @[NSHomeDirectory(), [@"/private" stringByAppendingString:NSHomeDirectory()]])
        for (NSString *folder in @[@"/Library/Application Support", @"/Library/Logs"])
            value = [value stringByReplacingOccurrencesOfString:[home stringByAppendingString:folder]
                                                     withString:[group stringByAppendingFormat:@"/Home%@", folder]];
    return value;
}
static NSDictionary<NSString *, NSString *> *environmentOf(char *const envp[]) {
    NSMutableDictionary<NSString *, NSString *> *env = [NSMutableDictionary dictionary];
    for (char *const *e = envp; e && *e; e++) {
        const char *eq = strchr(*e, '=');
        NSString *key = eq ? [[NSString alloc] initWithBytes:*e length:(NSUInteger)(eq - *e) encoding:NSUTF8StringEncoding] : nil;
        if (key) env[key] = @(eq + 1) ?: @"";
    }
    return env;
}
// Play could not open the drive the game is on (ShackPlay.h). Steam itself says nothing.
static void driveAway(int status) {
    if (status == ENODEV) ShackGameNotStarted(@"MacShack Play can't open the external drive. Check that it is plugged in, then start the game again.");
}
static void gameEnded(int status, NSString *exe) {   // the bridge's queue: Play reported the end, or its process went
    if (gGame.state != 1) return;
    gGame.status = status; gGame.state = 2;
    ShackSteamSilentGame(NO);
    say([NSString stringWithFormat:@"the game in MacShack Play ended (%d): back to Steam", status]);
    if (gGame.kq >= 0) {
        struct kevent ev;
        EV_SET(&ev, kGamePid, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
        origKevent(gGame.kq, &ev, 1, NULL, 0, NULL);
    }
    ShackHomePrefsSync();
    ShackHomeKeepGameLog(exe);   // the game's log where devicectl and AutoConfig read it
}

// Runs the game in app (a bundle in Steam's library) in MacShack Play with Steam's arguments (after argv[0]) and
// environment. 0, or the errno Steam reports: a game that cannot be prepared for Play does not run, and MacShack says why.
static int startSteamGame(NSString *app, NSArray<NSString *> *arguments, NSDictionary<NSString *, NSString *> *environment) {
    if (gGame.state == 1) { say(@"a game is running; Steam starts another only after it ends"); return EAGAIN; }
    // MacShack's options in the launch options (`MTL_HUD_ENABLED=1 SHACK_FPS=40`, no %command%): Steam on a Mac hands them
    // to the game as arguments (with %command% it runs `MTL_HUD_ENABLED=1` as the program and fails), so they are taken
    // out here as variables (ShackMacLaunchNote.h).
    NSDictionary<NSString *, NSString *> *vars;
    arguments = ShackMacGameArguments(arguments, environment ?: @{}, &vars);
    environment = vars;
    // One spelling for the game's paths: Steam's library sits behind Application Support's link into the shared home,
    // and checks that compare the bundle with listings inside it (GameMaker's) need the resolved one.
    // A game on the external drive: where it is there, Play opening the drive first (ShackSteamDrive.h)
    NSString *library = nil, *place = nil, *why = nil;
    app = ShackSteamDriveResolve(app, &library, &place, &why);
    if (!app) { ShackGameNotStarted(why); return ENOENT; }
    app = app.stringByResolvingSymlinksInPath;
    NSString *group = ShackHomeGroup(), *name = app.lastPathComponent.stringByDeletingPathExtension;
    say([NSString stringWithFormat:@"Steam starts %@: preparing it for MacShack Play", name]);
    NSString *arch = [ShackInstaller translationForAppPath:app];   // an Intel game: AArchX in Play, nothing prepared
    NSError *failure = nil;
    NSString *play = ShackPlayBundleID(ShackPlayHostBundleID());
    NSString *guests = [group stringByAppendingPathComponent:@"Guests"];
    NSString *code = !group ? nil : library ? [ShackInstaller playCodeRootForDriveAppPath:app place:place guests:guests identifier:play steam:YES error:&failure]
                                            : [ShackInstaller playCodeRootForAppPath:app guests:guests identifier:play steam:YES error:&failure];
    if (!code) {
        ShackGameNotStarted([NSString stringWithFormat:@"%@ could not be prepared for MacShack Play: %@", name,
                             group ? failure.localizedDescription : @"MacShack has no App Group container."]);
        return ENOEXEC;
    }
    NSDictionary *manifest = [NSDictionary dictionaryWithContentsOfFile:[group stringByAppendingFormat:@"/Guests/Play.Steam.%@/current.plist", name]];
    BOOL jit = [manifest[@"requiresJIT"] boolValue];
    // The note every store's Mac game has (SHACK_FPS, SHACK_SCALE, SHACK_RES over the tile's; SHACK_* in env; the
    // known fix), then Steam's own: its launch environment and the game's pid as Steam sees it.
    NSMutableDictionary *launch = ShackMacLaunchNote(app, code, group, arguments, environment, arch != nil, jit, ^NSString *(NSString *v) { return viaSharedHome(v); });
    NSArray<NSString *> *args = launch[@"args"];
    NSMutableDictionary<NSString *, NSString *> *env = [launch[@"env"] mutableCopy];
    for (NSString *key in environment)
        if ([key hasPrefix:@"Steam"] || [key hasPrefix:@"STEAM"]) env[key] = viaSharedHome(environment[key]);
    launch[@"env"] = env;
    launch[@"steam"] = @YES;
    launch[@"steamPid"] = @(kGamePid);
    if (library) launch[@"asIs"] = @YES;   // the player's own folder: nothing is written into it
    say([@"Steam for the game in Play: " stringByAppendingString:ShackSteamPreparePlayFiles([NSURL fileURLWithPath:group], play)]);   // after a Steam update too
    NSString *notes = [group stringByAppendingPathComponent:@"Launch"];
    [NSFileManager.defaultManager createDirectoryAtPath:notes withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![launch writeToFile:[notes stringByAppendingPathComponent:@"current.plist"] atomically:YES]) { say(@"launch note not written"); return EIO; }
    NSString *exe = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleExecutable"];
    gGame.app = app;
    gGame.state = 1;
    ShackSteamSilentGame(YES);
    ShackHomePrefsSync();   // the game's settings for Play
    say([NSString stringWithFormat:@"%@ runs in MacShack Play as pid %d (%lu arguments, %lu Steam variables%@)", name, kGamePid,
         (unsigned long)args.count, (unsigned long)env.count, arch ? @", Intel" : jit ? @", JIT" : @""]);
    // `MTL_HUD_ENABLED=1` in the game's launch options: Play's Metal HUD.
    NSMutableDictionary *query = [@{@"name": name} mutableCopy];
    if ([environment[@"MTL_HUD_ENABLED"] isEqualToString:@"1"]) query[@"hud"] = @"1";
    query[@"drive"] = library;
    ShackPlayStart(@"mac", query, ^(int status) { gameEnded(status, exe); if (library) driveAway(status); });
    return 0;
}

// Steam Play: `<tool>/run waitforexitandrun <game.exe> [args]` (Steam's environment: STEAM_COMPAT_INSTALL_PATH,
// STEAM_COMPAT_DATA_PATH, STEAM_COMPAT_APP_ID, ...) runs the game in MacShack Play. The game's settings are KEY=VALUE
// tokens in its launch options (NotProton's store; Properties > Compatibility writes them, steam-compat-panel.js). As
// NotProton's run script does with its own prefixes, the tokens with the engine's and MacShack's leave the game's
// arguments and go to Play (play/PlayOptions.m); anything else stays an argument to the game.
// ponytail: launch options that contain %command% put the tokens before the tool's path, where this does not look;
// the panel never writes %command%. Look at argv[0...] too if someone needs both.
static int startWindowsProgram(const char *tool, pid_t *pid, char *const argv[], char *const envp[]) {
    int argc = 0;
    while (argv && argv[argc]) argc++;
    NSString *verb = argc > 1 ? @(argv[1]) : @"";
    if (![verb isEqualToString:@"waitforexitandrun"] || argc < 3) {
        say([NSString stringWithFormat:@"Steam Play: '%@ %s' ends at once (not run in MacShack Play yet)", verb, argc > 2 ? argv[2] : ""]);
        if (pid) *pid = kToolPid;
        return 0;
    }
    if (gWindows.state == 1) { say(@"Steam Play: a Windows program is out in MacShack Play already"); return EAGAIN; }
    if (!ShackWindowsGamesSetUp()) {   // removed while this Steam runs: Steam Play itself goes at the next Steam start
        say(@"Steam Play: Windows games were removed (Settings > Windows games); not started");
        return ENOENT;
    }
    NSDictionary<NSString *, NSString *> *env = environmentOf(envp);
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    NSMutableArray<NSString *> *options = [NSMutableArray array];
    NSRegularExpression *option = [NSRegularExpression regularExpressionWithPattern:@"^(?:(?:MACSHACK|MADEIRA|DXMT|D3DM|FEX|MTL)_[A-Za-z0-9_]*|WINEDEBUG)=\\S*$" options:0 error:nil];
    for (int i = 3; i < argc; i++) {
        NSString *a = @(argv[i]) ?: @"";
        if ([option firstMatchInString:a options:0 range:NSMakeRange(0, a.length)]) [options addObject:a];
        else [args addObject:viaSharedHome(a)];
    }
    if (options.count) say([@"Steam Play: settings: " stringByAppendingString:[options componentsJoinedByString:@" "]]);
    // On the external drive: its program and folder there; its C: drive (compat) is on this device (ShackSteamDrive.h)
    NSString *library = nil, *why = nil;
    NSString *exe = ShackSteamDriveResolve(@(argv[2]) ?: @"", &library, NULL, &why);
    NSString *install = exe ? ShackSteamDriveResolve(env[@"STEAM_COMPAT_INSTALL_PATH"] ?: @"", &library, NULL, &why) : nil;
    if (!install) { ShackGameNotStarted(why); return ENOENT; }
    // Paths as Play can read them: Steam's default library is spelled through MacShack's container (as for Mac games).
    NSMutableDictionary<NSString *, NSString *> *query = [@{@"exe": viaSharedHome(exe),
        @"install": viaSharedHome(install), @"compat": viaSharedHome(env[@"STEAM_COMPAT_DATA_PATH"] ?: @""),
        @"appid": env[@"STEAM_COMPAT_APP_ID"] ?: env[@"SteamAppId"] ?: @"",
        @"args": [args componentsJoinedByString:@" "], @"options": [options componentsJoinedByString:@" "],
        // NotProton's launch, for the Steam API in Windows games (lsteamclient, the ntdll detour, Valve's DLLs in the prefix),
        // started by its steam.exe; Play prepares Valve's steamclient for it first.
        @"steam": @"1", @"shim": @"1",
        // "MacShack Play (D3DMetal)" chosen for the game: Play runs it on the engine in Windows/engine-d3dm.
        @"engine": ShackSteamPlayIsD3DMTool(tool) ? @"d3dm" : @""} mutableCopy];
    query[@"drive"] = library;
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(ShackPlayHostBundleID())];
    say([@"Steam Play: " stringByAppendingString:ShackSteamPreparePlayFiles(group, ShackPlayBundleID(ShackPlayHostBundleID()))]);
    gWindows.status = 0;
    gWindows.state = 1;
    say([NSString stringWithFormat:@"Steam Play: %s runs in MacShack Play%@ as pid %d", argv[2],
         query[@"engine"].length ? @" (D3DMetal)" : @"", kWindowsPid]);
    ShackSteamSilentGame(YES);
    ShackPlayStart(@"run", query, ^(int status) {
        gWindows.status = status;
        gWindows.state = 2;
        ShackSteamSilentGame(NO);
        say([NSString stringWithFormat:@"Steam Play: the Windows program ended (%d)", status]);
        if (library) driveAway(status);
    });
    if (pid) *pid = kWindowsPid;
    return 0;
}

mach_port_t ShackSteamClientIPCPort(void) {
    void *shim = dlopen("@rpath/libShackSteamClient.dylib", RTLD_LAZY | RTLD_NOLOAD);
    kern_return_t (*lookUp)(mach_port_t, const char *, mach_port_t *) = shim ? dlsym(shim, "bootstrap_look_up") : NULL;
    mach_port_t port = MACH_PORT_NULL;
    if (lookUp && lookUp(MACH_PORT_NULL, "com.valvesoftware.steam.ipctool", &port) != KERN_SUCCESS) port = MACH_PORT_NULL;
    return port;
}

void ShackSteamPlaySteamProbe(NSDictionary<NSString *, NSString *> *query) {
    if (gWindows.state == 1) { say(@"Steam client test: something is out in MacShack Play already"); return; }
    NSURL *group = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:ShackPlayGroup(ShackPlayHostBundleID())];
    say([@"Steam client test: " stringByAppendingString:ShackSteamPreparePlayFiles(group, ShackPlayBundleID(ShackPlayHostBundleID()))]);
    gWindows.status = 0;
    gWindows.state = 1;   // Steam sees Play's steamclient as this pid: alive while it is out
    ShackPlayStart(@"run", query, ^(int status) {
        gWindows.status = status;
        gWindows.state = 2;
        say([NSString stringWithFormat:@"Steam client test: MacShack Play ended (%d)", status]);
    });
}

static int steamPosixSpawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions, const posix_spawnattr_t *attr,
                           char *const argv[], char *const envp[]) {
    if (ShackSteamPlayIsTool(path)) return startWindowsProgram(path, pid, argv, envp);
    NSString *app = path ? steamGameApp(path) : nil;
    if (!app) {   // anything else goes to libShackSteamClient's refusal (SteamProcess.c), logged as before
        static int (*refuse)(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *, char *const[], char *const[]);
        void *shim = refuse ? NULL : dlopen("@rpath/libShackSteamClient.dylib", RTLD_LAZY | RTLD_NOLOAD);
        if (shim) refuse = dlsym(shim, "posix_spawn");
        return refuse ? refuse(pid, path, actions, attr, argv, envp) : EPERM;
    }
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (int i = 1; argv && argv[0] && argv[i]; i++) [args addObject:@(argv[i]) ?: @""];
    int e = startSteamGame(app, args, environmentOf(envp));
    if (!e && pid) *pid = kGamePid;
    return e;
}

// -[NSWorkspace launchApplicationAtURL:options:configuration:error:]: the app's executable from its Info.plist, the
// arguments and environment from the configuration; Steam reads the pid of the NSRunningApplication returned.
static Class gGameAppClass;   // the shim's NSRunningApplication as the game (made in ShackSteamClientInstall)
static id steamLaunchApplication(id self, SEL _cmd, NSURL *url, NSUInteger options, NSDictionary *config, NSError **error) {
    NSString *exe = [NSDictionary dictionaryWithContentsOfFile:[url.path stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleExecutable"];
    NSString *path = exe.length ? [url.path stringByAppendingFormat:@"/Contents/MacOS/%@", exe] : nil;
    NSString *app = path ? steamGameApp(path.fileSystemRepresentation) : nil;
    int e = ENOTSUP;
    if (app) e = startSteamGame(app, config[@"NSWorkspaceLaunchConfigurationArguments"] ?: @[], config[@"NSWorkspaceLaunchConfigurationEnvironment"] ?: @{});
    else say([@"Steam launches an app outside its library: refused: " stringByAppendingString:url.path]);
    if (e) { if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:e userInfo:nil]; return nil; }
    return [gGameAppClass new];
}

// Steam finds the focused window's process with CGWindowListCopyWindowInfo (the front window first, its owner pid) and
// sends a pad's input to Big Picture only while that is its web helper. The windows on screen, front first, each owned by
// the stand-in process that made it: Steam Helper's (made on the main thread) 1000001, else Steam. While a game is in
// front (MacShack Play) its window comes first, as on a Mac: Steam then gives the pad to the game, with the game's layout.
NSArray *ShackAppKitFrontWindows(void);   // libShackAppKit, NSWindow objects
static int windowOwner(id w) {   // the AppKit shim's NSWindow: its own method, typed
    return ((BOOL (*)(id, SEL))objc_msgSend)(w, sel_registerName("shack_mainThreadWindow")) ? kHelperPid : getpid();
}
static pid_t gameInFront(void) {   // its stand-in process, or 0
    return !ShackPadLinkGameInFront() ? 0 : gWindows.state == 1 ? kWindowsPid : gGame.state == 1 ? kGamePid : 0;
}
static CFArrayRef steamWindowList(uint32_t option, uint32_t relativeToWindow) {
    NSMutableArray *list = [NSMutableArray array];
    for (id w in ShackAppKitFrontWindows()) {
        int pid = windowOwner(w);
        CGRect frame = ((CGRect (*)(id, SEL))objc_msgSend)(w, sel_registerName("frame"));
        NSInteger number = ((NSInteger (*)(id, SEL))objc_msgSend)(w, sel_registerName("windowNumber"));
        NSString *title = ((NSString *(*)(id, SEL))objc_msgSend)(w, sel_registerName("title"));
        NSDictionary *bounds = CFBridgingRelease(CGRectCreateDictionaryRepresentation(frame));
        [list addObject:@{@"kCGWindowNumber": @(number), @"kCGWindowOwnerPID": @(pid),
                          @"kCGWindowOwnerName": pid == kHelperPid ? @"Steam Helper" : @"steam_osx",
                          @"kCGWindowName": title ?: @"", @"kCGWindowLayer": @0, @"kCGWindowBounds": bounds,
                          @"kCGWindowIsOnscreen": @YES, @"kCGWindowAlpha": @1.0, @"kCGWindowSharingState": @1,
                          @"kCGWindowStoreType": @2, @"kCGWindowMemoryUsage": @0}];
    }
    pid_t game = gameInFront();
    if (game && list.count) {   // over all of the screen, as Big Picture's window is
        NSMutableDictionary *window = [list[0] mutableCopy];
        [window addEntriesFromDictionary:@{@"kCGWindowNumber": @(game), @"kCGWindowOwnerPID": @(game), @"kCGWindowName": @"",
                                           @"kCGWindowOwnerName": gGame.app.lastPathComponent.stringByDeletingPathExtension ?: @"Game"}];
        [list insertObject:window atIndex:0];
    }
    return (CFArrayRef)CFBridgingRetain(list);
}

// Steam's UI also asks NSWorkspace for the frontmost application and gives Steam Input its pid as the focused window's
// owner: Big Picture's controller config (769) only while that is the owner of Big Picture's window, the web helper.
@interface ShackSteamFrontApp : NSObject
@property (nonatomic) pid_t processIdentifier;
@end
@implementation ShackSteamFrontApp
@end
static id steamFrontmostApplication(id self, SEL _cmd) {
    ShackSteamFrontApp *app = [ShackSteamFrontApp new];
    id front = ShackAppKitFrontWindows().firstObject;
    pid_t game = gameInFront();
    app.processIdentifier = game ?: (front ? windowOwner(front) : getpid());
    ShackPadLinkSteamKnows(game != 0);
    static _Atomic pid_t last;   // diagnostic: Steam Input uses Big Picture's pad config only while this is the helper
    if (atomic_exchange(&last, app.processIdentifier) != app.processIdentifier)
        say([NSString stringWithFormat:@"front app for Steam Input: pid %d (%@)", app.processIdentifier, game ? @"the game" : front ? [front valueForKey:@"title"] : @"no window"]);
    return app;
}

// A layout that turns the pad into keys posts them for the app in front (CGEventPost). While that is the game they are not
// Big Picture's. ponytail: dropped; sent on to MacShack Play when a game needs such a layout.
static void steamEventPost(uint32_t tap, CFTypeRef event) {
    void (*post)(uint32_t, CFTypeRef) = (void (*)(uint32_t, CFTypeRef))dlsym(RTLD_DEFAULT, "CGEventPost");   // libShackCG's
    if (!gameInFront()) { if (post) post(tap, event); return; }
    static atomic_bool said;
    if (!atomic_exchange(&said, true)) say(@"the game's layout sends keys: not passed on");
}

// Steam watches a game's pid with kevent(EVFILT_PROC). The stand-in pid becomes an EVFILT_USER event of the same ident on
// the same kqueue, triggered when the game ends and handed back to Steam as the NOTE_EXIT it asked for.
static int steamKevent(int kq, const struct kevent *changes, int nchanges, struct kevent *events, int nevents, const struct timespec *timeout) {
    struct kevent local[nchanges > 0 ? nchanges : 1];
    BOOL added = NO;
    for (int i = 0; i < nchanges; i++) {
        local[i] = changes[i];
        if (changes[i].filter != EVFILT_PROC || changes[i].ident != kGamePid) continue;
        local[i].filter = EVFILT_USER;
        local[i].fflags = 0;
        if (changes[i].flags & EV_ADD) { gGame.kq = kq; added = YES; local[i].flags |= EV_ONESHOT; }   // once, as an exit: the next game's watch starts untriggered
        if ((changes[i].flags & EV_DELETE) && gGame.kq == kq) gGame.kq = -1;
    }
    if (added && gGame.state == 2) {   // it ended before Steam looked
        struct kevent ev;
        EV_SET(&ev, kGamePid, EVFILT_USER, 0, NOTE_TRIGGER, 0, NULL);
        origKevent(kq, &ev, 1, NULL, 0, NULL);
    }
    int n = origKevent(kq, nchanges ? local : changes, nchanges, events, nevents, timeout);
    for (int i = 0; i < n; i++) {
        if (events[i].filter != EVFILT_USER || events[i].ident != kGamePid) continue;
        events[i].filter = EVFILT_PROC;
        events[i].fflags = NOTE_EXIT | NOTE_EXITSTATUS;
        events[i].data = W_EXITCODE(gGame.status, 0);
    }
    return n;
}

void ShackSteamClientInstall(NSString *bundle, NSString *code) {
    gBundle = bundle; gCode = code;
    // The helper's private images report Steam's originals: tier0 finds steamui and steam.cfg beside its own image.
    NSMutableDictionary<NSString *, NSString *> *aliases = [NSMutableDictionary dictionary];
    for (NSString *original in ShackSteamHelperFiles()) aliases[ShackSteamHelperFiles()[original]] = original;
    ShackHooksSetImageAliases(aliases);
    struct rebinding r[] = {
        {"CreateSimpleProcess", steamCreateSimpleProcess, (void **)&origCreateSimpleProcess},
        {"kill", steamKill, (void **)&origKill},
        {"waitid", steamWaitid, (void **)&origWaitid},
        {"waitpid", steamWaitpid, (void **)&origWaitpid},
        {"_NSGetArgc", steamGetArgc, (void **)&origGetArgc},
        {"_NSGetArgv", steamGetArgv, (void **)&origGetArgv},
        {"posix_spawn", steamPosixSpawn, NULL},
        {"kevent", steamKevent, NULL},
        {"CGWindowListCopyWindowInfo", steamWindowList, NULL},
        {"CGEventPost", steamEventPost, NULL},
    };
    origKevent = dlsym(RTLD_DEFAULT, "kevent");   // libsystem's: fishhook fills an original only from images loaded now
    rebind_symbols(r, sizeof r / sizeof *r);   // every image, and those loaded later (Steam's own)
    Method front = class_getInstanceMethod(NSClassFromString(@"NSWorkspace"), sel_registerName("frontmostApplication"));
    if (front) method_setImplementation(front, (IMP)steamFrontmostApplication);
    // steamui reads frontmostApplication again only after NSWorkspace says the active app changed (its observers set a
    // flag, any thread will do): said here when the front window's owner changes (Steam's bootstrapper window, then
    // Big Picture's), so Steam Input gives the pad to Big Picture.
    // ponytail: polled twice a second; a hook where the shim orders windows if the half-second lag ever matters.
    static dispatch_source_t focus;
    static pid_t announced;
    focus = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(focus, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(focus, ^{
        id window = ShackAppKitFrontWindows().firstObject;
        pid_t owner = gameInFront() ?: (window ? windowOwner(window) : getpid());
        if (owner == announced) return;
        announced = owner;
        [NSNotificationCenter.defaultCenter postNotificationName:@"NSWorkspaceDidActivateApplicationNotification" object:nil];
    });
    dispatch_resume(focus);
    // Games Steam starts as app bundles, and the NSRunningApplication it gets back: the game's pid, bundle and end.
    // Added here, not in libShackSteamClient, which loads with steam_osx: after this, and a category there would win.
    Class running = NSClassFromString(@"NSRunningApplication"), workspace = NSClassFromString(@"NSWorkspace");
    if (running && workspace && (gGameAppClass = objc_allocateClassPair(running, "ShackSteamGameApp", 0))) {
        class_addMethod(gGameAppClass, sel_registerName("processIdentifier"), imp_implementationWithBlock(^pid_t(id s) { return kGamePid; }), "i@:");
        class_addMethod(gGameAppClass, sel_registerName("isTerminated"), imp_implementationWithBlock(^BOOL(id s) { return gGame.state == 2; }), "B@:");
        class_addMethod(gGameAppClass, sel_registerName("bundleURL"), imp_implementationWithBlock(^NSURL *(id s) { return [NSURL fileURLWithPath:gGame.app]; }), "@@:");
        class_addMethod(gGameAppClass, sel_registerName("bundleIdentifier"), imp_implementationWithBlock(^NSString *(id s) {
            return [NSDictionary dictionaryWithContentsOfFile:[gGame.app stringByAppendingPathComponent:@"Contents/Info.plist"]][@"CFBundleIdentifier"];
        }), "@@:");
        class_addMethod(gGameAppClass, sel_registerName("terminate"), imp_implementationWithBlock(^BOOL(id s) {
            if (gGame.state != 1) return NO;
            say(@"Steam asked the game to quit: MacShack Play asks it");
            ShackPlayRequestQuit();
            return YES;
        }), "B@:");
        class_addMethod(gGameAppClass, sel_registerName("forceTerminate"), class_getMethodImplementation(gGameAppClass, sel_registerName("terminate")), "B@:");
        // Steam brings the game to the front: Resume in its menu. It does so at the end of a launch too, when Play is on its
        // way or there already: only from MacShack's own screen.
        class_addMethod(gGameAppClass, sel_registerName("activateWithOptions:"), imp_implementationWithBlock(^BOOL(id s, NSUInteger options) {
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL here = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
                say(here ? @"Steam brings the game to the front" : @"Steam brings the game to the front: MacShack is not, nothing to do");
                if (here) ShackPlayShow();
            });
            return YES;
        }), "B@:Q");
        objc_registerClassPair(gGameAppClass);
        // A Windows program's: Steam knows it by its pid only.
        Class windows = objc_allocateClassPair(gGameAppClass, "ShackSteamWindowsApp", 0);
        class_addMethod(windows, sel_registerName("processIdentifier"), imp_implementationWithBlock(^pid_t(id s) { return kWindowsPid; }), "i@:");
        class_addMethod(windows, sel_registerName("isTerminated"), imp_implementationWithBlock(^BOOL(id s) { return gWindows.state != 1; }), "B@:");
        class_addMethod(windows, sel_registerName("bundleURL"), imp_implementationWithBlock(^NSURL *(id s) { return nil; }), "@@:");
        class_addMethod(windows, sel_registerName("bundleIdentifier"), imp_implementationWithBlock(^NSString *(id s) { return nil; }), "@@:");
        IMP quit = imp_implementationWithBlock(^BOOL(id s) { return steamKill(kWindowsPid, SIGTERM) == 0; });
        class_addMethod(windows, sel_registerName("terminate"), quit, "B@:");
        class_addMethod(windows, sel_registerName("forceTerminate"), quit, "B@:");
        objc_registerClassPair(windows);
        // Steam's Stop finds the game again by its pid, then terminates it (the shim has no such lookup: nil, no Stop).
        class_addMethod(object_getClass(running), sel_registerName("runningApplicationWithProcessIdentifier:"), imp_implementationWithBlock(^id(id cls, pid_t pid) {
            if (pid == kGamePid) return gGame.state == 1 ? [gGameAppClass new] : nil;
            if (pid == kWindowsPid) return gWindows.state == 1 ? [windows new] : nil;
            return pid == getpid() ? [cls valueForKey:@"currentApplication"] : nil;
        }), "@@:i");
        class_replaceMethod(workspace, sel_registerName("launchApplicationAtURL:options:configuration:error:"), (IMP)steamLaunchApplication, "@@:@Q@^@");
    }
}
