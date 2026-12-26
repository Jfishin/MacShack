#import "ShackTranslated.h"
#import "ShackCFXML.h"
#import "ShackHooks.h"
#import "ShackPrep.h"
#import "vendor/fishhook.h"
#import <IOKit/IOKitLib.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <pthread.h>
#import <sys/mman.h>

// Intel games: AArchX (vendor/AArchX, libOcerz.dylib; prep/aarchx/README.md) translates the original x86_64
// executable from Documents/Games. Its bridged calls open the same libraries prep maps arm64 games to.
// libOcerz: MacShack Play loads it only for an Intel game, as its 86 MB of data would otherwise sit
// in the address space Play keeps for a Windows program's JIT pool (MadeiraEngine.m).
static void *ocerzSymbol(const char *name) {
    static void *lib;
    if (!lib) lib = dlopen("@rpath/libOcerz.dylib", RTLD_NOW | RTLD_GLOBAL);
    return lib ? dlsym(lib, name) : NULL;
}

static void *ocerzHostOpen(const char *installName) {
    NSString *lib = [ShackPrep hostLibraryForInstallName:@(installName)];
    return lib ? dlopen(lib.fileSystemRepresentation, RTLD_LAZY | RTLD_GLOBAL) : NULL;   // @rpath: this image's rpaths
}

static NSString *gHostBundlePath;   // MacShackPlay.app, before ShackHooksInstall makes mainBundle the game
__attribute__((constructor)) static void captureHostBundlePath(void) { gHostBundlePath = NSBundle.mainBundle.bundlePath; }

// An IOKit plug-in is a table of arm64 function pointers an x86 guest cannot call. Refused, a caller falls back or skips
// the device: Feral's IndirectX (BioShock) skips each HID pad here and uses the IOHIDManager one (ShackHID.m).
static kern_return_t shack_guest_IOCreatePlugInInterfaceForService(io_service_t s, CFUUIDRef type, CFUUIDRef iface, void ***out, SInt32 *score) {
    return kIOReturnUnsupported;
}

// kCFURLHFSPathStyle: iOS's CoreFoundation answers NULL, macOS a colon path ("Macintosh HD:Users:me:Game:"). Feral's launcher
// asks for one of its data folder and then takes the parent of the result, so NULL crashed it in CFURLCreateCopy....
static CFStringRef shack_CFURLCopyFileSystemPath(CFURLRef url, CFURLPathStyle style) {
    if (style != kCFURLHFSPathStyle) return CFURLCopyFileSystemPath(url, style);
    CFStringRef posix = url ? CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle) : NULL;
    if (!posix) return NULL;
    NSMutableString *hfs = [NSMutableString stringWithString:@"Macintosh HD"];
    for (NSString *part in [(__bridge NSString *)posix componentsSeparatedByString:@"/"]) if (part.length) [hfs appendFormat:@":%@", part];
    if (CFURLHasDirectoryPath(url)) [hfs appendString:@":"];
    CFRelease(posix);
    return (CFStringRef)CFBridgingRetain(hfs);
}

// The other direction: an HFS path names the volume first ("Macintosh HD:Users:me:Game:"), and iOS's CoreFoundation would turn its
// colons into slashes and keep the volume name (/Macintosh HD/Users/...), a path nothing has. A leading colon means relative.
// An empty HFS path names nothing, not the root (FMOD's CD-audio probe builds one for a sound loaded from memory, asks CFURLGetFSRef
// whether "<name>:.TOC.plist" exists, took our "/" for an audio CD and read a table that was never there).
static NSString *PosixFromHFS(CFStringRef hfs) {
    if (![(__bridge NSString *)hfs length]) return @"";
    NSArray *parts = [(__bridge NSString *)hfs componentsSeparatedByString:@":"];
    BOOL relative = [(__bridge NSString *)hfs hasPrefix:@":"];
    NSMutableArray *kept = [NSMutableArray array];
    for (NSUInteger i = relative ? 0 : 1; i < parts.count; i++) if ([parts[i] length]) [kept addObject:parts[i]];   // parts[0] is the volume
    NSString *joined = [kept componentsJoinedByString:@"/"];
    return relative ? joined : [@"/" stringByAppendingString:joined];
}
static CFURLRef shack_CFURLCreateWithFileSystemPath(CFAllocatorRef alloc, CFStringRef path, CFURLPathStyle style, Boolean dir) {
    if (style != kCFURLHFSPathStyle || !path) return CFURLCreateWithFileSystemPath(alloc, path, style, dir);
    return CFURLCreateWithFileSystemPath(alloc, (__bridge CFStringRef)PosixFromHFS(path), kCFURLPOSIXPathStyle, dir);
}
static CFURLRef shack_CFURLCreateWithFileSystemPathRelativeToBase(CFAllocatorRef alloc, CFStringRef path, CFURLPathStyle style, Boolean dir, CFURLRef base) {
    if (style != kCFURLHFSPathStyle || !path) return CFURLCreateWithFileSystemPathRelativeToBase(alloc, path, style, dir, base);
    return CFURLCreateWithFileSystemPathRelativeToBase(alloc, (__bridge CFStringRef)PosixFromHFS(path), kCFURLPOSIXPathStyle, dir, base);
}

// FSRefs are the Carbon shim's (ShackLegacy.m): the two CoreFoundation calls that convert between a ref and a URL live here.
static CFURLRef shack_CFURLCreateFromFSRef(CFAllocatorRef alloc, const void *ref) {
    NSString *(*path)(const void *) = dlsym(RTLD_DEFAULT, "ShackFSRefPath");
    NSString *p = path ? path(ref) : nil;
    if (!p) return NULL;
    BOOL dir = NO; [NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&dir];
    return CFURLCreateWithFileSystemPath(alloc, (__bridge CFStringRef)p, kCFURLPOSIXPathStyle, dir);
}
static Boolean shack_CFURLGetFSRef(CFURLRef url, void *ref) {
    void (*make)(NSString *, void *) = dlsym(RTLD_DEFAULT, "ShackFSRefMake");
    NSString *p = url ? CFBridgingRelease(CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle)) : nil;
    if (!p || !make || ![NSFileManager.defaultManager fileExistsAtPath:p]) return false;
    make(p, ref);
    return true;
}

// OpenAL's GetProcAddress answers host arm64 addresses, and the guest jumps to them as x86 (Feral's alcASASetListener call faulted inside
// OpenAL). Answer a thunk that crosses the bridge for the functions Feral looks up, and NULL for any other name.
static void *AudioProcThunk(void *fn, const char *name) {
    static uint64_t (*thunk)(const void *, const char *, const char *);   // libOcerz's; MacShack Play loads it for an Intel game
    if (!thunk) thunk = (uint64_t (*)(const void *, const char *, const char *))dlsym(RTLD_DEFAULT, "ocerz_bridge_native_thunk");
    static const struct { const char *name, *notation; } sigs[] = {
        {"alcASASetListener", "i(upu)"}, {"alcASASetSource", "i(uupu)"}, {"alBufferDataStatic", "v(iipii)"},
        {"alcMacOSXMixerMaxiumumBusses", "v(i)"},
        {"alSourceAddNotification", "i(uuc{v(uup)}p)"}, {"alSourceRemoveNotification", "i(uuc{v(uup)}p)"}};
    if (!fn || !name || !thunk) return NULL;
    for (size_t i = 0; i < sizeof sigs / sizeof *sigs; i++)
        if (!strcmp(name, sigs[i].name)) return (void *)thunk(fn, name, sigs[i].notation);
    return NULL;
}
static void *shack_alcGetProcAddress(void *dev, const char *name) {
    void *(*f)(void *, const char *) = dlsym(RTLD_DEFAULT, "alcGetProcAddress");
    return f ? AudioProcThunk(f(dev, name), name) : NULL;
}
static void *shack_alGetProcAddress(const char *name) {
    void *(*f)(const char *) = dlsym(RTLD_DEFAULT, "alGetProcAddress");
    return f ? AudioProcThunk(f(name), name) : NULL;
}

// What only an Intel game asks for; every other name: ShackHooks.m's replacements.
static void *hostSymbol(const char *name) {
    static const struct { const char *name; void *fn; } own[] = {
        {"IOCreatePlugInInterfaceForService", shack_guest_IOCreatePlugInInterfaceForService},
        {"CFURLCopyFileSystemPath", shack_CFURLCopyFileSystemPath}, {"CFURLCreateWithFileSystemPath", shack_CFURLCreateWithFileSystemPath},
        {"CFURLCreateWithFileSystemPathRelativeToBase", shack_CFURLCreateWithFileSystemPathRelativeToBase},
        {"CFURLCreateFromFSRef", shack_CFURLCreateFromFSRef}, {"CFURLGetFSRef", shack_CFURLGetFSRef},
        {"alcGetProcAddress", shack_alcGetProcAddress}, {"alGetProcAddress", shack_alGetProcAddress},
        {"CFXMLTreeCreateFromData", CFXMLTreeCreateFromData}, {"CFXMLTreeGetNode", CFXMLTreeGetNode},   // iOS CoreFoundation has no CFXMLParser
        {"CFXMLNodeGetString", CFXMLNodeGetString}, {"CFXMLNodeGetTypeCode", CFXMLNodeGetTypeCode},
        {"CFXMLNodeGetInfoPtr", CFXMLNodeGetInfoPtr}, {"CFXMLNodeGetVersion", CFXMLNodeGetVersion},
    };
    for (size_t i = 0; i < sizeof own / sizeof *own; i++)
        if (!strcmp(name, own[i].name)) return own[i].fn;
    return ShackHookForGuestSymbol(name);
}

// Runs an Intel game's main on this thread under AArchX and returns its status. Needs SHACK_JIT_POOL
// (ShackJITPoolSetup): AArchX's interpreter alone is >10x too slow for a game.
static int ShackRunTranslated(NSString *exePath, NSArray<NSString *> *args) {
    const char *pool = getenv("SHACK_JIT_POOL");
    if (!pool) { NSLog(@"[MacShack] x86_64 translation needs the JIT pool, and none was prepared"); return 126; }
    setenv("OCERZ_JIT_POOL", pool, 1);
    setenv("OCERZ_STUB_MISSING", "1", 0);   // an import no bridge covers becomes a logged stub, not a refused launch (AArchX dyld.c)
    // The arena must fit the address space left, with room beside it: iOS gives ~64 GB, and beside the Steam client
    // Chromium already holds ~47 of it. A 16 GB arena that just fit (Cuphead from Steam,
    // 10-04) left too little for the game's next thread stack (EAGAIN, abort) and Chromium's next IOSurface.
    // ponytail: the largest of 16/8/4 GB that maps with 4 GB more free beside it (counted in 1 GB pieces); raise the 4
    // if the log shows a game's host side running out anyway.
    if (!getenv("OCERZ_ARENA_GB")) {
        int gb = 16, freeGB = 0;
        for (;; gb /= 2) {
            void *arena = mmap(NULL, (size_t)gb << 30, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0), *rest[64];
            freeGB = 0;
            if (arena != MAP_FAILED) {
                while (freeGB < 64 && (rest[freeGB] = mmap(NULL, 1ull << 30, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0)) != MAP_FAILED) freeGB++;
                for (int i = 0; i < freeGB; i++) munmap(rest[i], 1ull << 30);
                munmap(arena, (size_t)gb << 30);
            }
            if ((arena != MAP_FAILED && freeGB >= 4) || gb == 4) break;
        }
        setenv("OCERZ_ARENA_GB", [NSString stringWithFormat:@"%d", gb].UTF8String, 1);
        NSLog(@"[MacShack] AArchX arena: %d GB, %d GB more free beside it", gb, freeGB);
    }
    setenv("OCERZ_APIDB", [gHostBundlePath stringByAppendingPathComponent:@"AArchX/apis"].fileSystemRepresentation, 1);
    setenv("OCERZ_GUEST_ROOT", [gHostBundlePath stringByAppendingPathComponent:@"AArchX/guest"].fileSystemRepresentation, 1);
    // i386 games (m32, picked by AArchX's main from the Mach-O): their API databases are OCERZ_APIDB + "32"; the guest
    // GNU C++ runtime lives beside the x86_64 one
    setenv("OCERZ_GUEST32_ROOT", [gHostBundlePath stringByAppendingPathComponent:@"AArchX/guest32"].fileSystemRepresentation, 1);
    int (*ocerzMain)(int, char **) = (int (*)(int, char **))ocerzSymbol("ocerz_main");
    void (*setHostOpen)(void *(*)(const char *)) = (void (*)(void *(*)(const char *)))ocerzSymbol("ocerz_bridge_set_host_open");
    void (*setHostSymbol)(void *(*)(const char *)) = (void (*)(void *(*)(const char *)))ocerzSymbol("ocerz_bridge_set_host_symbol");
    if (!ocerzMain || !setHostOpen || !setHostSymbol) { NSLog(@"[MacShack] AArchX (libOcerz) did not load: %s", dlerror()); return 127; }
    setHostOpen(ocerzHostOpen);
    setHostSymbol(hostSymbol);   // game bundle identity, case-insensitive paths
    int argc = 3 + (int)args.count;
    char **argv = calloc((size_t)argc + 1, sizeof *argv);   // lives for the process
    argv[0] = strdup("ocerz"); argv[1] = strdup("-native"); argv[2] = strdup(exePath.fileSystemRepresentation);
    for (NSUInteger i = 0; i < args.count; i++) argv[3 + i] = strdup(args[i].UTF8String);
    return ocerzMain(argc, argv);   // runs the guest's main on this thread, as ShackStartGuest does
}

static void *translatedThread(void *arg) {
    NSArray *exeAndArgs = CFBridgingRelease(arg);
    pthread_setname_np("guest-main");
    int rc = ShackRunTranslated(exeAndArgs[0], exeAndArgs[1]);
    NSLog(@"[MacShack] translated guest returned %d", rc);
    ShackGuestEnded(rc);
    return NULL;
}

BOOL ShackStartTranslated(NSString *exePath, NSArray<NSString *> *args, NSError **error) {
    if (!getenv("SHACK_JIT_POOL")) { if (error) *error = [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: @"x86_64 translation needs the JIT pool, and none was prepared."}]; return NO; }
    // The build copies AArchX's API databases and guest C++ runtime only when vendor/AArchX/runtime was built (a fresh
    // checkout or worktree has none). Without them no import of the game can be bridged and AArchX stops at once with a
    // bare exit code, so say what is missing instead.
    NSString *apis = [gHostBundlePath stringByAppendingPathComponent:@"AArchX/apis"];
    if (![NSFileManager.defaultManager fileExistsAtPath:apis]) {
        if (error) *error = [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"this build of %@ has no AArchX databases (%@), so Intel games cannot run: build vendor/AArchX/runtime first (prep/aarchx/README.md)",
             gHostBundlePath.lastPathComponent, apis.lastPathComponent]}];
        return NO;
    }
    pthread_attr_t at; pthread_attr_init(&at); pthread_attr_setstacksize(&at, 64 << 20);
    pthread_t th; int e = pthread_create(&th, &at, translatedThread, (void *)CFBridgingRetain(@[exePath, args]));
    if (e) { if (error) *error = [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"pthread_create: %d", e]}]; return NO; }
    return YES;
}

// A translated game's Steam API (Valve's x86 steamclient, translated like the game): AArchX's own handlers of a few
// calls (variadic, or taking a command line) call libOcerz's imports, rebound here to libShackSteamClient's in-process
// IPC; the game's code reaches the host through AArchX's symbol lookup, answered by ShackTranslatedSteamSymbol.
static const void *gShimBase;
BOOL ShackTranslatedSteamUse(void *shim) {
    Dl_info d;
    if (!shim || !dladdr(dlsym(shim, "semget"), &d) || !ocerzSymbol("ocerz_main")) return NO;   // libOcerz loaded: its imports are rebound
    gShimBase = d.dli_fbase;
    struct rebinding r[] = {{"sem_open", dlsym(shim, "sem_open"), NULL}, {"shm_open", dlsym(shim, "shm_open"), NULL},
                            {"semctl", dlsym(shim, "semctl"), NULL}, {"popen", dlsym(shim, "popen"), NULL},
                            {"pclose", dlsym(shim, "pclose"), NULL}};
    for (uint32_t i = 0; i < _dyld_image_count(); i++)
        if (strstr(_dyld_get_image_name(i), "/libOcerz.dylib"))
            rebind_symbols_image((void *)_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i), r, sizeof r / sizeof *r);
    return YES;
}
// The calls Valve's x86 steamclient made in a session on the Mac (OCERZ_BRIDGELOG_MATCH): Mach look-ups, SysV and POSIX
// semaphores. libShackSteamClient's stubs (what iOS lacks) only when nothing else in the process defines the name: the
// shims (GL, CGL) come first.
void *ShackTranslatedSteamSymbol(void *shim, const char *name) {
    if (!gShimBase) return NULL;
    static const char *const ipc[] = {"bootstrap_look_up", "bootstrap_check_in", "semget", "semop", "sem_close", "sem_unlink",
                                      "sem_wait", "sem_trywait", "sem_post", "shm_unlink", "bind", "connect"};
    for (size_t i = 0; i < sizeof ipc / sizeof *ipc; i++)
        if (!strcmp(name, ipc[i])) { fprintf(stderr, "[MacShack] the Intel game's %s: Steam's answer\n", name); return dlsym(shim, name); }
    Dl_info d;
    void *own = dlsym(shim, name);   // not logged: dozens of AppKit constants; a stub logs its first call
    return own && dladdr(own, &d) && d.dli_fbase == gShimBase && dlsym(RTLD_DEFAULT, name) == own ? own : NULL;
}
