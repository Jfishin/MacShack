// OpenGL.framework as a Mac game looks it up, which iOS does not have: +[NSBundle bundleWithPath:], dlopen of that bundle's
// executablePath, dlsym of the CGL functions. Godot 4's Compatibility renderer (Dome Keeper) starts this way and quits with
// "Could not initialize native OpenGL." when one step fails. The apps' own hooks (host/ShackHooks.m) and GL shims, in the
// iOS Simulator, with OpenGL off, on ShackGL and on metalgldrv's adapter (its driver only says yes here: -DDRIVER). And its
// pads: a game that waits to be told of them (-DGUEST) hears of one already connected once it has drawn, with OpenGL too.
//   sim() { xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -w -fobjc-arc "$@"; }
//   sim -dynamiclib shims/OpenGL/ShackOpenGL.c -o /tmp/libShackOpenGL.dylib &&
//   sim -dynamiclib -DDRIVER host/probe/test_gl_framework.m -o /tmp/libmetalgldrv.dylib &&
//   mkdir -p /tmp/Guests && sim -dynamiclib -DGUEST host/probe/test_gl_framework.m -framework Foundation -framework GameController -o /tmp/Guests/libGame.dylib &&
//   sim -Ihost shims/AppKit/*.m shims/AppKit/ShackASTC.c host/ShackHooks.m host/ShackPrep.m host/ShackSwap.c \
//     host/ShackTrapJIT.c host/vendor/fishhook.c host/probe/test_gl_framework.m -framework UIKit -framework GameController \
//     -framework IOKit -framework OpenGLES -framework ImageIO -framework CoreGraphics -framework QuartzCore \
//     -framework Accelerate -Wl,-rpath,/tmp -o /tmp/t &&
//   xcrun simctl spawn booted /tmp/t && xcrun simctl spawn booted /tmp/t SHACK_OPENGL=1 &&
//   xcrun simctl spawn booted /tmp/t SHACK_OPENGL=1 SHACK_GL=metalgldrv
// expect `gl framework ok` from each of the three.
#ifdef DRIVER   // all ShackGLDrv.m asks of the driver before it answers for the CGL functions
int metalgldrv_is_supported(void) { return 1; }
void *eglGetDisplay(void *native) { return (void *)1; }
unsigned eglInitialize(void *display, int *major, int *minor) { return 1; }
#elif defined(GUEST)   // the hooks know a game's code by its folder, Guests
#import <GameController/GameController.h>
void subscribe(id observer) {   // Godot 4.3, platform/macos/joypad_macos.mm: startObserving
    [NSNotificationCenter.defaultCenter addObserver:observer selector:@selector(controllerWasConnected:) name:GCControllerDidConnectNotification object:nil];
}
#else
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#import <Metal/Metal.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "ShackHooks.h"

void *ShackGLGetProcAddress(const char *name), *ShackGLDrvProc(const char *name);   // ShackGL.m, ShackGLDrv.m
void ShackMetalFixups(void) {}            // ShackMetal.m's; nothing here draws
id<MTLDevice> ShackMetalDevice(void) { return nil; }

static int failures;
static void check(BOOL ok, const char *what) { if (!ok) { fprintf(stderr, "FAIL: %s\n", what); failures++; } }

// The iPad's disk, for the two folders the hooks and the game name: OpenGLES.framework is there, OpenGL.framework is not.
// A simulator process sees the Mac's, where it is the other way round (iOS's frameworks are under the runtime's root).
static NSString *onTheIPad(NSString *path) {
    if ([path isEqualToString:@"/System/Library/Frameworks/OpenGLES.framework"]) return [@(getenv("SIMULATOR_ROOT")) stringByAppendingString:path];
    return [path hasPrefix:@"/System/Library/Frameworks/OpenGL.framework"] ? @"/no-such-folder" : path;
}
@implementation NSBundle (IPad)
+ (NSBundle *)iPad_bundleWithPath:(NSString *)path { return [self iPad_bundleWithPath:onTheIPad(path)]; }
@end
CFBundleRef CFBundleCreate(CFAllocatorRef allocator, CFURLRef url) {   // ShackHooks.m's calls come here
    CFBundleRef (*real)(CFAllocatorRef, CFURLRef) = dlsym(dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", RTLD_NOW), "CFBundleCreate");
    return real(allocator, (__bridge CFURLRef)[NSURL fileURLWithPath:onTheIPad(((__bridge NSURL *)url).path)]);
}

static NSString *const kOpenGL = @"/System/Library/Frameworks/OpenGL.framework";
static void *gShim;   // libShackOpenGL

// Every way to the CGL functions, with OpenGL on. `drv`: on metalgldrv, whose adapter has its own.
static void on(BOOL drv) {
    for (NSString *path in @[kOpenGL, [kOpenGL stringByAppendingString:@"/"], [kOpenGL stringByAppendingString:@"/Versions/A"],
                             [kOpenGL stringByAppendingString:@"/Versions/Current/"]]) {
        NSBundle *framework = [NSBundle bundleWithPath:path];
        check(framework != nil, [@"no bundle for " stringByAppendingString:path].UTF8String);
        check([framework.executablePath hasSuffix:@"/OpenGL.framework/OpenGL"], [@"executablePath of " stringByAppendingString:path].UTF8String);
        check([framework.executableURL.path isEqual:framework.executablePath], [@"executableURL of " stringByAppendingString:path].UTF8String);
    }
    // Godot 4.3, platform/macos/gl_manager_macos_legacy.mm:190
    NSBundle *framework = [NSBundle bundleWithPath:kOpenGL];
    BOOL loaded = NO;
    if (framework) {
        void *library = dlopen(framework.executablePath.UTF8String, RTLD_NOW);
        if (library) loaded = dlsym(library, "CGLEnable") && dlsym(library, "CGLSetParameter") && dlsym(library, "CGLGetCurrentContext");
    }
    check(loaded, "Godot 4: \"Could not initialize native OpenGL.\"");
    // By the handle and by the framework's identifier (Godot 4.2, GLFW): the layer's own functions, else libShackOpenGL's
    void *library = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_NOW);
    CFBundleRef bundle = CFBundleGetBundleWithIdentifier(CFSTR("com.apple.opengl"));
    check(library && bundle, "OpenGL by its executable's path and by its identifier");
    if (!library || !bundle) return;
    for (NSString *name in @[@"CGLEnable", @"CGLSetParameter", @"CGLGetCurrentContext", @"CGLLockContext"]) {
        void *want = drv && ![name isEqual:@"CGLLockContext"] ? ShackGLDrvProc(name.UTF8String) : dlsym(gShim, name.UTF8String);
        check(want && dlsym(library, name.UTF8String) == want, [@"dlsym " stringByAppendingString:name].UTF8String);
        check(want && CFBundleGetFunctionPointerForName(bundle, (__bridge CFStringRef)name) == want, [@"CFBundleGetFunctionPointerForName " stringByAppendingString:name].UTF8String);
    }
    // A gl name is the layer's to answer, NULL included (the driver here has none): that is how a game sees what is missing
    check(!dlsym(library, "CGLNoSuchFunction") && dlsym(library, "glClear") == ShackGLGetProcAddress("glClear"), "other names: as the layer answers");
    check(dlclose(library) == 0, "dlclose");
}

void ShackGLPresented(void);   // ShackGL.m: a picture of the game's is on the screen
@implementation GCController (Connected)
+ (NSArray *)one_controllers { return @[@"a pad"]; }
@end
@interface Joypads : NSObject @property int told; @end
@implementation Joypads
- (void)controllerWasConnected:(NSNotification *)n { self.told += [n.object isEqual:@"a pad"]; }
@end
static void pads(void) {
    method_exchangeImplementations(class_getClassMethod(GCController.class, @selector(controllers)), class_getClassMethod(GCController.class, @selector(one_controllers)));
    Joypads *game = [Joypads new], *later = [Joypads new];
    void (*subscribe)(id) = dlsym(dlopen("@rpath/Guests/libGame.dylib", RTLD_NOW), "subscribe");
    check(subscribe != NULL, "libGame");
    if (!subscribe) return;
    void (^wait)(void) = ^{ [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]]; };
    subscribe(game);
    wait();
    check(game.told == 0, "told of its pad before it has drawn (Cyberpunk 2077 crashes)");
    ShackGLPresented();
    ShackGLPresented();
    wait();
    check(game.told == 1, "a game that draws with OpenGL is not told once of the pad that was there (Dome Keeper)");
    subscribe(later);
    wait();
    check(later.told == 1 && game.told == 1, "one that subscribes later");
}

int main(int argc, char **argv) {
    @autoreleasepool {
        method_exchangeImplementations(class_getClassMethod(NSBundle.class, @selector(bundleWithPath:)), class_getClassMethod(NSBundle.class, @selector(iPad_bundleWithPath:)));
        for (int i = 1; i < argc; i++) putenv(argv[i]);   // the game's --shack-env options, set before the hooks go in
        gShim = dlopen("@rpath/libShackOpenGL.dylib", RTLD_NOW | RTLD_GLOBAL);   // as MacShack Play loads its shims
        check(gShim != NULL, "libShackOpenGL");
        // A game with a folder of its own by that name: the system's bundle, whatever OpenGL is
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *app = [dir stringByAppendingPathComponent:@"Game.app"], *own = [app stringByAppendingPathComponent:@"Contents/OpenGL.framework"];
        [NSFileManager.defaultManager createDirectoryAtPath:own withIntermediateDirectories:YES attributes:nil error:NULL];
        NSBundle *game = [NSBundle bundleWithPath:app], *theirs = [NSBundle bundleWithPath:own];
        ShackHooksInstall(app, [app stringByAppendingPathComponent:@"Contents/MacOS/Game"], app);
        BOOL drv = getenv("SHACK_GL") != NULL;
        if (argc > 1) on(drv);
        else for (NSString *path in @[kOpenGL, [kOpenGL stringByAppendingString:@"/Versions/A"]])   // OpenGL off: what iOS answers
            check(![NSBundle bundleWithPath:path], [@"OpenGL is off, yet there is a bundle for " stringByAppendingString:path].UTF8String);
        check(game && theirs && [NSBundle bundleWithPath:app] == game && [NSBundle bundleWithPath:own] == theirs && !theirs.executablePath, "every other path: the system's bundle");
        check(![NSBundle bundleWithPath:[kOpenGL stringByAppendingString:@"/Versions/A/Resources/GLEngine.bundle"]], "nor a bundle inside the framework");
        check(![NSBundle bundleWithPath:(id)nil], "no path");
        pads();
        [NSFileManager.defaultManager removeItemAtPath:dir error:NULL];
        if (!failures) puts("gl framework ok");
        ShackQuickExit(failures != 0);   // exit() is hooked now: the end of a game, not of the process
    }
}
#endif
