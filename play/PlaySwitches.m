#import "PlaySwitches.h"
#import <UIKit/UIKit.h>
#include <time.h>

static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }   // goes on while the process is stopped

void PlaySwitchesStart(void (^say)(NSString *line)) {
    static dispatch_source_t timer;
    if (timer) return;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSDictionary<NSNotificationName, NSString *> *app = @{
        UIApplicationWillResignActiveNotification: @"leaves the front", UIApplicationDidEnterBackgroundNotification: @"is in the background",
        UIApplicationWillEnterForegroundNotification: @"comes to the front", UIApplicationDidBecomeActiveNotification: @"is in front"};
    [app enumerateKeysAndObjectsUsingBlock:^(NSNotificationName name, NSString *words, BOOL *stop) {
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) { say([@"switch: Play " stringByAppendingString:words]); }];
    }];
    NSDictionary<NSNotificationName, NSString *> *screen = @{UISceneWillConnectNotification: @"comes", UISceneDidDisconnectNotification: @"goes"};
    [screen enumerateKeysAndObjectsUsingBlock:^(NSNotificationName name, NSString *words, BOOL *stop) {
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            if ([[n.object session].role isEqualToString:UIWindowSceneSessionRoleExternalDisplayNonInteractive])
                say([NSString stringWithFormat:@"switch: the external screen %@ (app state %ld)", words, (long)UIApplication.sharedApplication.applicationState]);
        }];
    }];

    // Each second the main thread is asked to answer. All of this is the timer's queue's.
    dispatch_queue_t queue = dispatch_queue_create("macshack.play.switches", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
    __block double last = now(), asked = 0;
    __block BOOL told = NO;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{
        double t = now(), gap = t - last;
        last = t;
        if (gap > 3) {   // not the main thread's fault
            say([NSString stringWithFormat:@"switch: Play did not run for %.0f s (suspended, or the debugger)", gap]);
            if (asked) asked = t;
        }
        if (!asked) {
            asked = t;
            dispatch_async(dispatch_get_main_queue(), ^{
                dispatch_async(queue, ^{
                    if (told) say([NSString stringWithFormat:@"switch: the main thread goes on after %.0f s", now() - asked]);
                    told = NO;
                    asked = 0;
                });
            });
        } else if (!told && t - asked > 2) {
            told = YES;
            say(@"switch: the main thread stands still");
        }
    });
    dispatch_resume(timer);
}
