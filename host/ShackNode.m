#import "ShackNode.h"
#import "ShackGameLaunch.h"
#import "ShackHome.h"
#import "ShackPrep.h"
#import "ShackSigner.h"
#import "vendor/fishhook.h"
#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <stdatomic.h>

static NSError *err(NSString *msg) { return [NSError errorWithDomain:@"MacShack" code:1 userInfo:@{NSLocalizedDescriptionKey: msg}]; }

// Read at load, as ShackInstaller does: once the Steam client has run, the identity hooks make mainBundle answer for Steam.
static NSBundle *gHostBundle;
static NSObject *gPrepareLock;   // one prepare at a time: it replaces Library/Guests/Node in place
__attribute__((constructor)) static void captureHostBundle(void) { gHostBundle = NSBundle.mainBundle; gPrepareLock = [NSObject new]; }

static NSString *Digest(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return nil;
    CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
    static unsigned char buffer[1 << 20];   // not on the stack (a dispatch thread has 512 KB); callers hold gPrepareLock
    ssize_t n;
    while ((n = read(fd, buffer, sizeof buffer)) > 0) CC_SHA256_Update(&ctx, buffer, (CC_LONG)n);
    close(fd);
    if (n < 0) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(hash, &ctx);
    NSMutableString *hex = [NSMutableString string];
    for (unsigned i = 0; i < sizeof hash; i++) [hex appendFormat:@"%02x", hash[i]];
    return hex;
}

NSString *ShackNodePrepare(NSString *nodeBinary, NSError **error) {
    @synchronized(gPrepareLock) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *root = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"Guests/Node"];
        NSString *prepared = [root stringByAppendingPathComponent:@"node"], *recordPath = [root stringByAppendingPathComponent:@"node.plist"];
        NSDictionary *signing = [ShackSigner signingContextWithError:error];
        if (!signing) return nil;
        NSString *source = Digest(nodeBinary), *host = Digest(gHostBundle.executablePath);
        if (!source) { if (error) *error = err([@"Cannot read Node at " stringByAppendingString:nodeBinary]); return nil; }
        NSDictionary *want = @{@"source": source, @"hostBuild": host ?: @"", @"profileHash": signing[@"profileHash"], @"identifier": signing[@"identifier"]};
        NSMutableDictionary *record = [NSDictionary dictionaryWithContentsOfFile:recordPath].mutableCopy;
        NSString *preparedHash = record[@"prepared"];
        [record removeObjectForKey:@"prepared"];
        if ([record isEqual:want] && [preparedHash isEqual:Digest(prepared)]) return prepared;

        // A fresh copy each time: the signer publishes to a new inode, and iOS kills dyld on a cached page of an old one.
        NSString *work = [root stringByAppendingPathComponent:[@".work-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *unsignedPath = [work stringByAppendingPathComponent:@"node"];
        [fm removeItemAtPath:recordPath error:nil];
        [fm removeItemAtPath:prepared error:nil];
        BOOL ok = [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:error] &&
                  [fm copyItemAtPath:nodeBinary toPath:unsignedPath error:error] &&
                  [ShackPrep prepareBinaryAtPath:unsignedPath outputPath:unsignedPath executableDirectory:work mainExecutable:YES error:error] &&
                  [ShackSigner signBinaryAtPath:unsignedPath outputPath:prepared error:error];
        [fm removeItemAtPath:work error:nil];
        if (!ok) return nil;
        [[NSURL fileURLWithPath:root] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        NSMutableDictionary *done = want.mutableCopy;
        done[@"prepared"] = Digest(prepared) ?: @"";
        [done writeToFile:recordPath atomically:YES];
        NSLog(@"[MacShack] Node prepared and signed: %@", prepared);
        return prepared;
    }
}

// Node's exit and _exit end Node only. As ShackHooks does for a game, they are rebound by name, but in Node's image alone
// (Node links libuv, V8 and OpenSSL statically, so every exit Node makes is its own) and before its main runs: dyld
// tells add-image callbacks about an image after binding it and before its initializers. MacShack's run goes on, and
// nothing here touches the game hooks (ShackHooksInstall), which belong to whatever game or Steam runs beside.
static char gNodeImage[PATH_MAX];
static dispatch_semaphore_t gLoaded, gEnded;
static atomic_int gExitStatus = -1;
static atomic_bool gExited;

static void nodeExit(int code) {
    fflush(NULL);
    gExitStatus = code;
    gExited = YES;
    dispatch_semaphore_signal(gEnded);
    for (;;) pause();   // Node's main thread parks: nothing unwinds into code that has just shut Node down
}

static void nodeImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    char real[PATH_MAX];
    if (!*gNodeImage || !dladdr(header, &info) || !info.dli_fname || !realpath(info.dli_fname, real) || strcmp(real, gNodeImage)) return;
    *gNodeImage = 0;   // found: later images (this callback stays registered) return at once
    struct rebinding r[] = {{"exit", nodeExit, NULL}, {"_exit", nodeExit, NULL}, {"_Exit", nodeExit, NULL}};
    rebind_symbols_image((void *)header, slide, r, sizeof r / sizeof *r);
    dispatch_semaphore_signal(gLoaded);
}

BOOL ShackNodeStart(NSString *prepared, NSArray<NSString *> *args, NSDictionary<NSString *, NSString *> *env,
                    void (^ended)(int status), NSError **error) {
    static atomic_bool started;
    if (atomic_exchange(&started, YES)) { if (error) *error = err(@"Node already ran in this process; MacShack must restart to run it again."); return NO; }
    if (!realpath(prepared.fileSystemRepresentation, gNodeImage)) { if (error) *error = err(@"Node is not prepared."); started = NO; return NO; }
    for (NSString *name in env) setenv(name.UTF8String, env[name].UTF8String, 1);
    gLoaded = dispatch_semaphore_create(0);
    gEnded = dispatch_semaphore_create(0);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ _dyld_register_func_for_add_image(nodeImageAdded); });
    // V8 cannot generate code on iOS: no executable pages without JIT.
    NSArray *argv = [@[@"--jitless"] arrayByAddingObjectsFromArray:args];
    // A load failure is this call's error while it waits, else (the image loaded, then failed) Node's end.
    NSObject *lock = [NSObject new];
    __block NSError *loadError = nil;
    __block BOOL returned = NO;
    void (^endedCopy)(int) = [ended copy];
    NSThread *runner = [[NSThread alloc] initWithBlock:^{
        int rc = -1;
        NSError *e = nil;
        // ShackStartGuest turns this thread's run loop while Node loads; with no source in it, each turn returns at once
        // and the wait spins a core. A port makes each turn sleep until its 5 ms timeout.
        [NSRunLoop.currentRunLoop addPort:NSMachPort.port forMode:NSDefaultRunLoopMode];
        // ShackStartGuest loads Node on its guest-main thread, runs main there and waits on gEnded, which main's return
        // or nodeExit signals.
        BOOL ok = ShackStartGuest(prepared, prepared, argv, gEnded, &rc, &e);
        if (!ok) @synchronized(lock) {
            if (!returned) { loadError = e; dispatch_semaphore_signal(gLoaded); return; }
            NSLog(@"[MacShack] Node did not start: %@", e.localizedDescription);
        }
        int status = !ok ? 127 : gExited ? gExitStatus : rc;
        NSLog(@"[MacShack] Node ended: %d", status);
        endedCopy(status);
    }];
    runner.name = @"node-runner";
    [runner start];
    // Bounded: an image that never matches gNodeImage (or never loads) would leave this call waiting forever. On the main
    // thread, loading may hop to the main queue (as ShackStartGuest itself allows), so its run loop keeps turning, in
    // turns that sleep; elsewhere the semaphore is waited on.
    BOOL loaded;
    if (NSThread.isMainThread) {
        NSDate *until = [NSDate dateWithTimeIntervalSinceNow:60];
        while (!(loaded = !dispatch_semaphore_wait(gLoaded, DISPATCH_TIME_NOW)) && until.timeIntervalSinceNow > 0)
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, true);
    } else {
        loaded = !dispatch_semaphore_wait(gLoaded, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC));
    }
    @synchronized(lock) {
        returned = YES;
        if (loadError) started = NO;   // nothing of Node ran: it may be tried again
        // Not loaded in time: Node may still come up later (its end then reaches `ended`), so it stays started.
        if (!loaded && !loadError) loadError = err(@"Node did not load within 60 s.");
        if (loadError && error) *error = loadError;
        return !loadError;
    }
}

void ShackNodeProbe(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0];
    NSString *logs = [docs stringByAppendingPathComponent:@"Logs"], *result = [logs stringByAppendingPathComponent:@"node-probe.txt"];
    NSString *nodeLog = [logs stringByAppendingPathComponent:@"node.log"];
    [fm createDirectoryAtPath:logs withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:result error:nil];
    void (^finish)(NSString *) = ^(NSString *text) {
        [text writeToFile:result atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSLog(@"[MacShack] node probe: %@", text);
    };
    NSError *e = nil;
    NSString *prepared = ShackNodePrepare([docs stringByAppendingPathComponent:@"HeroicProbe/node"], &e);
    if (!prepared) { finish([NSString stringWithFormat:@"prepare failed: %@\n", e.localizedDescription]); return; }
    NSString *script = [NSTemporaryDirectory() stringByAppendingPathComponent:@"node-probe.js"];
    [fm removeItemAtPath:script error:nil];
    if (![fm copyItemAtPath:[gHostBundle pathForResource:@"node-probe" ofType:@"js"] toPath:script error:&e]) {
        finish([NSString stringWithFormat:@"no node-probe.js: %@\n", e.localizedDescription]); return;
    }
    // HOME as Heroic will have it: the shared home (<App Group>/Home, made by ShackHomeEnsure at app start). The container's
    // root, NSHomeDirectory(), is not writable on iOS; without an App Group, Library/Caches is.
    NSString *group = ShackHomeGroup();
    NSString *home = group ? [group stringByAppendingPathComponent:@"Home"] : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    [fm createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:nil];
    ShackRedirectOutput(nodeLog);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block int status = -1;
    if (!ShackNodeStart(prepared, @[script], @{@"HOME": home, @"TMPDIR": NSTemporaryDirectory()},
                        ^(int s) { status = s; dispatch_semaphore_signal(done); }, &e)) {
        finish([NSString stringWithFormat:@"start failed: %@\n", e.localizedDescription]); return;
    }
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_SEC))) { finish(@"no end after 120 s\n"); return; }
    NSString *line = @"(no probe line in node.log)";
    for (NSString *l in [[NSString stringWithContentsOfFile:nodeLog encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"])
        if ([l hasPrefix:@"node probe "]) line = l;
    finish([NSString stringWithFormat:@"%@\nstatus %d\nhome %@\n", line, status, home]);
}
