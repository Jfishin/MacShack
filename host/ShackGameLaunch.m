#import "ShackGameLaunch.h"
#import "ShackDotNet.h"
#import "ShackHome.h"
#import "ShackHooks.h"
#import "ShackMask.h"
#import "ShackMetal.h"
#import "ShackSwap.h"
#import <dlfcn.h>
#import <locale.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <pthread.h>
#import <unistd.h>
#import <crt_externs.h>

// How a Mac game starts in MacShack Play; MacShack starts the Steam client with ShackStartGuest.

typedef int (*guest_main_t)(int, char **, char **, char **);
extern char **environ;
extern void ShackSetGuestCommandLine(int argc, char **argv);

static NSError *err(NSString *msg) { return [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

static const struct mach_header_64 *headerForPath(NSString *path) {
    // realpath, not stringByResolvingSymlinksInPath: the latter strips /private, dyld keeps it.
    char want[PATH_MAX];
    if (!realpath(path.fileSystemRepresentation, want)) return NULL;
    for (uint32_t i = _dyld_image_count(); i-- > 0;) {
        const char *n = _dyld_get_image_name(i);
        if (n && strcmp(n, want) == 0) return (const struct mach_header_64 *)_dyld_get_image_header(i);
    }
    return NULL;
}

static guest_main_t entryPoint(const struct mach_header_64 *h) {
    const uint8_t *p = (const uint8_t *)h + sizeof *h;
    for (uint32_t i = 0; i < h->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)p;
        if (lc->cmd == LC_MAIN) return (guest_main_t)((const uint8_t *)h + ((const struct entry_point_command *)lc)->entryoff);
        p += lc->cmdsize;
    }
    return NULL;
}

struct guest_args { const char *path; guest_main_t main; int argc; char **argv; int rc; dispatch_semaphore_t loaded, done; NSString *loadError; };

// The guest image is loaded on the thread that then runs its main, as in a Mac process: static initializers record
// "the main thread" (Godot 3's Thread::main_thread_id), and a game whose main ran elsewhere deferred its GDNative
// plugins forever (Cosmic Call: GodotSteam never loaded, Steam stayed null).
static void *guestThread(void *arg) {
    struct guest_args *g = arg;
    pthread_setname_np("guest-main");
    ShackHooksAdoptMainThread();
    *_NSGetArgc() = g->argc;
    *_NSGetArgv() = g->argv;
    ShackSetGuestCommandLine(g->argc, g->argv);
    void *h = dlopen(g->path, RTLD_NOW | RTLD_GLOBAL | RTLD_FIRST);
    const struct mach_header_64 *hdr = h ? headerForPath(@(g->path)) : NULL;
    g->main = hdr ? entryPoint(hdr) : NULL;
    if (!h) g->loadError = @(dlerror());
    else if (!g->main) g->loadError = @"guest image loaded but LC_MAIN not found";
    dispatch_semaphore_signal(g->loaded);
    if (g->loadError) return NULL;
    g->rc = g->main(g->argc, g->argv, environ, NULL);   // ponytail: `apple` vector NULL; add if a game reads it
    if (!g->done) { NSLog(@"[MacShack] guest main returned %d", g->rc); ShackGuestEnded(g->rc); }   // SDL games end here
    if (g->done) dispatch_semaphore_signal(g->done);
    return NULL;
}

// Intel engine defaults, so a game needs no .args (MacShack's list and the Steam client alike): Unity renders with Metal
// when its build has Metal shaders (-force-metal for Unity 2018 and older); desktop GL on ES (CGL included) serves the
// rest: Chowdren, SDL, and Unity builds that ship only GL shaders (Subnautica, Aragami). Sets SHACK_OPENGL, which
// ShackHooksInstall reads.
static NSArray<NSString *> *ShackTranslatedArgs(NSString *appPath, NSArray<NSString *> *args) {
    BOOL unity = [NSFileManager.defaultManager fileExistsAtPath:[appPath stringByAppendingPathComponent:@"Contents/Resources/Data"]];
    BOOL renderer = NO;
    for (NSString *a in args) renderer |= [a hasPrefix:@"-force-"] && ([a hasSuffix:@"metal"] || [a hasSuffix:@"glcore"] || [a hasSuffix:@"opengl"]);
    setenv("SHACK_OPENGL", "1", 0);
    // On metalgldrv (SHACK_GL, from the game's known fix or .args) an Intel game is shown what a Mac shows it, OpenGL 4.1
    // and no ARB/KHR/vendor extensions: AArchX can only call the functions macOS's OpenGL.framework declares, and a
    // game that reads "4.6" or GL_KHR_debug calls a newer one through a pointer that is NULL (LÖVE's
    // glDebugMessageCallback: Gravity Circuit). A game that names its own version (Batman: 2.1) keeps its own list.
    const char *gl = getenv("SHACK_GL");
    if (gl && !strcmp(gl, "metalgldrv") && !getenv("METALGLDRV_VERSION_STRING")) {
        setenv("METALGLDRV_VERSION_STRING", "4.1 Metal - 90.5", 1);
        setenv("METALGLDRV_GLSL_VERSION_STRING", "4.10", 0);
        setenv("METALGLDRV_HIDE_EXTENSIONS", "GL_ARB_* GL_KHR_* GL_AMD_* GL_ATI_* GL_NV_* GL_NVX_* GL_INTEL_* GL_MESA_* GL_OES_*", 0);
    }
    return unity && !renderer ? [args arrayByAddingObject:@"-force-metal"] : args;
}

// GameMaker's Mac runner (its data is game.ios) and Godot 3 draw only with OpenGL; neither has a Metal path to fall back
// to. A Godot game's .pck starts "GDPC", the pack format, then the engine's major version (32-bit little-endian). Godot
// 4's default renderers (Forward+, Mobile) use Metal; its Compatibility renderer is OpenGL and is not detected here.
BOOL ShackDrawsWithOpenGL(NSString *appPath) {
    NSString *resources = [appPath stringByAppendingPathComponent:@"Contents/Resources"];
    if ([NSFileManager.defaultManager fileExistsAtPath:[resources stringByAppendingPathComponent:@"game.ios"]]) return YES;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:resources error:NULL]) {
        if (![name.pathExtension isEqualToString:@"pck"]) continue;
        NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:[resources stringByAppendingPathComponent:name]];
        NSData *head = [file readDataUpToLength:12 error:NULL];
        [file closeFile];
        if (head.length < 12 || memcmp(head.bytes, "GDPC", 4)) continue;
        uint32_t major;
        memcpy(&major, (const uint8_t *)head.bytes + 8, 4);
        if (major >= 1 && major <= 3) return YES;
    }
    return NO;
}

// The virtual pad's identity for a game (SHACK_HID_PAD, ShackHID.m; NULL: the Xbox Wireless Controller, 045e:02fd).
// Rewired (Unity) maps the 2019 identity as an unknown controller before 2019 (Cuphead: up/down swapped) and knows the
// 2016 one in every version. Older Feral ports carry their own list of known pads (Resources/InputDevices/<kind>/<pad>.plist,
// VendorID and ProductID) and ignore any other (Batman: Arkham Asylum knows the wired Xbox 360 pad, no Xbox Wireless one).
// SDL2 up to 2.0.4 names pads in its built-in mappings by an id of vendor and product only (the 360 pad:
// 5e040000000000008e02000000000000) and has no Xbox Wireless entry; a game that keeps only mapped pads
// (SDL_IsGameController) sees none of the default identity (Titan Souls: SDL 2.0.3, "Not a game controller").
static BOOL OldSDL(NSString *appPath) {
    NSData *x360 = [@"5e040000000000008e02000000000000," dataUsingEncoding:NSASCIIStringEncoding];
    NSData *wireless = [@"5e040000fd02" dataUsingEncoding:NSASCIIStringEncoding];   // a later SDL's own entry
    for (NSString *dir in @[@"Contents/Frameworks", @"Contents/MacOS"]) {
        NSString *root = [appPath stringByAppendingPathComponent:dir];
        for (NSString *rel in [NSFileManager.defaultManager enumeratorAtPath:root]) {
            NSString *name = rel.lastPathComponent;
            if (![name isEqualToString:@"SDL2"] && !([name hasPrefix:@"libSDL2"] && [name.pathExtension isEqualToString:@"dylib"])) continue;
            NSData *lib = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:rel] options:NSDataReadingMappedIfSafe error:NULL];
            NSRange all = NSMakeRange(0, lib.length);
            if (lib && [lib rangeOfData:x360 options:0 range:all].location != NSNotFound &&
                [lib rangeOfData:wireless options:0 range:all].location == NSNotFound) return YES;
        }
    }
    return NO;
}

const char *ShackPadIdentity(NSString *appPath) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:[appPath stringByAppendingString:@"/Contents/Resources/Data/Managed/Rewired_Core.dll"]]) return "xbox2016";
    NSString *devices = [appPath stringByAppendingPathComponent:@"Contents/Resources/InputDevices"];
    BOOL x360 = NO;
    for (NSString *rel in [fm enumeratorAtPath:devices]) {
        if (![rel.pathExtension isEqualToString:@"plist"]) continue;
        NSDictionary *pad = [NSDictionary dictionaryWithContentsOfFile:[devices stringByAppendingPathComponent:rel]];
        if (![pad isKindOfClass:NSDictionary.class] || [pad[@"VendorID"] intValue] != 0x45E) continue;
        int product = [pad[@"ProductID"] intValue];
        if (product == 0x2FD || product == 0x2E0) return NULL;   // it knows the Xbox Wireless Controller
        x360 |= product == 0x28E;
    }
    return x360 || OldSDL(appPath) ? "xbox360" : NULL;
}

// Translated x86 fills a pool faster than Mono (Hades: 51 MB in its first 14 s; Celeste's x86 Mono JIT: 256 MB in
// 4.5 min); AArchX flushes a full one and translates again.
static int ShackTranslatedJITMB(NSString *appPath) {
    return [NSFileManager.defaultManager fileExistsAtPath:[appPath stringByAppendingPathComponent:@"Contents/Resources/monoconfig"]] ? 1024 : 512;
}

void ShackRedirectOutput(NSString *logPath) {
    // The previous run's log survives one relaunch (a crash is usually reported after the game was started again).
    rename(logPath.fileSystemRepresentation, [logPath.stringByDeletingPathExtension stringByAppendingString:@".prev.log"].fileSystemRepresentation);
    int fd = open(logPath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;
    dup2(fd, STDOUT_FILENO); dup2(fd, STDERR_FILENO); close(fd);
    setvbuf(stdout, NULL, _IOLBF, 0); setvbuf(stderr, NULL, _IONBF, 0);
}

BOOL ShackStartGuest(NSString *exePath, NSString *argv0, NSArray<NSString *> *args, dispatch_semaphore_t done, int *rcOut, NSError **error) {
    static struct guest_args g;
    int argc = 1 + (int)args.count;
    char **argv = calloc((size_t)argc + 1, sizeof *argv);   // lives for the process
    argv[0] = strdup(argv0.fileSystemRepresentation);
    for (int i = 1; i < argc; i++) argv[i] = strdup(args[(NSUInteger)i - 1].UTF8String);
    g = (struct guest_args){ strdup(exePath.fileSystemRepresentation), NULL, argc, argv, 0, dispatch_semaphore_create(0), done, nil };
    pthread_attr_t at; pthread_attr_init(&at); pthread_attr_setstacksize(&at, 64 << 20);
    pthread_t t; int e = pthread_create(&t, &at, guestThread, &g);
    if (e) { if (error) *error = err([NSString stringWithFormat:@"pthread_create: %d", e]); return NO; }
    // Static initializers may hop to the main queue (ShackMainSync): keep this thread's run loop turning while waiting.
    while (dispatch_semaphore_wait(g.loaded, DISPATCH_TIME_NOW)) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    if (g.loadError) { if (error) *error = err(g.loadError); return NO; }
    if (done) { dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER); if (rcOut) *rcOut = g.rc; }
    return YES;
}

// Documents/Games/<Name>.args: one argument per line; written with defaults on first launch so the user can edit it.
// --shack-watch (opts into ShackWatchStart's full sampling/capture) and --shack-jit-mb=N (Mono JIT pool size,
// default 128) and --shack-gputrace[=S] (allows GPU traces: on request via Documents/Logs/gputrace.request, and after S seconds if given) are MacShack-only tokens,
// stripped before the args reach the guest. --shack-env=NAME=VALUE sets an environment variable for the game
// (SHACK_OPENGL=1: desktop OpenGL on ES for GLFW guests, shims/AppKit/ShackGL.m).
static NSArray<NSString *> *ShackParseArgs(NSArray<NSString *> *lines, BOOL *watchOut, int *jitMBOut, int *traceSecOut);
NSArray<NSString *> *ShackGuestArgs(NSString *path, BOOL *watchOut, int *jitMBOut, int *traceSecOut) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text) {
        // Unity's flags only for Unity games (Contents/Resources/Data): strict parsers reject them (Factorio: "-s").
        NSString *data = [[path.stringByDeletingPathExtension stringByAppendingPathExtension:@"app"] stringByAppendingPathComponent:@"Contents/Resources/Data"];
        text = [NSFileManager.defaultManager fileExistsAtPath:data] ? @"-stdout\n-FullStdOutLogOutput\n-nosplash\n" : @"";
        [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    return ShackParseArgs([text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet], watchOut, jitMBOut, traceSecOut);
}

static NSArray<NSString *> *ShackParseArgs(NSArray<NSString *> *lines, BOOL *watchOut, int *jitMBOut, int *traceSecOut) {
    NSMutableArray *a = [NSMutableArray array];
    BOOL watch = NO;
    for (NSString *l in lines) {
        NSString *t = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!t.length) continue;
        // iOS's keyboard turns `--` into an em dash (smart punctuation) in Steam's launch options field
        if ([t hasPrefix:@"\u2014shack-"]) t = [@"--" stringByAppendingString:[t substringFromIndex:1]];
        if ([t isEqualToString:@"--shack-watch"]) { watch = YES; continue; }
        if ([t hasPrefix:@"--shack-gputrace"]) { int sec = [t hasPrefix:@"--shack-gputrace="] ? [t substringFromIndex:17].intValue : 0; *traceSecOut = sec > 0 ? sec : -1; continue; }
        if ([t hasPrefix:@"--shack-env="]) {
            NSString *kv = [t substringFromIndex:12]; NSRange eq = [kv rangeOfString:@"="];
            if (eq.location != NSNotFound && eq.location) setenv([kv substringToIndex:eq.location].UTF8String, [kv substringFromIndex:NSMaxRange(eq)].UTF8String, 1);
            NSLog(@"[MacShack] --shack-env %@", kv);
            continue;
        }
        if ([t hasPrefix:@"--shack-jit-mb="]) { if (jitMBOut) { int mb = [t substringFromIndex:15].intValue; *jitMBOut = mb >= 16 && mb <= 1024 ? mb : 128; } continue; }
        [a addObject:t];
    }
    if (watchOut) *watchOut = watch;
    // SHACK_CTYPE=<locale> (diagnostic): the process's LC_CTYPE for multibyte conversions. Crimson Desert writes its
    // Korean error messages through wcstombs, which the default C locale turns into blank log lines.
    const char *ctype = getenv("SHACK_CTYPE");
    if (ctype) { const char *got = setlocale(LC_CTYPE, ctype); NSLog(@"[MacShack] LC_CTYPE %s: %s", ctype, got ?: "failed"); }
    return a;
}

NSArray<NSString *> *ShackLaunchArgs(NSDictionary *launch, BOOL *watchOut, int *jitMBOut, int *traceSecOut) {
    NSArray *given = launch[@"args"];
    if (![given isKindOfClass:NSArray.class]) return ShackGuestArgs(launch[@"argsFile"], watchOut, jitMBOut, traceSecOut);
    *watchOut = NO; *traceSecOut = 0;
    if (jitMBOut) *jitMBOut = 0;
    // MacShack's own options (`--shack-gputrace=<s>`, `--shack-env=K=V`, ...) work in Steam's launch options too.
    BOOL watchGiven = NO;
    given = ShackParseArgs(given, &watchGiven, jitMBOut, traceSecOut);
    *watchOut = watchGiven;
    // A game Steam started: Steam's arguments, then MacShack's known fix for the game (AutoConfig.known, the launch
    // note's fixArgs). An option the fix names replaces Steam's (`--rendering-driver opengl3`: Parking Garage Rally Circuit).
    BOOL watchFix = NO;
    NSArray<NSString *> *fix = [launch[@"fixArgs"] isKindOfClass:NSArray.class] ? ShackParseArgs(launch[@"fixArgs"], &watchFix, jitMBOut, traceSecOut) : @[];
    *watchOut = watchGiven || watchFix;
    if (!fix.count) return given;
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (NSUInteger i = 0; i < given.count; i++) {
        if (![given[i] hasPrefix:@"-"] || ![fix containsObject:given[i]]) { [args addObject:given[i]]; continue; }
        if (i + 1 < given.count && ![given[i + 1] hasPrefix:@"-"]) i++;   // the option's value goes with it
    }
    [args addObjectsFromArray:fix];
    NSLog(@"[MacShack] known fix for this game: %@", [fix componentsJoinedByString:@" "]);
    return args;
}

NSString *ShackLaunchArgsForLog(NSArray<NSString *> *args) {
    // Each argument masked on its own, one with spaces quoted first: the line is space-joined, and a quoted argument
    // is masked to its closing quote (legendary's "-epicusername=<display name>" can hold spaces).
    NSMutableArray<NSString *> *shown = [NSMutableArray arrayWithCapacity:args.count];
    for (NSString *arg in args)
        [shown addObject:ShackMaskSecrets([arg rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet].location == NSNotFound
                                          ? arg : [NSString stringWithFormat:@"\"%@\"", arg])];
    return [shown componentsJoinedByString:@" "];
}

NSDictionary *ShackGamePrepareProcess(NSDictionary *launch, NSError **error) {
    // The guest sees its bundle at a standardized path, as on a Mac, where the two agree: directory listings give
    // /private/var/..., which -stringByStandardizingPath turns into /var/... GameMaker's file sandbox compares the two
    // and rejects its own game.ios otherwise ("not in bundle", then a null ini). Host checks use realpath (gGuestRoot).
    NSString *appPath = [launch[@"app"] stringByStandardizingPath], *codeRoot = launch[@"code"], *logs = launch[@"logs"];
    BOOL translate = [launch[@"translate"] boolValue];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSString *exeName = info[@"CFBundleExecutable"];
    if (![exeName isKindOfClass:NSString.class] || !exeName.length) { if (error) *error = err(@"no CFBundleExecutable in Info.plist"); return nil; }
    // MonoKickstart (Terraria): exeName is a shell script, which the installer left out; it prepared <exeName>.bin.osx.
    NSString *binName = exeName, *kick = [exeName stringByAppendingString:@".bin.osx"];
    if (![NSFileManager.defaultManager fileExistsAtPath:[codeRoot stringByAppendingFormat:@"/Contents/MacOS/%@", exeName]] &&
        [NSFileManager.defaultManager fileExistsAtPath:[codeRoot stringByAppendingFormat:@"/Contents/MacOS/%@", kick]]) binName = kick;
    NSString *exePath = [appPath stringByAppendingFormat:@"/Contents/MacOS/%@", binName];
    NSString *codePath = [codeRoot stringByAppendingFormat:@"/Contents/MacOS/%@", binName];
    // HOME is the container for every game, as on a Mac where all games share ~: engines that build paths from HOME
    // (Godot) and engines that ask NSSearchPath (Unity, Unreal, SDL) land in the same Library, one folder per cloud
    // root.
    NSString *home = launch[@"home"] ?: NSHomeDirectory();
    [NSFileManager.defaultManager createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("HOME", home.fileSystemRepresentation, 1);
    setenv("TMPDIR", NSTemporaryDirectory().fileSystemRepresentation, 1);
    chdir([appPath stringByAppendingPathComponent:@"Contents/MacOS"].fileSystemRepresentation);
    ShackRedirectOutput([logs stringByAppendingFormat:@"/%@.log", exeName]);
    NSLog(@"[MacShack] launching %@", exePath);
    NSLog(@"[MacShack] code=%@ data=%@", codePath, appPath);
    // Before ShackHooksInstall: it creates the Metal device, and a GPU trace needs MTL_CAPTURE_ENABLED set before that.
    BOOL watchArg = NO; int jitMB = 0, traceSec = 0;
    NSArray *args = ShackLaunchArgs(launch, &watchArg, &jitMB, &traceSec);
    if (!jitMB) jitMB = translate ? ShackTranslatedJITMB(appPath) : ShackIsDotNetApp(exePath) ? 1024 : 128;
    NSLog(@"[MacShack] args %@", ShackLaunchArgsForLog(args));
    if (traceSec) {
        setenv("MTL_CAPTURE_ENABLED", "1", 1);
        NSLog(@"[MacShack] GPU traces enabled%@", traceSec > 0 ? [NSString stringWithFormat:@", one frame in %d s", traceSec] : @"");
        NSString *trace = [logs stringByAppendingFormat:@"/%@.gputrace", exeName];
        if (traceSec > 0) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)traceSec * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ ShackMetalCaptureTrace(trace); });
    }
    if (translate) args = ShackTranslatedArgs(appPath, args);   // before ShackHooksInstall, which reads SHACK_OPENGL
    // A game Steam did not start (Local Games): its app ID from its steam_appid.txt, beside the executable, where
    // SteamAPI_RestartAppIfNecessary looks (else it asks Steam to relaunch the game, and the game quits: Akane), and as
    // Steam's launch variables (Unity changes the working folder).
    for (NSString *file in getenv("SteamAppId") ? @[] : @[@"Contents/MacOS/steam_appid.txt", @"Contents/Resources/steam_appid.txt"]) {
        NSInteger appID = [NSString stringWithContentsOfFile:[appPath stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil].integerValue;
        if (appID <= 0) continue;
        NSString *text = [NSString stringWithFormat:@"%ld", (long)appID];
        if (![launch[@"asIs"] boolValue])   // the player's own folder, on the external drive
            [text writeToFile:[appPath stringByAppendingPathComponent:@"Contents/MacOS/steam_appid.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        setenv("SteamAppId", text.UTF8String, 1);
        setenv("SteamGameId", text.UTF8String, 1);
        break;
    }
    if (ShackDrawsWithOpenGL(appPath)) setenv("SHACK_OPENGL", "1", 0);
    ShackHomePrefsSync();   // the game's settings as the other app last left them
    ShackHooksInstall(appPath, exePath, codeRoot);
    ShackMetalSetFrameCap([launch[@"fpsCap"] intValue]);
    // File-backed memory tier (ShackSwap.c), opt-in per game (Local Games' Memory swap): Stray ran 27 fps with it and 54
    // without (2026-09-27), so only games that run out of memory want it. Created with no file protection (as Madeira
    // does), so pages can be written back while the phone is locked.
    long swapMB = [launch[@"swapMB"] longValue];
    NSString *swapFile = [NSTemporaryDirectory() stringByAppendingPathComponent:@"shack-swap.bin"];
    [NSFileManager.defaultManager removeItemAtPath:swapFile error:nil];
    if (swapMB > 0 && [NSFileManager.defaultManager createFileAtPath:swapFile contents:nil attributes:@{NSFileProtectionKey: NSFileProtectionNone}])
        ShackSwapInit(swapFile.fileSystemRepresentation, (uint64_t)swapMB, (ShackMmapFn)dlsym(RTLD_DEFAULT, "mmap"));   // the real mmap: fishhook leaves dlsym alone
    // Render scale: the backing scale the AppKit shim reports, which games size their drawables from; iOS scales the
    // layer up.
    double renderScale = [launch[@"renderScale"] doubleValue];
    if (renderScale > 0) setenv("SHACK_RENDER_SCALE", [NSString stringWithFormat:@"%g", renderScale].UTF8String, 1);
    // Forced resolution (`displaySize.<Name>`, the tile's long-press menu): a virtual desktop of exactly WxH at scale 1,
    // letterboxed on the phone (shims/ShackDisplay.h). Not overwritten: a game's .args (--shack-env) wins.
    NSString *displaySize = launch[@"displaySize"];
    if (displaySize.length) setenv("SHACK_DISPLAY_SIZE", displaySize.UTF8String, 0);
    // Prime the shim's cached screen metrics on the main thread (MacShack Play has loaded libShackAppKit by now).
    [NSClassFromString(@"NSScreen") valueForKey:@"mainScreen"];   // KVC calls +mainScreen
    // Coherent GT, the WebKit that draws Control's menus: told by WebKit's own two switches not to compile its JavaScript, it
    // interprets it, as WebKit does in any iOS app. Else it dies at its first compiled function (2026-12-27).
    if ([NSFileManager.defaultManager fileExistsAtPath:[appPath stringByAppendingString:@"/Contents/MacOS/libCoherentGTJS.dylib"]]) {
        setenv("JavaScriptCoreUseJIT", "0", 0);
        setenv("JSC_useJIT", "false", 0);
        NSLog(@"[MacShack] Coherent GT: its JavaScript is interpreted");
    }
    // ponytail: Unreal's convention, keyed on Contents/UE4/<Project>: the project folder beside Engine, named after
    // the executable in Lies of P but not in Stray (Hk_project, Stray-Mac-Shipping). FMacPlatformProcess::BaseDir()
    // needs Contents/UE4/<Project>/Binaries/Mac to exist (it is empty in shipped games, and the Documents copy drops
    // empty dirs).
    NSString *ueRoot = [appPath stringByAppendingString:@"/Contents/UE4"], *ueProject = nil;
    if (![NSFileManager.defaultManager fileExistsAtPath:ueRoot]) ueRoot = [appPath stringByAppendingString:@"/Contents/UE"];   // UE 5 (Palworld)
    for (NSString *d in [NSFileManager.defaultManager contentsOfDirectoryAtPath:ueRoot error:nil])
        if (![d isEqualToString:@"Engine"] && (!ueProject || [d isEqualToString:exeName]) &&
            [NSFileManager.defaultManager fileExistsAtPath:[ueRoot stringByAppendingFormat:@"/%@/Content", d]]) ueProject = d;
    NSString *ue4 = [ueRoot stringByAppendingPathComponent:ueProject ?: exeName];
    if (ueProject) {
        if (![launch[@"asIs"] boolValue])
            [NSFileManager.defaultManager createDirectoryAtPath:[ue4 stringByAppendingString:@"/Binaries/Mac"] withIntermediateDirectories:YES attributes:nil error:nil];
        // UE reads pads through GameController itself; its HID interface would get the same pad a second time from
        // the IOKit shim's virtual gamepad.
        setenv("SHACK_HID_GAMEPAD", "0", 0);
        // UE runs its game on a thread of its own and expects AppKit on the real main thread (the model Lies of P was
        // brought up with); other guests get the Mac model where -run's thread is the app thread.
        setenv("SHACK_APP_THREAD", "main", 0);
    }
    // Rewired's Mac plugin reads pads through GameController in later versions; its managed IOKit path read the virtual
    // pad too, and with both, buttons and sticks stuck held although every release reached it (Skate Story, 12-09: gone
    // with SHACK_HID_GAMEPAD=0). Older Rewired has no such plugin and reads the virtual pad only (Cuphead).
    NSData *rewired = [NSData dataWithContentsOfFile:[appPath stringByAppendingString:@"/Contents/PlugIns/Rewired_MacOS.bundle"] options:NSDataReadingMappedIfSafe error:NULL]
        ?: [NSData dataWithContentsOfFile:[appPath stringByAppendingString:@"/Contents/PlugIns/Rewired_MacOS.bundle/Contents/MacOS/Rewired_MacOS"] options:NSDataReadingMappedIfSafe error:NULL];
    if (rewired && [rewired rangeOfData:[@"GameController.framework" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, rewired.length)].location != NSNotFound)
        setenv("SHACK_HID_GAMEPAD", "0", 0);
    const char *pad = ShackPadIdentity(appPath);
    if (pad) setenv("SHACK_HID_PAD", pad, 0);
    // ponytail: UE4-specific, keyed on the MacNoEditor config dir. The engine only creates
    // Library/Application Support/<Company>/<Project>/Saved/Config/MacNoEditor on its first run, so this seeds
    // Engine.ini on the second launch, once, if the engine has not written one. GameUserSettings.ini stays the user's.
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)[0];
    for (NSString *company in [NSFileManager.defaultManager contentsOfDirectoryAtPath:support error:nil]) {
        NSString *cfg = [support stringByAppendingFormat:@"/%@/%@/Saved/Config/MacNoEditor", company, ueProject ?: exeName];
        NSString *engineIni = [cfg stringByAppendingPathComponent:@"Engine.ini"];
        if (![NSFileManager.defaultManager fileExistsAtPath:cfg] || [NSFileManager.defaultManager fileExistsAtPath:engineIni]) continue;
        BOOL ok = [@"[/Script/Engine.RendererSettings]\nr.Streaming.PoolSize=2000\n"
                   writeToFile:engineIni atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSLog(@"[MacShack] first-run config: %@ %@", engineIni, ok ? @"written" : @"FAILED");
    }
    // Connected pads become virtual HID devices before the game's first scan (libShackIOKit, ShackHID.m).
    void (*prewarmPads)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "ShackHIDPrewarm");
    if (prewarmPads) prewarmPads();
    BOOL watch = watchArg || [NSProcessInfo.processInfo.environment[@"SHACK_WATCH"] isEqualToString:@"1"];
    return @{@"exePath": exePath, @"codePath": codePath, @"args": args, @"jitMB": @(jitMB), @"watch": @(watch)};
}
