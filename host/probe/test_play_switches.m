// Mac check of Play's record of app switches (play/PlaySwitches.m): a line for each step of a switch, one when the main
// thread stands still and one when it goes on, one when the whole process was stopped (and none about the main thread
// then), and nothing while all is well.
//   M=$(xcrun --sdk macosx --show-sdk-path); clang -target arm64-apple-ios26.0-macabi -isysroot $M \
//     -iframework $M/System/iOSSupport/System/Library/Frameworks -fobjc-arc -Iplay play/PlaySwitches.m \
//     host/probe/test_play_switches.m -framework Foundation -framework UIKit -o /tmp/t && /tmp/t
// expect `play switches ok` after about 15 s.
#import <UIKit/UIKit.h>
#include <signal.h>
#include <spawn.h>
#import "PlaySwitches.h"

extern char **environ;
static NSMutableArray<NSString *> *gSaid;
static void run(double seconds) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false); }
static void check(NSArray<NSString *> *want, const char *what) {
    @synchronized (gSaid) {
        BOOL ok = gSaid.count == want.count;
        for (NSUInteger i = 0; ok && i < want.count; i++) ok = [gSaid[i] containsString:want[i]];
        if (!ok) { fprintf(stderr, "FAIL: %s: %s\n", what, gSaid.description.UTF8String); exit(1); }
        [gSaid removeAllObjects];
    }
}

int main(void) {
    @autoreleasepool {
        gSaid = [NSMutableArray array];
        PlaySwitchesStart(^(NSString *line) { @synchronized (gSaid) { [gSaid addObject:line]; } });
        run(3);
        check(@[], "nothing happens");
        for (NSNotificationName name in @[UIApplicationWillResignActiveNotification, UIApplicationDidEnterBackgroundNotification,
                                          UIApplicationWillEnterForegroundNotification, UIApplicationDidBecomeActiveNotification])
            [NSNotificationCenter.defaultCenter postNotificationName:name object:nil];
        check(@[@"leaves the front", @"in the background", @"comes to the front", @"is in front"], "a switch and back");
        sleep(5);
        check(@[@"main thread stands still"], "the main thread stands still");
        run(1);
        check(@[@"main thread goes on after"], "it goes on");
        pid_t child;   // SIGSTOP stops this process as iOS suspends Play; the shell wakes it
        NSString *wake = [NSString stringWithFormat:@"sleep 5; kill -CONT %d", getpid()];
        posix_spawn(&child, "/bin/sh", NULL, NULL, (char *[]){"sh", "-c", (char *)wake.UTF8String, NULL}, environ);
        kill(getpid(), SIGSTOP);
        run(2);
        check(@[@"did not run for"], "suspended");
        printf("play switches ok\n");
    }
    return 0;
}
