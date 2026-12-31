// Mac check of what keeps MacShack running behind another app while Steam runs in it (host/ShackPlay.m, ShackPlaySteamStarted),
// with the silence itself faked: on when MacShack leaves the front, off when it is back; not without Steam, nor after Steam
// quit; on at once if MacShack left the front while Steam was starting; and a launch's own hold does not end it, nor it the hold.
//   M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M \
//     -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Ihost host/ShackPlay.m \
//     host/probe/test_steam_stays.m -framework Foundation -framework UIKit -o /tmp/t && /tmp/t
// expect `steam stays ok`.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "ShackPlay.h"
#import "ShackJITHelper.h"
#import "ShackSilence.h"

static _Atomic BOOL gPlays;
void ShackSilenceStart(dispatch_queue_t queue, void (^said)(NSString *words)) { gPlays = YES; }
void ShackSilenceStop(void) { gPlays = NO; }
// The rest of what ShackPlay.m needs, unused here.
NSURL *ShackJITPairingFileURL(void) { abort(); }
void ShackJITHelperStartForPID(pid_t pid, dispatch_queue_t queue, void (^done)(BOOL ok, NSString *log)) { abort(); }
mach_port_t ShackSteamClientIPCPort(void) { abort(); }
mach_port_t ShackPadLinkPort(void) { abort(); }
void ShackPadLinkEnd(void) {}
CGSize PlayDisplayPixels(void) { abort(); }
static dispatch_queue_t gQueue;
kern_return_t ShackPlayServe(const char *name, dispatch_queue_t queue, void (^handler)(const ShackPlayMessage *, ShackPlayMessage *), void (^gone)(void)) { gQueue = queue; return KERN_SUCCESS; }
const char *ShackPlayError(kern_return_t kr) { return "faked"; }
static id noGroup(id self, SEL cmd, id name) { return nil; }
static id bundleID(id self, SEL cmd) { return @"test.steamstays"; }   // a command-line program has none
@interface Before : NSObject @end
@implementation Before
+ (void)load {   // before ShackPlay.m's constructor, which reads these
    setenv("CFFIXED_USER_HOME", NSTemporaryDirectory().fileSystemRepresentation, 1);   // its log goes there, not to ~/Documents/Logs
    method_setImplementation(class_getInstanceMethod(NSBundle.class, @selector(bundleIdentifier)), (IMP)bundleID);
    method_setImplementation(class_getInstanceMethod(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:)), (IMP)noGroup);
}
@end

static void settle(void) {   // what is on the main queue, then what that put on ShackPlay.m's
    for (int i = 0; i < 3; i++) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        if (gQueue) dispatch_sync(gQueue, ^{});
    }
}
static void check(BOOL plays, const char *what) {
    settle();
    if (gPlays == plays) return;
    fprintf(stderr, "FAIL: %s (silence %s)\n", what, gPlays ? "on" : "off");
    exit(1);
}
static void tell(NSNotificationName name) { [NSNotificationCenter.defaultCenter postNotificationName:name object:nil]; }
static void leave(void) { tell(UIApplicationWillResignActiveNotification); tell(UIApplicationDidEnterBackgroundNotification); }
static void back(void) { tell(UIApplicationWillEnterForegroundNotification); tell(UIApplicationDidBecomeActiveNotification); }

int main(void) {
    @autoreleasepool {
        ShackPlayHold(NO);   // sets the watchers up
        check(NO, "nothing runs");
        leave(); check(NO, "away without Steam");
        ShackPlaySteamStarted(); check(YES, "Steam came up while away");
        back(); check(NO, "back in front");
        leave(); check(YES, "away with Steam");
        ShackPlayHold(YES); ShackPlayHold(NO); check(YES, "a launch's hold ended while away");
        back(); check(NO, "back in front again");
        ShackPlayHold(YES); leave(); back(); check(YES, "back in front while a launch holds it");
        ShackPlayHold(NO); check(NO, "the launch is over");
        leave(); tell(@"ShackGuestExited"); check(NO, "Steam quit while away");
        back(); leave(); check(NO, "away after Steam quit");
        printf("steam stays ok\n");
    }
    return 0;
}
